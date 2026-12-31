package drm

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"kahlstrm/config/steam-display/internal/edid"
)

type fakeEnv struct {
	sysDRM   string
	debugDRI string
	stateDir string
	cardDir  string
	virtDir  string
	tvDir    string
	kvmDir   string
	edidPath string
	uevent   string
}

func newFakeEnv(t *testing.T) *fakeEnv {
	t.Helper()
	root := t.TempDir()
	sysDRM := filepath.Join(root, "sys", "class", "drm")
	debugDRI := filepath.Join(root, "sys", "kernel", "debug", "dri")
	stateDir := filepath.Join(root, "run", "steam-display")

	// Add an unrelated card0 (no DP-2) to verify dynamic card discovery picks card1.
	card0 := filepath.Join(sysDRM, "card0")
	if err := os.MkdirAll(card0, 0o755); err != nil {
		t.Fatal(err)
	}

	card1 := filepath.Join(sysDRM, "card1")
	virtDir := filepath.Join(sysDRM, "card1-DP-2")
	tvDir := filepath.Join(sysDRM, "card1-HDMI-A-1")
	kvmDir := filepath.Join(sysDRM, "card1-DP-1")
	edidDir := filepath.Join(debugDRI, "1", "DP-2")

	for _, dir := range []string{card1, virtDir, tvDir, kvmDir, edidDir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}

	writeFile(t, filepath.Join(card1, "uevent"), "")
	writeFile(t, filepath.Join(virtDir, "status"), "disconnected\n")
	writeFile(t, filepath.Join(virtDir, "enabled"), "disabled\n")
	writeFile(t, filepath.Join(virtDir, "dpms"), "Off\n")
	writeFile(t, filepath.Join(virtDir, "modes"), "")
	writeFile(t, filepath.Join(tvDir, "status"), "connected\n")
	writeFile(t, filepath.Join(tvDir, "enabled"), "enabled\n")
	writeFile(t, filepath.Join(tvDir, "dpms"), "On\n")
	writeFile(t, filepath.Join(tvDir, "modes"), "3840x2160\n")
	writeFile(t, filepath.Join(kvmDir, "status"), "connected\n")
	writeFile(t, filepath.Join(kvmDir, "enabled"), "disabled\n")
	writeFile(t, filepath.Join(kvmDir, "dpms"), "Off\n")
	writeFile(t, filepath.Join(kvmDir, "modes"), "1920x1080\n")
	edidPath := filepath.Join(edidDir, "edid_override")
	writeFile(t, edidPath, "")

	return &fakeEnv{
		sysDRM:   sysDRM,
		debugDRI: debugDRI,
		stateDir: stateDir,
		cardDir:  card1,
		virtDir:  virtDir,
		tvDir:    tvDir,
		kvmDir:   kvmDir,
		edidPath: edidPath,
		uevent:   filepath.Join(card1, "uevent"),
	}
}

func writeFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func readFile(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func (f *fakeEnv) controller(sleepFn func(time.Duration)) *Controller {
	return &Controller{
		SysDRMDir:        f.sysDRM,
		DebugDRIDir:      f.debugDRI,
		StateDir:         f.stateDir,
		VirtualConnector: "DP-2",
		TVConnector:      "HDMI-A-1",
		KVMConnector:     "DP-1",
		WaitTimeout:      50 * time.Millisecond,
		PollInterval:     5 * time.Millisecond,
		Sleep:            sleepFn,
	}
}

func TestStreamConnectsWithoutTouchingPhysicalConnectors(t *testing.T) {
	env := newFakeEnv(t)
	polls := 0
	ctrl := env.controller(func(time.Duration) {
		polls++
		if polls == 2 {
			writeFile(t, filepath.Join(env.virtDir, "enabled"), "enabled\n")
			writeFile(t, filepath.Join(env.virtDir, "modes"), "3840x2160\n")
		}
	})

	spec := edid.Spec{Width: 3840, Height: 2160, FPS: 240, HDR: false}
	if err := ctrl.Stream(spec); err != nil {
		t.Fatalf("Stream failed: %v", err)
	}

	if got := readFile(t, filepath.Join(env.virtDir, "status")); got != "on" {
		t.Errorf("DP-2 status = %q, want %q", got, "on")
	}
	if got := readFile(t, filepath.Join(env.tvDir, "status")); got != "connected\n" {
		t.Errorf("HDMI-A-1 status was modified to %q; streaming must never touch TV", got)
	}
	if got := readFile(t, filepath.Join(env.kvmDir, "status")); got != "connected\n" {
		t.Errorf("DP-1 status was modified to %q; streaming must never touch KVM", got)
	}
	edidBytes, err := os.ReadFile(env.edidPath)
	if err != nil {
		t.Fatal(err)
	}
	if len(edidBytes) != edid.Size {
		t.Errorf("edid_override len = %d, want %d", len(edidBytes), edid.Size)
	}
	if got := readFile(t, env.uevent); got != HotplugEvent {
		t.Errorf("uevent = %q, want %q", got, HotplugEvent)
	}
}

func TestStreamRollsBackOnTimeout(t *testing.T) {
	env := newFakeEnv(t)
	ctrl := env.controller(func(d time.Duration) { time.Sleep(d) })

	err := ctrl.Stream(edid.Spec{Width: 3840, Height: 2160, FPS: 60, HDR: false})
	if err == nil {
		t.Fatal("expected Stream to fail when DP-2 never becomes enabled")
	}
	if got := readFile(t, filepath.Join(env.virtDir, "status")); got != "off" {
		t.Errorf("rollback DP-2 status = %q, want %q", got, "off")
	}
	if got := readFile(t, filepath.Join(env.tvDir, "status")); got != "connected\n" {
		t.Errorf("HDMI-A-1 status was modified to %q during rollback", got)
	}
	edidBytes, _ := os.ReadFile(env.edidPath)
	if !bytes.Equal(edidBytes, []byte("reset")) {
		t.Errorf("rollback edid_override = %q, want exact 5 bytes %q", edidBytes, "reset")
	}
}

func TestTVDisablesVirtualWithoutTouchingPhysicalConnectors(t *testing.T) {
	env := newFakeEnv(t)
	writeFile(t, filepath.Join(env.virtDir, "status"), "on")
	writeFile(t, env.edidPath, strings.Repeat("x", edid.Size))

	ctrl := env.controller(func(time.Duration) {})
	if err := ctrl.TV(); err != nil {
		t.Fatalf("TV() failed: %v", err)
	}

	if got := readFile(t, filepath.Join(env.tvDir, "status")); got != "connected\n" {
		t.Errorf("HDMI-A-1 status was modified to %q; TV() must not touch physical connectors", got)
	}
	if got := readFile(t, filepath.Join(env.kvmDir, "status")); got != "connected\n" {
		t.Errorf("DP-1 status was modified to %q; TV() must not touch physical connectors", got)
	}
	if got := readFile(t, filepath.Join(env.virtDir, "status")); got != "off" {
		t.Errorf("DP-2 status = %q, want off", got)
	}
	edidBytes, _ := os.ReadFile(env.edidPath)
	if !bytes.Equal(edidBytes, []byte("reset")) {
		t.Errorf("edid_override = %q, want exact 5 bytes %q", edidBytes, "reset")
	}
	if got := readFile(t, env.uevent); got != HotplugEvent {
		t.Errorf("uevent = %q, want %q", got, HotplugEvent)
	}
}

func TestStateTransitionsPersist(t *testing.T) {
	env := newFakeEnv(t)
	ctrl := env.controller(func(time.Duration) {
		writeFile(t, filepath.Join(env.virtDir, "enabled"), "enabled\n")
		writeFile(t, filepath.Join(env.virtDir, "modes"), "3024x1964\n")
	})

	if err := ctrl.Stream(edid.Spec{Width: 3024, Height: 1964, FPS: 120, HDR: true}); err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	out, err := ctrl.Status()
	if err != nil {
		t.Fatalf("Status failed: %v", err)
	}
	if !strings.Contains(out, "mode: stream (3024x1964@120 hdr=true)") {
		t.Errorf("Status() = %q, want stream mode details", out)
	}

	if err := ctrl.TV(); err != nil {
		t.Fatalf("TV failed: %v", err)
	}
	out, err = ctrl.Status()
	if err != nil {
		t.Fatalf("Status failed: %v", err)
	}
	if !strings.Contains(out, "mode: tv\n") {
		t.Errorf("Status() = %q, want mode: tv", out)
	}
}
