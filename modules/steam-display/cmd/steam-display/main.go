package main

import (
	"fmt"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"

	"kahlstrm/config/steam-display/internal/drm"
	"kahlstrm/config/steam-display/internal/edid"
)

var (
	gamescopectlPath = "/run/current-system/sw/bin/gamescopectl"
	sudoPath         = "/run/wrappers/bin/sudo"
	steamUser        = "steam-machine"
	virtualConnector = "DP-2"
	tvConnector      = "HDMI-A-1"
	kvmConnector     = "DP-1"
)

func usage() {
	fmt.Fprintln(os.Stderr, "Usage: steam-display sunshine-do")
	fmt.Fprintln(os.Stderr, "       steam-display sunshine-undo")
	fmt.Fprintln(os.Stderr, "       steam-display stream <width> <height> <fps> <true|false>")
	fmt.Fprintln(os.Stderr, "       steam-display edid <width> <height> <fps> <true|false>")
	fmt.Fprintln(os.Stderr, "       steam-display {tv|status}")
	os.Exit(2)
}

func isSteamUser() bool {
	u, err := user.Current()
	return err == nil && u.Username == steamUser
}

func setCompositeForce(val string) {
	if gamescopectlPath == "" || !isSteamUser() {
		return
	}
	runtimeDir := os.Getenv("XDG_RUNTIME_DIR")
	if runtimeDir == "" {
		runtimeDir = "/run/user/" + strconv.Itoa(os.Geteuid())
	}
	display := os.Getenv("DISPLAY")
	if display == "" {
		display = ":0"
	}
	cmd := exec.Command(gamescopectlPath, "composite_force", val)
	cmd.Env = []string{
		"XDG_RUNTIME_DIR=" + runtimeDir,
		"DISPLAY=" + display,
	}
	if out, err := cmd.CombinedOutput(); err != nil {
		fmt.Fprintf(os.Stderr, "steam-display: warning: gamescopectl composite_force %s failed: %v (%s)\n",
			val, err, strings.TrimSpace(string(out)))
	}
}

func runControl(args ...string) error {
	executable, err := os.Executable()
	if err != nil {
		return err
	}
	control := filepath.Join(filepath.Dir(executable), "steam-display-control")
	sudoArgs := append([]string{"-n", "--", control}, args...)
	cmd := exec.Command(sudoPath, sudoArgs...)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

func parseHDRFlag(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "true", "1", "yes":
		return "true"
	default:
		return "false"
	}
}

func parseEnvMode() (string, string, string, string, error) {
	w := strings.TrimSpace(os.Getenv("SUNSHINE_CLIENT_WIDTH"))
	h := strings.TrimSpace(os.Getenv("SUNSHINE_CLIENT_HEIGHT"))
	fps := strings.TrimSpace(os.Getenv("SUNSHINE_CLIENT_FPS"))
	hdr := parseHDRFlag(os.Getenv("SUNSHINE_CLIENT_HDR"))
	if w == "" || h == "" || fps == "" {
		return "", "", "", "", fmt.Errorf("missing SUNSHINE_CLIENT_WIDTH/HEIGHT/FPS environment variables")
	}
	// Accept fractional FPS strings like "59.94" or "119.88" by rounding to nearest integer.
	fpsFloat, err := strconv.ParseFloat(fps, 64)
	if err != nil {
		return "", "", "", "", fmt.Errorf("invalid SUNSHINE_CLIENT_FPS %q: %w", fps, err)
	}
	fpsInt := int(fpsFloat + 0.5)
	if fpsInt < edid.MinFPS {
		fpsInt = edid.MinFPS
	}
	if fpsInt > edid.MaxFPS {
		fpsInt = edid.MaxFPS
	}
	return w, h, strconv.Itoa(fpsInt), hdr, nil
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}

	switch os.Args[1] {
	case "sunshine-do":
		if len(os.Args) != 2 {
			usage()
		}
		w, h, fps, hdr, err := parseEnvMode()
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
		setCompositeForce("1")
		if err := runControl("stream", w, h, fps, hdr); err != nil {
			setCompositeForce("0")
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
	case "sunshine-undo":
		if len(os.Args) != 2 {
			usage()
		}
		err := runControl("tv")
		setCompositeForce("0")
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
	case "stream":
		if len(os.Args) != 6 {
			usage()
		}
		setCompositeForce("1")
		if err := runControl("stream", os.Args[2], os.Args[3], os.Args[4], os.Args[5]); err != nil {
			setCompositeForce("0")
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
	case "tv":
		if len(os.Args) != 2 {
			usage()
		}
		err := runControl("tv")
		setCompositeForce("0")
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
	case "status":
		if len(os.Args) != 2 {
			usage()
		}
		ctrl := &drm.Controller{
			VirtualConnector: virtualConnector,
			TVConnector:      tvConnector,
			KVMConnector:     kvmConnector,
		}
		out, err := ctrl.Status()
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
		fmt.Print(out)
	case "edid":
		if len(os.Args) != 6 {
			usage()
		}
		w, err1 := strconv.Atoi(os.Args[2])
		h, err2 := strconv.Atoi(os.Args[3])
		fps, err3 := strconv.Atoi(os.Args[4])
		if err1 != nil || err2 != nil || err3 != nil || (os.Args[5] != "true" && os.Args[5] != "false") {
			usage()
		}
		raw, err := edid.Build(edid.Spec{Width: w, Height: h, FPS: fps, HDR: os.Args[5] == "true"})
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
		if _, err := os.Stdout.Write(raw); err != nil {
			fmt.Fprintln(os.Stderr, "steam-display:", err)
			os.Exit(1)
		}
	default:
		usage()
	}
}
