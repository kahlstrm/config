package main

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeExecutable(t *testing.T, dir, name, content string) string {
	t.Helper()
	p := filepath.Join(dir, name)
	if err := os.WriteFile(p, []byte(content), 0o755); err != nil {
		t.Fatalf("write %s: %v", name, err)
	}
	return p
}

func TestParseNoctaliaLocked(t *testing.T) {
	locked, err := parseNoctaliaLocked([]byte(`{"locked": true, "barVisible": false}`))
	if err != nil || !locked {
		t.Fatalf("expected locked=true, got locked=%v err=%v", locked, err)
	}

	locked, err = parseNoctaliaLocked([]byte(`{"locked": false}`))
	if err != nil || locked {
		t.Fatalf("expected locked=false, got locked=%v err=%v", locked, err)
	}

	if _, err := parseNoctaliaLocked([]byte(`not-json`)); err == nil {
		t.Fatal("expected error for invalid JSON")
	}
}

func TestGhosttyArgs(t *testing.T) {
	got := ghosttyArgs("/bin/screensaver", "/store/banner.txt", "/store/ttfx", 50, 1500*time.Millisecond)
	joined := strings.Join(got, " ")
	for _, want := range []string{
		"--gtk-single-instance=false",
		"--quit-after-last-window-closed=true",
		"--class=local.screensaver",
		"--fullscreen=true",
		"--background=#000000",
		"--background-opacity=1",
		"--font-size=24",
		"--cursor-opacity=0",
		"--confirm-close-surface=false",
		"--window-decoration=false",
		"-e /bin/screensaver run --banner /store/banner.txt --ttfx /store/ttfx --frame-rate 50 --hold 1.5s",
	} {
		if !strings.Contains(joined, want) {
			t.Errorf("ghosttyArgs missing %q in %q", want, joined)
		}
	}
}

func TestStartSkipsWhenLocked(t *testing.T) {
	dir := t.TempDir()
	marker := filepath.Join(dir, "ghostty-called")
	fakeNoctalia := writeExecutable(t, dir, "noctalia", "#!/bin/sh\necho '{\"locked\":true}'\n")
	fakeGhostty := writeExecutable(t, dir, "ghostty", "#!/bin/sh\ntouch "+marker+"\n")
	lockFile := filepath.Join(dir, "screensaver.lock")

	var stderr bytes.Buffer
	err := startScreensaver(context.Background(), startConfig{
		banner:      filepath.Join(dir, "banner.txt"),
		ttfxBin:     "/bin/true",
		ghosttyBin:  fakeGhostty,
		noctaliaBin: fakeNoctalia,
		lockFile:    lockFile,
		frameRate:   50,
		hold:        time.Millisecond,
		stderr:      &stderr,
	})
	if err != nil {
		t.Fatalf("startScreensaver returned error: %v", err)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatal("ghostty should not have been launched while session is locked")
	}
}

func TestStartCancelledDuringStatusCheck(t *testing.T) {
	dir := t.TempDir()
	statusStarted := filepath.Join(dir, "status-started")
	ghosttyCalled := filepath.Join(dir, "ghostty-called")
	lockFile := filepath.Join(dir, "screensaver.lock")
	banner := filepath.Join(dir, "banner.txt")
	if err := os.WriteFile(banner, []byte("KIUAS\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	slowNoctalia := writeExecutable(t, dir, "noctalia", "#!/bin/sh\ntouch "+statusStarted+"\nsleep 5\necho '{\"locked\":false}'\n")
	fakeGhostty := writeExecutable(t, dir, "ghostty", "#!/bin/sh\ntouch "+ghosttyCalled+"\n")

	child := exec.Command(os.Args[0], "-test.run=TestHelperStartProcess")
	child.Env = append(os.Environ(),
		"SCREENSAVER_TEST_HELPER=1",
		"SCREENSAVER_TEST_BANNER="+banner,
		"SCREENSAVER_TEST_GHOSTTY="+fakeGhostty,
		"SCREENSAVER_TEST_NOCTALIA="+slowNoctalia,
		"SCREENSAVER_TEST_LOCK="+lockFile,
	)
	if err := child.Start(); err != nil {
		t.Fatalf("start helper child: %v", err)
	}
	defer func() { _ = child.Process.Kill() }()

	deadline := time.Now().Add(3 * time.Second)
	for {
		if _, err := os.Stat(statusStarted); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("timed out waiting for status query to begin")
		}
		time.Sleep(10 * time.Millisecond)
	}

	if err := stopScreensaver(lockFile); err != nil {
		t.Fatalf("stopScreensaver failed during startup status query: %v", err)
	}

	done := make(chan error, 1)
	go func() { done <- child.Wait() }()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("helper child exited with error after stop during status check: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for helper child to exit after stop during status check")
	}

	if _, err := os.Stat(ghosttyCalled); !os.IsNotExist(err) {
		t.Fatal("ghostty should not have launched after stop arrived during status query")
	}
}

func TestStartStopAndSingleInstanceLock(t *testing.T) {
	dir := t.TempDir()
	started := filepath.Join(dir, "started")
	secondMarker := filepath.Join(dir, "second")
	fakeNoctalia := writeExecutable(t, dir, "noctalia", "#!/bin/sh\necho '{\"locked\":false}'\n")
	fakeGhostty := writeExecutable(t, dir, "ghostty", "#!/bin/sh\nif [ -f "+started+" ]; then touch "+secondMarker+"; exit 0; fi\ntouch "+started+"\ntrap 'exit 0' TERM INT\nsleep 30\n")
	lockFile := filepath.Join(dir, "screensaver.lock")

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	done := make(chan error, 1)
	var stderr bytes.Buffer
	go func() {
		done <- startScreensaver(ctx, startConfig{
			banner:      filepath.Join(dir, "banner.txt"),
			ttfxBin:     "/bin/true",
			ghosttyBin:  fakeGhostty,
			noctaliaBin: fakeNoctalia,
			lockFile:    lockFile,
			frameRate:   50,
			hold:        time.Millisecond,
			stderr:      &stderr,
		})
	}()

	// Wait until the first fake ghostty starts.
	deadline := time.Now().Add(3 * time.Second)
	for {
		if _, err := os.Stat(started); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("timed out waiting for fake ghostty to start")
		}
		time.Sleep(10 * time.Millisecond)
	}

	// Second concurrent start must be a no-op because flock is held.
	err := startScreensaver(context.Background(), startConfig{
		banner:      filepath.Join(dir, "banner.txt"),
		ttfxBin:     "/bin/true",
		ghosttyBin:  fakeGhostty,
		noctaliaBin: fakeNoctalia,
		lockFile:    lockFile,
		frameRate:   50,
		hold:        time.Millisecond,
		stderr:      &stderr,
	})
	if err != nil {
		t.Fatalf("second startScreensaver returned error: %v", err)
	}
	if _, err := os.Stat(secondMarker); !os.IsNotExist(err) {
		t.Fatal("second startScreensaver spawned duplicate ghostty")
	}

	// Stopping from a separate PID should fail-safe: here our test process owns the lock,
	// so verify cancel cleanly exits and stopScreensaver on an idle lockfile is a no-op.
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("first startScreensaver returned error: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for screensaver to stop after cancel")
	}

	if err := stopScreensaver(lockFile); err != nil {
		t.Fatalf("stopScreensaver on idle lockfile failed: %v", err)
	}
	if err := stopScreensaver(filepath.Join(dir, "missing.lock")); err != nil {
		t.Fatalf("stopScreensaver on missing lockfile failed: %v", err)
	}
}

func TestRunLoopRunsAndStopsOnCancel(t *testing.T) {
	dir := t.TempDir()
	fakeTTFX := writeExecutable(t, dir, "ttfx", "#!/bin/sh\ncat\n")

	ctx, cancel := context.WithCancel(context.Background())
	var out, errBuf bytes.Buffer
	done := make(chan error, 1)
	go func() {
		done <- runLoop(ctx, runConfig{
			ttfxBin:   fakeTTFX,
			banner:    []byte("KIUAS\n"),
			frameRate: 50,
			hold:      20 * time.Millisecond,
			stdout:    &out,
			stderr:    &errBuf,
		})
	}()

	time.Sleep(60 * time.Millisecond)
	cancel()

	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("runLoop returned error: %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for runLoop to stop")
	}

	if count := strings.Count(out.String(), "KIUAS"); count < 2 {
		t.Fatalf("expected at least 2 iterations, got %d (%q)", count, out.String())
	}
}

func TestRunLoopReturnsErrorOnTTFXFailure(t *testing.T) {
	dir := t.TempDir()
	failingTTFX := writeExecutable(t, dir, "ttfx", "#!/bin/sh\nexit 7\n")

	var out, errBuf bytes.Buffer
	err := runLoop(context.Background(), runConfig{
		ttfxBin:   failingTTFX,
		banner:    []byte("KIUAS\n"),
		frameRate: 50,
		hold:      time.Millisecond,
		stdout:    &out,
		stderr:    &errBuf,
	})
	if err == nil {
		t.Fatal("expected error when ttfx fails")
	}
}

func TestHelperStartProcess(t *testing.T) {
	if os.Getenv("SCREENSAVER_TEST_HELPER") != "1" {
		return
	}
	args := []string{
		"--banner", os.Getenv("SCREENSAVER_TEST_BANNER"),
		"--ghostty", os.Getenv("SCREENSAVER_TEST_GHOSTTY"),
		"--lock-file", os.Getenv("SCREENSAVER_TEST_LOCK"),
	}
	if noctalia := os.Getenv("SCREENSAVER_TEST_NOCTALIA"); noctalia != "" {
		args = append(args, "--noctalia", noctalia)
	} else {
		args = append(args, "--force")
	}
	err := cmdStart(args, os.Stderr)
	if err != nil {
		os.Exit(2)
	}
	os.Exit(0)
}

func TestStopSignalsRunningProcess(t *testing.T) {
	dir := t.TempDir()
	started := filepath.Join(dir, "started")
	lockFile := filepath.Join(dir, "screensaver.lock")
	banner := filepath.Join(dir, "banner.txt")
	if err := os.WriteFile(banner, []byte("KIUAS\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	fakeGhostty := writeExecutable(t, dir, "ghostty", "#!/bin/sh\ntouch "+started+"\ntrap 'exit 0' TERM INT\nsleep 30\n")

	child := exec.Command(os.Args[0], "-test.run=TestHelperStartProcess")
	child.Env = append(os.Environ(),
		"SCREENSAVER_TEST_HELPER=1",
		"SCREENSAVER_TEST_BANNER="+banner,
		"SCREENSAVER_TEST_GHOSTTY="+fakeGhostty,
		"SCREENSAVER_TEST_LOCK="+lockFile,
	)
	if err := child.Start(); err != nil {
		t.Fatalf("start helper child: %v", err)
	}
	defer func() { _ = child.Process.Kill() }()

	deadline := time.Now().Add(3 * time.Second)
	for {
		if _, err := os.Stat(started); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("timed out waiting for helper child to start fake ghostty")
		}
		time.Sleep(10 * time.Millisecond)
	}

	if err := stopScreensaver(lockFile); err != nil {
		t.Fatalf("stopScreensaver failed: %v", err)
	}

	done := make(chan error, 1)
	go func() { done <- child.Wait() }()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("helper child exited with error after stop: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for helper child to exit after stop")
	}
}
