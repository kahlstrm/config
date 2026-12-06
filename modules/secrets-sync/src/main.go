// Command secrets-sync fetches a private Git repository of SOPS-encrypted secrets
// using the host's SSH key, decrypts declared files into a staging directory, and
// atomically swaps changed secrets into place before reloading affected units.
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

type secretSpec struct {
	Name        string   `json:"name"`
	Source      string   `json:"source"`
	Format      string   `json:"format"`
	Owner       string   `json:"owner"`
	Group       string   `json:"group"`
	Mode        string   `json:"mode"`
	ReloadUnits []string `json:"reloadUnits"`
}

type config struct {
	Repository   string       `json:"repository"`
	Branch       string       `json:"branch"`
	RepoDir      string       `json:"repoDir"`
	OutputDir    string       `json:"outputDir"`
	SSHKeyFile   string       `json:"sshKeyFile"`
	GitBin       string       `json:"gitBin"`
	SSHBin       string       `json:"sshBin"`
	SopsBin      string       `json:"sopsBin"`
	SystemctlBin string       `json:"systemctlBin"`
	Secrets      []secretSpec `json:"secrets"`
}

type syncer struct {
	run    func(env []string, bin string, args ...string) ([]byte, error)
	chown  func(path, owner, group string) error
	stderr io.Writer
}

func defaultRun(extraEnv []string, bin string, args ...string) ([]byte, error) {
	cmd := exec.Command(bin, args...)
	cmd.Env = append(os.Environ(), extraEnv...)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg != "" {
			return nil, fmt.Errorf("%s %s: %w: %s", filepath.Base(bin), strings.Join(args, " "), err, msg)
		}
		return nil, fmt.Errorf("%s %s: %w", filepath.Base(bin), strings.Join(args, " "), err)
	}
	return out, nil
}

func defaultChown(path, owner, group string) error {
	uid := -1
	gid := -1
	if owner != "" {
		u, err := user.Lookup(owner)
		if err != nil {
			return fmt.Errorf("lookup user %q: %w", owner, err)
		}
		id, err := strconv.Atoi(u.Uid)
		if err != nil {
			return fmt.Errorf("parse uid %q: %w", u.Uid, err)
		}
		uid = id
	}
	if group != "" {
		g, err := user.LookupGroup(group)
		if err != nil {
			return fmt.Errorf("lookup group %q: %w", group, err)
		}
		id, err := strconv.Atoi(g.Gid)
		if err != nil {
			return fmt.Errorf("parse gid %q: %w", g.Gid, err)
		}
		gid = id
	}
	if uid == -1 && gid == -1 {
		return nil
	}
	return os.Chown(path, uid, gid)
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

func validateConfig(cfg config) error {
	if cfg.Repository == "" {
		return errors.New("repository is required")
	}
	if cfg.Branch == "" {
		return errors.New("branch is required")
	}
	if cfg.RepoDir == "" || cfg.OutputDir == "" {
		return errors.New("repoDir and outputDir are required")
	}
	if cfg.SSHKeyFile == "" {
		return errors.New("sshKeyFile is required")
	}
	seen := make(map[string]struct{}, len(cfg.Secrets))
	for _, s := range cfg.Secrets {
		if s.Name == "" || strings.ContainsAny(s.Name, "/\\") || s.Name == "." || s.Name == ".." {
			return fmt.Errorf("invalid secret name %q", s.Name)
		}
		if _, dup := seen[s.Name]; dup {
			return fmt.Errorf("duplicate secret name %q", s.Name)
		}
		seen[s.Name] = struct{}{}
		cleanSrc := filepath.Clean(s.Source)
		if s.Source == "" || filepath.IsAbs(cleanSrc) || cleanSrc == "." || cleanSrc == ".." || strings.HasPrefix(cleanSrc, ".."+string(os.PathSeparator)) {
			return fmt.Errorf("invalid secret source %q for %q", s.Source, s.Name)
		}
	}
	return nil
}

func (s *syncer) syncRepo(cfg config) error {
	if err := os.MkdirAll(cfg.RepoDir, 0o700); err != nil {
		return fmt.Errorf("create repoDir: %w", err)
	}
	if err := os.Chmod(cfg.RepoDir, 0o700); err != nil {
		return fmt.Errorf("chmod repoDir: %w", err)
	}

	sshCmd := fmt.Sprintf("%s -F /dev/null -i %s -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes",
		shellQuote(cfg.SSHBin), shellQuote(cfg.SSHKeyFile))
	gitEnv := []string{"GIT_SSH_COMMAND=" + sshCmd}

	gitDir := filepath.Join(cfg.RepoDir, ".git")
	_, statErr := os.Stat(gitDir)
	hasCache := statErr == nil

	if !hasCache {
		if _, err := s.run(gitEnv, cfg.GitBin, "clone", "--branch", cfg.Branch, "--single-branch", "--depth", "1", cfg.Repository, cfg.RepoDir); err != nil {
			return fmt.Errorf("clone secrets repository: %w", err)
		}
		return nil
	}

	if _, err := s.run(gitEnv, cfg.GitBin, "-C", cfg.RepoDir, "fetch", "--depth", "1", "origin", cfg.Branch); err != nil {
		fmt.Fprintf(s.stderr, "secrets-sync: warning: fetch failed (%v); using cached checkout in %s\n", err, cfg.RepoDir)
		return nil
	}
	if _, err := s.run(gitEnv, cfg.GitBin, "-C", cfg.RepoDir, "reset", "--hard", "FETCH_HEAD"); err != nil {
		return fmt.Errorf("reset cached repository: %w", err)
	}
	return nil
}

type stagedSecret struct {
	spec      secretSpec
	stagePath string
	finalPath string
	changed   bool
}

func parseMode(modeStr string) (os.FileMode, error) {
	if modeStr == "" {
		return 0o400, nil
	}
	v, err := strconv.ParseUint(modeStr, 8, 32)
	if err != nil {
		return 0, fmt.Errorf("invalid mode %q: %w", modeStr, err)
	}
	return os.FileMode(v), nil
}

func (s *syncer) sync(cfg config) error {
	if err := validateConfig(cfg); err != nil {
		return err
	}
	if err := s.syncRepo(cfg); err != nil {
		return err
	}

	if err := os.MkdirAll(cfg.OutputDir, 0o751); err != nil {
		return fmt.Errorf("create outputDir: %w", err)
	}
	if err := os.Chmod(cfg.OutputDir, 0o751); err != nil {
		return fmt.Errorf("chmod outputDir: %w", err)
	}

	stageDir, err := os.MkdirTemp(cfg.OutputDir, ".secrets-sync-*")
	if err != nil {
		return fmt.Errorf("create staging dir: %w", err)
	}
	defer os.RemoveAll(stageDir)

	sopsEnv := []string{"SOPS_AGE_SSH_PRIVATE_KEY_FILE=" + cfg.SSHKeyFile}
	staged := make([]stagedSecret, 0, len(cfg.Secrets))

	for _, spec := range cfg.Secrets {
		srcPath := filepath.Join(cfg.RepoDir, filepath.Clean(spec.Source))
		if _, err := os.Stat(srcPath); err != nil {
			return fmt.Errorf("secret %q source %q: %w", spec.Name, spec.Source, err)
		}

		format := spec.Format
		if format == "" {
			format = "binary"
		}
		plaintext, err := s.run(sopsEnv, cfg.SopsBin, "--config", "/dev/null", "--decrypt", "--input-type", format, "--output-type", format, srcPath)
		if err != nil {
			return fmt.Errorf("decrypt secret %q (%s): %w", spec.Name, spec.Source, err)
		}

		mode, err := parseMode(spec.Mode)
		if err != nil {
			return fmt.Errorf("secret %q: %w", spec.Name, err)
		}

		stagePath := filepath.Join(stageDir, spec.Name)
		if err := os.WriteFile(stagePath, plaintext, 0o600); err != nil {
			return fmt.Errorf("write staged secret %q: %w", spec.Name, err)
		}
		if err := os.Chmod(stagePath, mode); err != nil {
			return fmt.Errorf("chmod staged secret %q: %w", spec.Name, err)
		}
		if err := s.chown(stagePath, spec.Owner, spec.Group); err != nil {
			return fmt.Errorf("chown staged secret %q: %w", spec.Name, err)
		}

		finalPath := filepath.Join(cfg.OutputDir, spec.Name)
		changed := true
		if existing, err := os.ReadFile(finalPath); err == nil && bytes.Equal(existing, plaintext) {
			// Also ensure permissions/ownership are refreshed if the file exists.
			changed = false
		}

		staged = append(staged, stagedSecret{
			spec:      spec,
			stagePath: stagePath,
			finalPath: finalPath,
			changed:   changed,
		})
	}

	// All secrets decrypted and staged cleanly; now swap them into place.
	reloadSet := make(map[string]struct{})
	for _, item := range staged {
		if !item.changed {
			continue
		}
		if err := os.Rename(item.stagePath, item.finalPath); err != nil {
			return fmt.Errorf("install secret %q: %w", item.spec.Name, err)
		}
		for _, unit := range item.spec.ReloadUnits {
			if unit != "" {
				reloadSet[unit] = struct{}{}
			}
		}
	}

	units := make([]string, 0, len(reloadSet))
	for unit := range reloadSet {
		units = append(units, unit)
	}
	sort.Strings(units)

	var reloadErrs []error
	for _, unit := range units {
		// --no-block avoids deadlocking when a dependent unit is ordered After=secrets-sync.service.
		if _, err := s.run(nil, cfg.SystemctlBin, "try-reload-or-restart", "--no-block", unit); err != nil {
			reloadErrs = append(reloadErrs, fmt.Errorf("reload %s: %w", unit, err))
		}
	}
	return errors.Join(reloadErrs...)
}

func runMain(args []string) error {
	if len(args) != 2 {
		return errors.New("usage: secrets-sync <config.json>")
	}
	data, err := os.ReadFile(args[1])
	if err != nil {
		return fmt.Errorf("read config: %w", err)
	}
	var cfg config
	if err := json.Unmarshal(data, &cfg); err != nil {
		return fmt.Errorf("parse config: %w", err)
	}
	s := &syncer{
		run:    defaultRun,
		chown:  defaultChown,
		stderr: os.Stderr,
	}
	return s.sync(cfg)
}

func main() {
	if err := runMain(os.Args); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
