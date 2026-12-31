package drm

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"

	"kahlstrm/config/steam-display/internal/edid"
)

// HotplugEvent triggers a DRM change uevent so Gamescope re-probes connectors.
const HotplugEvent = "change 00000000-0000-0000-0000-000000000000 HOTPLUG=1"

// Mode represents the display state machine.
type Mode string

const (
	ModeTV     Mode = "tv"
	ModeStream Mode = "stream"
)

// State records the last committed display transition.
type State struct {
	Mode      Mode   `json:"mode"`
	Width     int    `json:"width,omitempty"`
	Height    int    `json:"height,omitempty"`
	FPS       int    `json:"fps,omitempty"`
	HDR       bool   `json:"hdr,omitempty"`
	UpdatedAt string `json:"updated_at"`
}

// Controller manages virtual display transitions for Gamescope/Sunshine.
// It only mutates VirtualConnector; physical connectors (TV, KVM) are never modified.
type Controller struct {
	SysDRMDir        string
	DebugDRIDir      string
	StateDir         string
	VirtualConnector string
	TVConnector      string
	KVMConnector     string
	WaitTimeout      time.Duration
	PollInterval     time.Duration
	Sleep            func(time.Duration)
}

type cardPaths struct {
	cardName       string
	uevent         string
	virtualDir     string
	virtualStatus  string
	virtualEnabled string
	virtualModes   string
	tvDir          string
	kvmDir         string
	edidOverride   string
}

func (c *Controller) sleep(d time.Duration) {
	if c.Sleep != nil {
		c.Sleep(d)
		return
	}
	time.Sleep(d)
}

func (c *Controller) discoverCard() (*cardPaths, error) {
	sysDRM := c.SysDRMDir
	if sysDRM == "" {
		sysDRM = "/sys/class/drm"
	}
	debugDRI := c.DebugDRIDir
	if debugDRI == "" {
		debugDRI = "/sys/kernel/debug/dri"
	}
	entries, err := os.ReadDir(sysDRM)
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", sysDRM, err)
	}

	var cardNames []string
	for _, entry := range entries {
		name := entry.Name()
		if !strings.HasPrefix(name, "card") {
			continue
		}
		suffix := strings.TrimPrefix(name, "card")
		if suffix == "" || !allDigits(suffix) {
			continue
		}
		cardNames = append(cardNames, name)
	}
	sort.Strings(cardNames)

	for _, cardName := range cardNames {
		cardNum := strings.TrimPrefix(cardName, "card")
		virtDir := filepath.Join(sysDRM, cardName+"-"+c.VirtualConnector)
		virtStatus := filepath.Join(virtDir, "status")
		if _, err := os.Stat(virtStatus); err != nil {
			continue
		}
		return &cardPaths{
			cardName:       cardName,
			uevent:         filepath.Join(sysDRM, cardName, "uevent"),
			virtualDir:     virtDir,
			virtualStatus:  virtStatus,
			virtualEnabled: filepath.Join(virtDir, "enabled"),
			virtualModes:   filepath.Join(virtDir, "modes"),
			tvDir:          filepath.Join(sysDRM, cardName+"-"+c.TVConnector),
			kvmDir:         filepath.Join(sysDRM, cardName+"-"+c.KVMConnector),
			edidOverride:   filepath.Join(debugDRI, cardNum, c.VirtualConnector, "edid_override"),
		}, nil
	}
	return nil, fmt.Errorf("no DRM card with connector %s found under %s", c.VirtualConnector, sysDRM)
}

func allDigits(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

func writeString(path, val string) error {
	if err := os.WriteFile(path, []byte(val), 0); err != nil {
		return fmt.Errorf("write %s: %w", path, err)
	}
	return nil
}

func writeBytes(path string, data []byte) error {
	if err := os.WriteFile(path, data, 0); err != nil {
		return fmt.Errorf("write %s: %w", path, err)
	}
	return nil
}

func (c *Controller) stateDir() string {
	if c.StateDir != "" {
		return c.StateDir
	}
	return "/run/steam-display"
}

func (c *Controller) acquireLock() (func(), error) {
	dir := c.stateDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, fmt.Errorf("create state dir %s: %w", dir, err)
	}
	lockPath := filepath.Join(dir, "lock")
	f, err := os.OpenFile(lockPath, os.O_CREATE|os.O_RDWR, 0o644)
	if err != nil {
		return nil, fmt.Errorf("open lock %s: %w", lockPath, err)
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX); err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("flock %s: %w", lockPath, err)
	}
	return func() {
		_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
		_ = f.Close()
	}, nil
}

func (c *Controller) writeState(st State) error {
	dir := c.stateDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("create state dir %s: %w", dir, err)
	}
	st.UpdatedAt = time.Now().UTC().Format(time.RFC3339)
	data, err := json.Marshal(st)
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp := filepath.Join(dir, "state.json.tmp")
	final := filepath.Join(dir, "state.json")
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return fmt.Errorf("write %s: %w", tmp, err)
	}
	if err := os.Rename(tmp, final); err != nil {
		return fmt.Errorf("rename %s -> %s: %w", tmp, final, err)
	}
	return nil
}

func (c *Controller) readState() (State, bool) {
	data, err := os.ReadFile(filepath.Join(c.stateDir(), "state.json"))
	if err != nil {
		return State{}, false
	}
	var st State
	if err := json.Unmarshal(data, &st); err != nil {
		return State{}, false
	}
	return st, true
}

func (c *Controller) disableVirtual(p *cardPaths) error {
	var errs []error
	if err := writeString(p.virtualStatus, "off"); err != nil {
		errs = append(errs, err)
	}
	// Kernel edid_override requires exact 5 bytes "reset" with no trailing newline.
	if err := writeString(p.edidOverride, "reset"); err != nil {
		errs = append(errs, err)
	}
	if err := writeString(p.uevent, HotplugEvent); err != nil {
		errs = append(errs, err)
	}
	if err := c.writeState(State{Mode: ModeTV}); err != nil {
		errs = append(errs, err)
	}
	return errors.Join(errs...)
}

// Stream configures VirtualConnector with a synthesized EDID for spec and waits until
// the connector is enabled and advertises the requested WxH mode. It never touches
// physical connectors (TV, KVM).
func (c *Controller) Stream(spec edid.Spec) error {
	rawEDID, err := edid.Build(spec)
	if err != nil {
		return err
	}
	unlock, err := c.acquireLock()
	if err != nil {
		return err
	}
	defer unlock()

	p, err := c.discoverCard()
	if err != nil {
		return err
	}

	// Force off first so sysfs status_store sees a transition when forcing on and re-probes EDID.
	if err := writeString(p.virtualStatus, "off"); err != nil {
		return err
	}
	if err := writeBytes(p.edidOverride, rawEDID); err != nil {
		return errors.Join(err, c.disableVirtual(p))
	}
	if err := writeString(p.virtualStatus, "on"); err != nil {
		return errors.Join(err, c.disableVirtual(p))
	}
	if err := writeString(p.uevent, HotplugEvent); err != nil {
		return errors.Join(err, c.disableVirtual(p))
	}

	wantMode := fmt.Sprintf("%dx%d", spec.Width, spec.Height)
	timeout := c.WaitTimeout
	if timeout <= 0 {
		timeout = 5 * time.Second
	}
	interval := c.PollInterval
	if interval <= 0 {
		interval = 50 * time.Millisecond
	}

	deadline := time.Now().Add(timeout)
	for {
		enabledBytes, errE := os.ReadFile(p.virtualEnabled)
		modesBytes, errM := os.ReadFile(p.virtualModes)
		if errE == nil && errM == nil && strings.TrimSpace(string(enabledBytes)) == "enabled" {
			for _, line := range strings.Split(string(modesBytes), "\n") {
				if strings.TrimSpace(line) == wantMode {
					return c.writeState(State{
						Mode:   ModeStream,
						Width:  spec.Width,
						Height: spec.Height,
						FPS:    spec.FPS,
						HDR:    spec.HDR,
					})
				}
			}
		}
		if time.Now().After(deadline) {
			rbErr := c.disableVirtual(p)
			return errors.Join(
				fmt.Errorf("timed out waiting for %s to enable mode %s (enabled=%q)", c.VirtualConnector, wantMode, strings.TrimSpace(string(enabledBytes))),
				rbErr,
			)
		}
		c.sleep(interval)
	}
}

// TV disables VirtualConnector and resets its EDID override so Gamescope returns
// to the next priority physical connector automatically.
func (c *Controller) TV() error {
	unlock, err := c.acquireLock()
	if err != nil {
		return err
	}
	defer unlock()

	p, err := c.discoverCard()
	if err != nil {
		return err
	}
	return c.disableVirtual(p)
}

// Status formats a concise human-readable summary of persisted mode and live connector states.
func (c *Controller) Status() (string, error) {
	p, err := c.discoverCard()
	if err != nil {
		return "", err
	}
	var b strings.Builder
	if st, ok := c.readState(); ok {
		if st.Mode == ModeStream {
			fmt.Fprintf(&b, "mode: %s (%dx%d@%d hdr=%t)\n", st.Mode, st.Width, st.Height, st.FPS, st.HDR)
		} else {
			fmt.Fprintf(&b, "mode: %s\n", st.Mode)
		}
	} else {
		fmt.Fprintf(&b, "mode: tv (default)\n")
	}
	for _, conn := range []struct {
		name string
		dir  string
	}{
		{c.TVConnector, p.tvDir},
		{c.VirtualConnector, p.virtualDir},
		{c.KVMConnector, p.kvmDir},
	} {
		status := readTrimmed(filepath.Join(conn.dir, "status"))
		enabled := readTrimmed(filepath.Join(conn.dir, "enabled"))
		dpms := readTrimmed(filepath.Join(conn.dir, "dpms"))
		modes := strings.Split(readTrimmed(filepath.Join(conn.dir, "modes")), "\n")
		firstMode := "-"
		if len(modes) > 0 && modes[0] != "" {
			firstMode = modes[0]
		}
		fmt.Fprintf(&b, "%s-%s: status=%s enabled=%s dpms=%s mode=%s\n",
			p.cardName, conn.name, status, enabled, dpms, firstMode)
	}
	return b.String(), nil
}

func readTrimmed(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return "unknown"
	}
	return strings.TrimSpace(string(data))
}
