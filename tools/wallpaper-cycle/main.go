package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
)

const (
	modeSameTheme = "same-theme"
	modeNextTheme = "next-theme"
)

type themeGroup struct {
	name  string
	files []string
}

func isImageFile(name string) bool {
	if strings.HasPrefix(name, ".") {
		return false
	}
	switch strings.ToLower(filepath.Ext(name)) {
	case ".webp", ".jpg", ".jpeg", ".png", ".avif", ".jxl", ".bmp", ".gif":
		return true
	default:
		return false
	}
}

func scanThemes(root string) ([]themeGroup, error) {
	entries, err := os.ReadDir(root)
	if err != nil {
		return nil, fmt.Errorf("read wallpaper root %q: %w", root, err)
	}

	var groups []themeGroup
	for _, entry := range entries {
		if strings.HasPrefix(entry.Name(), ".") {
			continue
		}
		themeDir := filepath.Join(root, entry.Name())
		info, err := os.Stat(themeDir)
		if err != nil {
			return nil, fmt.Errorf("stat %q: %w", themeDir, err)
		}
		if !info.IsDir() {
			continue
		}
		items, err := os.ReadDir(themeDir)
		if err != nil {
			return nil, fmt.Errorf("read theme dir %q: %w", themeDir, err)
		}
		var files []string
		for _, item := range items {
			if !isImageFile(item.Name()) {
				continue
			}
			full := filepath.Join(themeDir, item.Name())
			fi, err := os.Stat(full)
			if err != nil {
				return nil, fmt.Errorf("stat %q: %w", full, err)
			}
			if !fi.Mode().IsRegular() {
				continue
			}
			files = append(files, full)
		}
		slices.Sort(files)
		if len(files) > 0 {
			groups = append(groups, themeGroup{name: entry.Name(), files: files})
		}
	}
	slices.SortFunc(groups, func(a, b themeGroup) int {
		return strings.Compare(a.name, b.name)
	})
	return groups, nil
}

func findCurrent(groups []themeGroup, current string) (groupIdx, fileIdx int) {
	if current == "" {
		return -1, -1
	}
	cleanCurrent := filepath.Clean(current)
	resolvedCurrent, err := filepath.EvalSymlinks(cleanCurrent)
	if err != nil {
		resolvedCurrent = ""
	}

	for gi, g := range groups {
		for fi, f := range g.files {
			if filepath.Clean(f) == cleanCurrent {
				return gi, fi
			}
			if resolvedCurrent != "" {
				if rf, err := filepath.EvalSymlinks(f); err == nil && rf == resolvedCurrent {
					return gi, fi
				}
			}
		}
	}
	return -1, -1
}

func pickNext(root, current, mode string) (string, error) {
	if mode != modeSameTheme && mode != modeNextTheme {
		return "", fmt.Errorf("invalid mode %q: expected %q or %q", mode, modeSameTheme, modeNextTheme)
	}
	groups, err := scanThemes(root)
	if err != nil {
		return "", err
	}
	if len(groups) == 0 {
		return "", fmt.Errorf("no wallpaper theme folders found under %q", root)
	}

	gi, fi := findCurrent(groups, current)
	if gi < 0 {
		return groups[0].files[0], nil
	}

	switch mode {
	case modeSameTheme:
		files := groups[gi].files
		return files[(fi+1)%len(files)], nil
	case modeNextTheme:
		nextGroup := groups[(gi+1)%len(groups)]
		return nextGroup.files[0], nil
	default:
		return "", errors.New("unreachable mode")
	}
}

func defaultWallpaperRoot() (string, error) {
	if xdg := os.Getenv("XDG_DATA_HOME"); xdg != "" {
		return filepath.Join(xdg, "wallpapers"), nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return "", fmt.Errorf("resolve home directory: %w", err)
	}
	return filepath.Join(home, ".local", "share", "wallpapers"), nil
}

func main() {
	dirFlag := flag.String("dir", "", "wallpaper root directory (defaults to $XDG_DATA_HOME/wallpapers)")
	flag.Parse()

	if flag.NArg() != 1 {
		fmt.Fprintf(os.Stderr, "usage: %s [-dir path] <%s|%s>\n", os.Args[0], modeSameTheme, modeNextTheme)
		os.Exit(2)
	}
	mode := flag.Arg(0)

	root := *dirFlag
	if root == "" {
		var err error
		root, err = defaultWallpaperRoot()
		if err != nil {
			fmt.Fprintf(os.Stderr, "wallpaper-cycle: %v\n", err)
			os.Exit(1)
		}
	}

	out, err := exec.Command("noctalia", "msg", "wallpaper-get").Output()
	if err != nil {
		fmt.Fprintf(os.Stderr, "wallpaper-cycle: noctalia msg wallpaper-get: %v\n", err)
		os.Exit(1)
	}
	current := strings.TrimSpace(string(out))

	next, err := pickNext(root, current, mode)
	if err != nil {
		fmt.Fprintf(os.Stderr, "wallpaper-cycle: %v\n", err)
		os.Exit(1)
	}

	cmd := exec.Command("noctalia", "msg", "wallpaper-set", next)
	if combined, err := cmd.CombinedOutput(); err != nil {
		fmt.Fprintf(os.Stderr, "wallpaper-cycle: noctalia msg wallpaper-set %q: %v: %s\n", next, err, strings.TrimSpace(string(combined)))
		os.Exit(1)
	}
}
