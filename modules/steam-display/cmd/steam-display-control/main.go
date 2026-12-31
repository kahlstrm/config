package main

import (
	"fmt"
	"os"
	"strconv"

	"kahlstrm/config/steam-display/internal/drm"
	"kahlstrm/config/steam-display/internal/edid"
)

var (
	virtualConnector = "DP-2"
	tvConnector      = "HDMI-A-1"
	kvmConnector     = "DP-1"
)

func usage() {
	fmt.Fprintln(os.Stderr, "Usage: steam-display-control stream <width> <height> <fps> <true|false>")
	fmt.Fprintln(os.Stderr, "       steam-display-control {tv|status}")
	os.Exit(2)
}

func parseSpec(args []string) (edid.Spec, error) {
	if len(args) != 4 {
		return edid.Spec{}, fmt.Errorf("expected 4 mode arguments")
	}
	w, err := strconv.Atoi(args[0])
	if err != nil {
		return edid.Spec{}, fmt.Errorf("invalid width %q", args[0])
	}
	h, err := strconv.Atoi(args[1])
	if err != nil {
		return edid.Spec{}, fmt.Errorf("invalid height %q", args[1])
	}
	fps, err := strconv.Atoi(args[2])
	if err != nil {
		return edid.Spec{}, fmt.Errorf("invalid fps %q", args[2])
	}
	var hdr bool
	switch args[3] {
	case "true":
		hdr = true
	case "false":
		hdr = false
	default:
		return edid.Spec{}, fmt.Errorf("invalid hdr flag %q (must be true or false)", args[3])
	}
	spec := edid.Spec{Width: w, Height: h, FPS: fps, HDR: hdr}
	if err := spec.Validate(); err != nil {
		return edid.Spec{}, err
	}
	return spec, nil
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}

	ctrl := &drm.Controller{
		VirtualConnector: virtualConnector,
		TVConnector:      tvConnector,
		KVMConnector:     kvmConnector,
	}

	switch os.Args[1] {
	case "stream":
		if len(os.Args) != 6 {
			usage()
		}
		spec, err := parseSpec(os.Args[2:])
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display-control:", err)
			usage()
		}
		if err := ctrl.Stream(spec); err != nil {
			fmt.Fprintln(os.Stderr, "steam-display-control:", err)
			os.Exit(1)
		}
	case "tv":
		if len(os.Args) != 2 {
			usage()
		}
		if err := ctrl.TV(); err != nil {
			fmt.Fprintln(os.Stderr, "steam-display-control:", err)
			os.Exit(1)
		}
	case "status":
		if len(os.Args) != 2 {
			usage()
		}
		out, err := ctrl.Status()
		if err != nil {
			fmt.Fprintln(os.Stderr, "steam-display-control:", err)
			os.Exit(1)
		}
		fmt.Print(out)
	default:
		usage()
	}
}
