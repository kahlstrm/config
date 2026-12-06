package main

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

type call struct {
	env  []string
	bin  string
	args []string
}

func newTestConfig(t *testing.T) config {
	t.Helper()
	root := t.TempDir()
	return config{
		Repository:   "ssh://git@example.test/secrets",
		Branch:       "main",
		RepoDir:      filepath.Join(root, "repo"),
		OutputDir:    filepath.Join(root, "out"),
		SSHKeyFile:   filepath.Join(root, "ssh_host_ed25519_key"),
		GitBin:       "/bin/git",
		SSHBin:       "/bin/ssh",
		SopsBin:      "/bin/sops",
		SystemctlBin: "/bin/systemctl",
		Secrets: []secretSpec{
			{
				Name:        "alpha",
				Source:      "backup/password",
				Format:      "binary",
				Owner:       "root",
				Group:       "root",
				Mode:        "0400",
				ReloadUnits: []string{"alpha.service"},
			},
			{
				Name:        "beta",
				Source:      "hosts/pannu/netbird-setup-key",
				Format:      "binary",
				Owner:       "root",
				Group:       "root",
				Mode:        "0400",
				ReloadUnits: []string{"beta.service"},
			},
		},
	}
}

func seedRepoFiles(t *testing.T, repoDir string, files map[string]string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Join(repoDir, ".git"), 0o700); err != nil {
		t.Fatal(err)
	}
	for rel, content := range files {
		p := filepath.Join(repoDir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
}

func TestFirstSyncAndUnchangedNoOp(t *testing.T) {
	cfg := newTestConfig(t)
	var calls []call
	var stderr bytes.Buffer

	s := &syncer{
		stderr: &stderr,
		chown:  func(path, owner, group string) error { return nil },
		run: func(env []string, bin string, args ...string) ([]byte, error) {
			calls = append(calls, call{env: env, bin: bin, args: args})
			switch bin {
			case cfg.GitBin:
				if args[0] == "clone" {
					seedRepoFiles(t, cfg.RepoDir, map[string]string{
						"backup/password":               "enc-alpha-1",
						"hosts/pannu/netbird-setup-key": "enc-beta-1",
					})
				}
				return nil, nil
			case cfg.SopsBin:
				src := args[len(args)-1]
				data, err := os.ReadFile(src)
				if err != nil {
					return nil, err
				}
				return []byte(strings.Replace(string(data), "enc-", "plain-", 1)), nil
			case cfg.SystemctlBin:
				return nil, nil
			default:
				t.Fatalf("unexpected bin %s", bin)
				return nil, nil
			}
		},
	}

	if err := s.sync(cfg); err != nil {
		t.Fatalf("first sync failed: %v", err)
	}

	gotAlpha, err := os.ReadFile(filepath.Join(cfg.OutputDir, "alpha"))
	if err != nil || string(gotAlpha) != "plain-alpha-1" {
		t.Fatalf("alpha = %q, err = %v", gotAlpha, err)
	}
	gotBeta, err := os.ReadFile(filepath.Join(cfg.OutputDir, "beta"))
	if err != nil || string(gotBeta) != "plain-beta-1" {
		t.Fatalf("beta = %q, err = %v", gotBeta, err)
	}

	var reloaded []string
	for _, c := range calls {
		if c.bin == cfg.SystemctlBin {
			if len(c.args) != 3 || c.args[0] != "try-reload-or-restart" || c.args[1] != "--no-block" {
				t.Fatalf("unexpected systemctl args: %v", c.args)
			}
			reloaded = append(reloaded, c.args[2])
		}
	}
	if !reflect.DeepEqual(reloaded, []string{"alpha.service", "beta.service"}) {
		t.Fatalf("reloaded = %v, want [alpha.service beta.service]", reloaded)
	}

	// Second sync with identical ciphertext/plaintext: should not reload any unit.
	calls = nil
	if err := s.sync(cfg); err != nil {
		t.Fatalf("second sync failed: %v", err)
	}
	for _, c := range calls {
		if c.bin == cfg.SystemctlBin {
			t.Fatalf("unexpected systemctl call on unchanged sync: %v", c.args)
		}
	}
}

func TestRotationReloadsOnlyChangedUnit(t *testing.T) {
	cfg := newTestConfig(t)
	seedRepoFiles(t, cfg.RepoDir, map[string]string{
		"backup/password":               "enc-alpha-1",
		"hosts/pannu/netbird-setup-key": "enc-beta-1",
	})

	var reloaded []string
	s := &syncer{
		stderr: &bytes.Buffer{},
		chown:  func(path, owner, group string) error { return nil },
		run: func(env []string, bin string, args ...string) ([]byte, error) {
			switch bin {
			case cfg.GitBin:
				return nil, nil
			case cfg.SopsBin:
				data, err := os.ReadFile(args[len(args)-1])
				return []byte(strings.Replace(string(data), "enc-", "plain-", 1)), err
			case cfg.SystemctlBin:
				reloaded = append(reloaded, args[2])
				return nil, nil
			}
			return nil, nil
		},
	}

	if err := s.sync(cfg); err != nil {
		t.Fatalf("initial sync: %v", err)
	}

	// Rotate only beta.
	reloaded = nil
	if err := os.WriteFile(filepath.Join(cfg.RepoDir, "hosts/pannu/netbird-setup-key"), []byte("enc-beta-2"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := s.sync(cfg); err != nil {
		t.Fatalf("rotation sync: %v", err)
	}

	gotBeta, _ := os.ReadFile(filepath.Join(cfg.OutputDir, "beta"))
	if string(gotBeta) != "plain-beta-2" {
		t.Fatalf("beta = %q, want plain-beta-2", gotBeta)
	}
	if !reflect.DeepEqual(reloaded, []string{"beta.service"}) {
		t.Fatalf("reloaded = %v, want [beta.service]", reloaded)
	}
}

func TestOfflineFallbackWithCacheAndFailureWithoutCache(t *testing.T) {
	cfg := newTestConfig(t)
	var stderr bytes.Buffer

	offlineSyncer := &syncer{
		stderr: &stderr,
		chown:  func(path, owner, group string) error { return nil },
		run: func(env []string, bin string, args ...string) ([]byte, error) {
			switch bin {
			case cfg.GitBin:
				return nil, errors.New("network unreachable")
			case cfg.SopsBin:
				data, err := os.ReadFile(args[len(args)-1])
				return []byte("dec:" + string(data)), err
			case cfg.SystemctlBin:
				return nil, nil
			}
			return nil, nil
		},
	}

	// Without cache, offline must fail loudly.
	if err := offlineSyncer.sync(cfg); err == nil {
		t.Fatal("expected error when offline with no cached repo")
	}

	// With cache, offline should warn and decrypt from cached checkout.
	seedRepoFiles(t, cfg.RepoDir, map[string]string{
		"backup/password":               "cached-a",
		"hosts/pannu/netbird-setup-key": "cached-b",
	})
	if err := offlineSyncer.sync(cfg); err != nil {
		t.Fatalf("expected offline fallback to succeed with cache, got: %v", err)
	}
	if !strings.Contains(stderr.String(), "using cached checkout") {
		t.Fatalf("expected warning in stderr, got: %q", stderr.String())
	}
	got, _ := os.ReadFile(filepath.Join(cfg.OutputDir, "alpha"))
	if string(got) != "dec:cached-a" {
		t.Fatalf("alpha = %q, want dec:cached-a", got)
	}
}

func TestMissingFileOrDecryptFailurePreservesLiveSecrets(t *testing.T) {
	cfg := newTestConfig(t)
	seedRepoFiles(t, cfg.RepoDir, map[string]string{
		"backup/password":               "enc-alpha-1",
		"hosts/pannu/netbird-setup-key": "enc-beta-1",
	})

	failBeta := false
	s := &syncer{
		stderr: &bytes.Buffer{},
		chown:  func(path, owner, group string) error { return nil },
		run: func(env []string, bin string, args ...string) ([]byte, error) {
			switch bin {
			case cfg.GitBin:
				return nil, nil
			case cfg.SopsBin:
				src := args[len(args)-1]
				if failBeta && strings.HasSuffix(src, "netbird-setup-key") {
					return nil, errors.New("sops decrypt failed")
				}
				data, err := os.ReadFile(src)
				return []byte(strings.Replace(string(data), "enc-", "plain-", 1)), err
			case cfg.SystemctlBin:
				return nil, nil
			}
			return nil, nil
		},
	}

	if err := s.sync(cfg); err != nil {
		t.Fatalf("initial sync: %v", err)
	}

	// Case 1: alpha changes, beta fails to decrypt -> alpha must NOT be updated on disk.
	if err := os.WriteFile(filepath.Join(cfg.RepoDir, "backup/password"), []byte("enc-alpha-2"), 0o600); err != nil {
		t.Fatal(err)
	}
	failBeta = true
	if err := s.sync(cfg); err == nil {
		t.Fatal("expected decrypt failure")
	}
	gotAlpha, _ := os.ReadFile(filepath.Join(cfg.OutputDir, "alpha"))
	if string(gotAlpha) != "plain-alpha-1" {
		t.Fatalf("alpha was modified on failed sync: got %q, want plain-alpha-1", gotAlpha)
	}

	// Case 2: beta file deleted -> must fail and preserve live secrets.
	failBeta = false
	if err := os.Remove(filepath.Join(cfg.RepoDir, "hosts/pannu/netbird-setup-key")); err != nil {
		t.Fatal(err)
	}
	if err := s.sync(cfg); err == nil {
		t.Fatal("expected missing-file failure")
	}
	gotAlpha, _ = os.ReadFile(filepath.Join(cfg.OutputDir, "alpha"))
	gotBeta, _ := os.ReadFile(filepath.Join(cfg.OutputDir, "beta"))
	if string(gotAlpha) != "plain-alpha-1" || string(gotBeta) != "plain-beta-1" {
		t.Fatalf("live secrets changed on missing-file failure: alpha=%q beta=%q", gotAlpha, gotBeta)
	}
}

func TestValidateConfigRejectsTraversal(t *testing.T) {
	cfg := newTestConfig(t)
	cfg.Secrets[0].Source = "../escape"
	if err := validateConfig(cfg); err == nil {
		t.Fatal("expected path traversal source to be rejected")
	}

	cfg = newTestConfig(t)
	cfg.Secrets[0].Name = "sub/name"
	if err := validateConfig(cfg); err == nil {
		t.Fatal("expected slash in secret name to be rejected")
	}
}
