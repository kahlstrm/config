package main

import (
	"os"
	"path/filepath"
	"testing"
)

func setupThemes(t *testing.T, themes map[string][]string) string {
	t.Helper()
	store := filepath.Join(t.TempDir(), "store")
	root := filepath.Join(t.TempDir(), "wallpapers")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	for theme, files := range themes {
		storeDir := filepath.Join(store, theme)
		themeDir := filepath.Join(root, theme)
		if err := os.MkdirAll(storeDir, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.MkdirAll(themeDir, 0o755); err != nil {
			t.Fatal(err)
		}
		for _, f := range files {
			target := filepath.Join(storeDir, f)
			if err := os.WriteFile(target, []byte("img"), 0o644); err != nil {
				t.Fatal(err)
			}
			// Mirror Nix store symlinks inside the wallpaper root.
			if err := os.Symlink(target, filepath.Join(themeDir, f)); err != nil {
				t.Fatal(err)
			}
		}
	}
	return root
}

func TestPickNextSameTheme(t *testing.T) {
	root := setupThemes(t, map[string][]string{
		"catppuccin":  {"1-a.webp", "2-b.webp"},
		"tokyo-night": {"0-first.webp", "1-second.jpg", "README.md", ".hidden.webp"},
	})

	got, err := pickNext(root, filepath.Join(root, "tokyo-night", "0-first.webp"), modeSameTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := filepath.Join(root, "tokyo-night", "1-second.jpg")
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}

	// Wraps within tokyo-night without jumping to catppuccin.
	got, err = pickNext(root, want, modeSameTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	wantWrap := filepath.Join(root, "tokyo-night", "0-first.webp")
	if got != wantWrap {
		t.Fatalf("wrap got %q, want %q", got, wantWrap)
	}
}

func TestPickNextTheme(t *testing.T) {
	root := setupThemes(t, map[string][]string{
		"catppuccin":  {"1-a.webp", "2-b.webp"},
		"nord":        {"0-nord.webp"},
		"tokyo-night": {"0-first.webp", "1-second.webp"},
	})

	// Jumps from any wallpaper in catppuccin to first wallpaper of nord.
	got, err := pickNext(root, filepath.Join(root, "catppuccin", "2-b.webp"), modeNextTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := filepath.Join(root, "nord", "0-nord.webp")
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}

	// Wraps from last theme (tokyo-night) back to first (catppuccin).
	got, err = pickNext(root, filepath.Join(root, "tokyo-night", "1-second.webp"), modeNextTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	wantWrap := filepath.Join(root, "catppuccin", "1-a.webp")
	if got != wantWrap {
		t.Fatalf("wrap got %q, want %q", got, wantWrap)
	}
}

func TestPickNextResolvesSymlinkedCurrentAndFallback(t *testing.T) {
	root := setupThemes(t, map[string][]string{
		"catppuccin":  {"1-a.webp"},
		"tokyo-night": {"0-first.webp", "1-second.webp"},
	})

	// When Noctalia reports the resolved symlink target, still stay in tokyo-night
	// and return the stable logical path under root.
	resolved, err := filepath.EvalSymlinks(filepath.Join(root, "tokyo-night", "0-first.webp"))
	if err != nil {
		t.Fatal(err)
	}
	got, err := pickNext(root, resolved, modeSameTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := filepath.Join(root, "tokyo-night", "1-second.webp")
	if got != want {
		t.Fatalf("resolved symlink got %q, want %q", got, want)
	}

	// Unknown/bundled wallpaper outside root falls back to first theme's first image.
	got, err = pickNext(root, "/nix/store/other/noctalia-wallpaper.png", modeSameTheme)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	wantFallback := filepath.Join(root, "catppuccin", "1-a.webp")
	if got != wantFallback {
		t.Fatalf("fallback got %q, want %q", got, wantFallback)
	}
}

func TestPickNextErrors(t *testing.T) {
	empty := t.TempDir()
	if _, err := pickNext(empty, "", modeSameTheme); err == nil {
		t.Fatal("expected error for empty wallpaper root, got nil")
	}

	root := setupThemes(t, map[string][]string{"nord": {"0-nord.webp"}})
	if _, err := pickNext(root, "", "bogus"); err == nil {
		t.Fatal("expected error for invalid mode, got nil")
	}

	broken := filepath.Join(root, "nord", "1-broken.webp")
	if err := os.Symlink(filepath.Join(root, "does-not-exist.webp"), broken); err != nil {
		t.Fatal(err)
	}
	if _, err := pickNext(root, filepath.Join(root, "nord", "0-nord.webp"), modeSameTheme); err == nil {
		t.Fatalf("expected error for broken symlink %q, got nil", broken)
	}
}
