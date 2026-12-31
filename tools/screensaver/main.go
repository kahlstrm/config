package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	defaultTTFX   = "ttfx"
	defaultBanner = ""
)

type noctaliaStatus struct {
	Locked bool `json:"locked"`
}

func main() {
	if err := runCLI(os.Args[1:], os.Stdout, os.Stderr); err != nil {
		fmt.Fprintf(os.Stderr, "screensaver: %v\n", err)
		os.Exit(1)
	}
}

func runCLI(args []string, stdout, stderr io.Writer) error {
	cmd := "start"
	if len(args) > 0 && !strings.HasPrefix(args[0], "-") {
		cmd = args[0]
		args = args[1:]
	}

	switch cmd {
	case "start":
		return cmdStart(args, stderr)
	case "run":
		return cmdRun(args, stdout, stderr)
	case "stop":
		return cmdStop(args)
	default:
		return fmt.Errorf("unknown command %q (expected start, run, or stop)", cmd)
	}
}

func defaultLockPath() string {
	if dir := os.Getenv("XDG_RUNTIME_DIR"); dir != "" {
		return filepath.Join(dir, "screensaver.lock")
	}
	return filepath.Join(os.TempDir(), fmt.Sprintf("screensaver-%d.lock", os.Getuid()))
}

func resolveDefaults(ttfxBin, banner string) (string, string) {
	if ttfxBin == "" {
		if defaultTTFX != "" {
			ttfxBin = defaultTTFX
		} else {
			ttfxBin = "ttfx"
		}
	}
	if banner == "" {
		banner = defaultBanner
	}
	return ttfxBin, banner
}

func parseNoctaliaLocked(raw []byte) (bool, error) {
	var st noctaliaStatus
	if err := json.Unmarshal(raw, &st); err != nil {
		return false, fmt.Errorf("decode noctalia status: %w", err)
	}
	return st.Locked, nil
}

func checkSessionLocked(ctx context.Context, noctaliaBin string) (bool, error) {
	cmd := exec.CommandContext(ctx, noctaliaBin, "msg", "status")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process == nil {
			return nil
		}
		return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
	}
	cmd.WaitDelay = 100 * time.Millisecond
	out, err := cmd.Output()
	if err != nil {
		return false, fmt.Errorf("query %s msg status: %w", noctaliaBin, err)
	}
	return parseNoctaliaLocked(out)
}

func ghosttyArgs(selfExe, banner, ttfxBin string, frameRate int, hold time.Duration) []string {
	return []string{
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
		"-e",
		selfExe,
		"run",
		"--banner", banner,
		"--ttfx", ttfxBin,
		"--frame-rate", strconv.Itoa(frameRate),
		"--hold", hold.String(),
	}
}

func cmdStart(args []string, stderr io.Writer) error {
	fs := flag.NewFlagSet("start", flag.ContinueOnError)
	fs.SetOutput(stderr)
	force := fs.Bool("force", false, "launch even if session reports locked")
	bannerFlag := fs.String("banner", "", "path to banner text file")
	ttfxFlag := fs.String("ttfx", "", "path to ttfx binary")
	ghosttyBin := fs.String("ghostty", "ghostty", "path to ghostty binary")
	noctaliaBin := fs.String("noctalia", "noctalia", "path to noctalia binary")
	lockFile := fs.String("lock-file", defaultLockPath(), "path to lock/pid file")
	frameRate := fs.Int("frame-rate", 50, "animation frame rate")
	hold := fs.Duration("hold", 1500*time.Millisecond, "pause between effects")
	if err := fs.Parse(args); err != nil {
		return err
	}

	ttfxBin, banner := resolveDefaults(*ttfxFlag, *bannerFlag)
	if banner == "" {
		return errors.New("banner file path is required")
	}

	ctx, stopSignals := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	defer stopSignals()

	return startScreensaver(ctx, startConfig{
		force:       *force,
		banner:      banner,
		ttfxBin:     ttfxBin,
		ghosttyBin:  *ghosttyBin,
		noctaliaBin: *noctaliaBin,
		lockFile:    *lockFile,
		frameRate:   *frameRate,
		hold:        *hold,
		stderr:      stderr,
	})
}

type startConfig struct {
	force       bool
	banner      string
	ttfxBin     string
	ghosttyBin  string
	noctaliaBin string
	lockFile    string
	frameRate   int
	hold        time.Duration
	stderr      io.Writer
}

func startScreensaver(ctx context.Context, cfg startConfig) error {
	lock, acquired, err := acquireLock(cfg.lockFile)
	if err != nil {
		return err
	}
	if !acquired {
		return nil
	}
	defer func() {
		if err := releaseLock(lock); err != nil {
			fmt.Fprintf(cfg.stderr, "screensaver: warning: release lock: %v\n", err)
		}
	}()

	if !cfg.force && cfg.noctaliaBin != "" {
		qctx, cancel := context.WithTimeout(ctx, 2*time.Second)
		locked, err := checkSessionLocked(qctx, cfg.noctaliaBin)
		cancel()
		if ctx.Err() != nil {
			return nil
		}
		if err != nil {
			fmt.Fprintf(cfg.stderr, "screensaver: warning: %v\n", err)
		} else if locked {
			return nil
		}
	}

	if ctx.Err() != nil {
		return nil
	}

	selfExe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("resolve executable: %w", err)
	}

	cmd := exec.Command(cfg.ghosttyBin, ghosttyArgs(selfExe, cfg.banner, cfg.ttfxBin, cfg.frameRate, cfg.hold)...)
	cmd.Stderr = cfg.stderr
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("start %s: %w", cfg.ghosttyBin, err)
	}

	waitCh := make(chan error, 1)
	go func() {
		waitCh <- cmd.Wait()
	}()

	select {
	case err := <-waitCh:
		if err != nil && ctx.Err() == nil {
			return fmt.Errorf("ghostty exited: %w", err)
		}
		return nil
	case <-ctx.Done():
		terminateProcessGroup(cmd.Process.Pid, waitCh, 2*time.Second)
		return nil
	}
}

func acquireLock(path string) (*os.File, bool, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, false, fmt.Errorf("create lock dir for %s: %w", path, err)
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, false, fmt.Errorf("open lock file %s: %w", path, err)
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		_ = f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) || errors.Is(err, syscall.EAGAIN) {
			return nil, false, nil
		}
		return nil, false, fmt.Errorf("flock %s: %w", path, err)
	}
	if err := f.Truncate(0); err != nil {
		_ = f.Close()
		return nil, false, fmt.Errorf("truncate lock file %s: %w", path, err)
	}
	if _, err := f.Seek(0, io.SeekStart); err != nil {
		_ = f.Close()
		return nil, false, fmt.Errorf("seek lock file %s: %w", path, err)
	}
	if _, err := fmt.Fprintf(f, "%d\n", os.Getpid()); err != nil {
		_ = f.Close()
		return nil, false, fmt.Errorf("write pid to %s: %w", path, err)
	}
	if err := f.Sync(); err != nil {
		_ = f.Close()
		return nil, false, fmt.Errorf("sync lock file %s: %w", path, err)
	}
	return f, true, nil
}

func releaseLock(f *os.File) error {
	var firstErr error
	if err := f.Truncate(0); err != nil {
		firstErr = err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_UN); err != nil && firstErr == nil {
		firstErr = err
	}
	if err := f.Close(); err != nil && firstErr == nil {
		firstErr = err
	}
	return firstErr
}

func cmdStop(args []string) error {
	fs := flag.NewFlagSet("stop", flag.ContinueOnError)
	lockFile := fs.String("lock-file", defaultLockPath(), "path to lock/pid file")
	if err := fs.Parse(args); err != nil {
		return err
	}
	return stopScreensaver(*lockFile)
}

func stopScreensaver(lockPath string) error {
	f, err := os.OpenFile(lockPath, os.O_RDWR, 0)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return fmt.Errorf("open lock file %s: %w", lockPath, err)
	}
	defer f.Close()

	// If we can acquire the flock, no screensaver holds it.
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err == nil {
		_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
		return nil
	} else if !errors.Is(err, syscall.EWOULDBLOCK) && !errors.Is(err, syscall.EAGAIN) {
		return fmt.Errorf("flock %s: %w", lockPath, err)
	}

	raw, err := io.ReadAll(f)
	if err != nil {
		return fmt.Errorf("read pid from %s: %w", lockPath, err)
	}
	pidStr := strings.TrimSpace(string(raw))
	if pidStr == "" {
		return nil
	}
	pid, err := strconv.Atoi(pidStr)
	if err != nil || pid <= 0 {
		return fmt.Errorf("invalid pid %q in %s", pidStr, lockPath)
	}
	if err := syscall.Kill(pid, syscall.SIGTERM); err != nil && !errors.Is(err, syscall.ESRCH) {
		return fmt.Errorf("signal pid %d: %w", pid, err)
	}
	return nil
}

func cmdRun(args []string, stdout, stderr io.Writer) error {
	fs := flag.NewFlagSet("run", flag.ContinueOnError)
	fs.SetOutput(stderr)
	bannerFlag := fs.String("banner", "", "path to banner text file")
	ttfxFlag := fs.String("ttfx", "", "path to ttfx binary")
	frameRate := fs.Int("frame-rate", 50, "animation frame rate")
	hold := fs.Duration("hold", 1500*time.Millisecond, "pause between effects")
	if err := fs.Parse(args); err != nil {
		return err
	}

	ttfxBin, bannerPath := resolveDefaults(*ttfxFlag, *bannerFlag)
	if bannerPath == "" {
		return errors.New("banner file path is required")
	}
	banner, err := os.ReadFile(bannerPath)
	if err != nil {
		return fmt.Errorf("read banner %s: %w", bannerPath, err)
	}
	if len(bytes.TrimSpace(banner)) == 0 {
		return fmt.Errorf("banner %s is empty", bannerPath)
	}

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	defer cancel()

	restoreTTY := watchTTYKeypress(ctx, cancel, stderr)
	defer restoreTTY()

	return runLoop(ctx, runConfig{
		ttfxBin:   ttfxBin,
		banner:    banner,
		frameRate: *frameRate,
		hold:      *hold,
		stdout:    stdout,
		stderr:    stderr,
	})
}

type runConfig struct {
	ttfxBin   string
	banner    []byte
	frameRate int
	hold      time.Duration
	stdout    io.Writer
	stderr    io.Writer
}

func runLoop(ctx context.Context, cfg runConfig) error {
	ttfxArgs := []string{
		"--canvas-width", "0",
		"--canvas-height", "0",
		"--anchor-canvas", "c",
		"--anchor-text", "c",
		"--reuse-canvas",
		"--no-eol",
		"--no-restore-cursor",
		"--frame-rate", strconv.Itoa(cfg.frameRate),
		"--random-effect",
	}

	for ctx.Err() == nil {
		cmd := exec.Command(cfg.ttfxBin, ttfxArgs...)
		cmd.Stdin = bytes.NewReader(cfg.banner)
		cmd.Stdout = cfg.stdout
		cmd.Stderr = cfg.stderr
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		if err := cmd.Start(); err != nil {
			return fmt.Errorf("start %s: %w", cfg.ttfxBin, err)
		}

		waitCh := make(chan error, 1)
		go func() {
			waitCh <- cmd.Wait()
		}()

		select {
		case err := <-waitCh:
			if ctx.Err() != nil {
				return nil
			}
			if err != nil {
				return fmt.Errorf("%s failed: %w", cfg.ttfxBin, err)
			}
		case <-ctx.Done():
			terminateProcessGroup(cmd.Process.Pid, waitCh, 250*time.Millisecond)
			return nil
		}

		if cfg.hold > 0 {
			timer := time.NewTimer(cfg.hold)
			select {
			case <-ctx.Done():
				timer.Stop()
				return nil
			case <-timer.C:
			}
		}
	}
	return nil
}

func terminateProcessGroup(pid int, waitCh <-chan error, grace time.Duration) {
	_ = syscall.Kill(pid, syscall.SIGTERM)
	_ = syscall.Kill(-pid, syscall.SIGTERM)
	timer := time.NewTimer(grace)
	defer timer.Stop()
	select {
	case <-waitCh:
		return
	case <-timer.C:
		_ = syscall.Kill(-pid, syscall.SIGKILL)
		<-waitCh
	}
}

func watchTTYKeypress(ctx context.Context, cancel context.CancelFunc, stderr io.Writer) func() {
	tty, err := os.Open("/dev/tty")
	if err != nil {
		return func() {}
	}
	fd := tty.Fd()
	var orig syscall.Termios
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, syscall.TCGETS, uintptr(unsafe.Pointer(&orig))); errno != 0 {
		_ = tty.Close()
		return func() {}
	}

	raw := orig
	raw.Lflag &^= syscall.ICANON | syscall.ECHO
	raw.Cc[syscall.VMIN] = 0
	raw.Cc[syscall.VTIME] = 1 // 100ms poll so SIGTERM exits promptly without blocking tty.Close
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, syscall.TCSETS, uintptr(unsafe.Pointer(&raw))); errno != 0 {
		fmt.Fprintf(stderr, "screensaver: warning: set tty raw mode: %v\n", errno)
		_ = tty.Close()
		return func() {}
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 1)
		for ctx.Err() == nil {
			n, err := syscall.Read(int(fd), buf)
			if n > 0 {
				cancel()
				return
			}
			if err != nil && !errors.Is(err, syscall.EINTR) {
				cancel()
				return
			}
		}
	}()

	return func() {
		cancel()
		<-done
		_, _, _ = syscall.Syscall(syscall.SYS_IOCTL, fd, syscall.TCSETS, uintptr(unsafe.Pointer(&orig)))
		_ = tty.Close()
	}
}
