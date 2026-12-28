package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeSkillFile(t *testing.T, root, rel, content string) {
	t.Helper()
	path := filepath.Join(root, rel)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", path, err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatalf("write %s: %v", path, err)
	}
}

func TestGenerateAllFrontmatterFormatsAndSorting(t *testing.T) {
	dir := t.TempDir()

	writeSkillFile(t, dir, "zeta/SKILL.md", strings.Join([]string{
		"---",
		"name: zeta",
		"description: \"Handle A | B with \\\"quotes\\\" and\\\\slash.\"",
		"metadata:",
		"  owner: test",
		"---",
		"",
		"# Zeta",
	}, "\n"))

	writeSkillFile(t, dir, "alpha/SKILL.md", strings.Join([]string{
		"---",
		"name: alpha",
		"description: >-",
		"  Render a dense summary",
		"  across multiple lines.",
		"---",
		"",
		"# Alpha",
	}, "\n"))

	writeSkillFile(t, dir, "beta/SKILL.md", strings.Join([]string{
		"---",
		"name: 'beta'",
		"description: |",
		"  First line.",
		"  Second line.",
		"---",
		"",
		"# Beta",
	}, "\n"))

	writeSkillFile(t, dir, "gamma/SKILL.md", strings.Join([]string{
		"---",
		"name: gamma",
		"description: 'It''s a single-quoted value.'",
		"---",
	}, "\n"))

	writeSkillFile(t, dir, "delta/SKILL.md", strings.Join([]string{
		"---",
		"name: delta # skill identifier",
		"description: Plain continuation # trailing comment",
		"  on a second line with C# preserved.",
		"---",
	}, "\n"))

	writeSkillFile(t, dir, "epsilon/SKILL.md", strings.Join([]string{
		"---",
		"name: \"epsilon\" # quoted comment",
		"description: 'Quoted value # keeps hash' # trailing comment",
		"---",
	}, "\n"))

	out, err := generateReadme(dir)
	if err != nil {
		t.Fatalf("generateReadme returned error: %v", err)
	}

	wantRows := []string{
		`| [` + "`alpha`" + `](skills/alpha/SKILL.md) | Render a dense summary across multiple lines. |`,
		`| [` + "`beta`" + `](skills/beta/SKILL.md) | First line. Second line. |`,
		`| [` + "`delta`" + `](skills/delta/SKILL.md) | Plain continuation on a second line with C# preserved. |`,
		`| [` + "`epsilon`" + `](skills/epsilon/SKILL.md) | Quoted value # keeps hash |`,
		`| [` + "`gamma`" + `](skills/gamma/SKILL.md) | It's a single-quoted value. |`,
		`| [` + "`zeta`" + `](skills/zeta/SKILL.md) | Handle A \| B with "quotes" and\slash. |`,
	}

	lastIdx := -1
	for _, row := range wantRows {
		idx := strings.Index(out, row)
		if idx == -1 {
			t.Fatalf("expected row not found:\n%s\n\ngot:\n%s", row, out)
		}
		if idx <= lastIdx {
			t.Fatalf("row out of alphabetical order: %s", row)
		}
		lastIdx = idx
	}

	if strings.Contains(out, "The PR skills compose cleanly:") {
		t.Fatalf("PR composition note should be omitted when PR skills are not all present:\n%s", out)
	}
	if !strings.Contains(out, "Licensed under the [MIT License](LICENSE).\n") {
		t.Fatalf("expected plain MIT License line when no per-skill licenses exist:\n%s", out)
	}
}

func TestGeneratePRCompositionAndLicenses(t *testing.T) {
	dir := t.TempDir()

	skills := []string{
		"3-way",
		"babysit-pr",
		"commit-pr",
		"confidence",
		"full-stop",
		"prove-it",
		"ship-it",
	}
	for _, name := range skills {
		writeSkillFile(t, dir, name+"/SKILL.md", "---\nname: "+name+"\ndescription: Description for "+name+".\n---\n")
	}
	for _, name := range []string{"ship-it", "babysit-pr", "full-stop"} {
		writeSkillFile(t, dir, name+"/LICENSE", "MIT License\n\nCopyright (c) 2026 Theo Browne\n")
	}

	out, err := generateReadme(dir)
	if err != nil {
		t.Fatalf("generateReadme returned error: %v", err)
	}

	if !strings.Contains(out, "The PR skills compose cleanly:") {
		t.Fatalf("expected PR composition note when all PR skills exist:\n%s", out)
	}

	wantLicense := "Licensed under the [MIT License](LICENSE). Adapted skills preserve their own license files ([`babysit-pr`](skills/babysit-pr/LICENSE), [`full-stop`](skills/full-stop/LICENSE), [`ship-it`](skills/ship-it/LICENSE)), including work adapted from Theo Browne's skills and Mikael Siidorow's `systems`."
	if !strings.Contains(out, wantLicense) {
		t.Fatalf("expected license line:\n%s\n\ngot:\n%s", wantLicense, out)
	}
}

func TestGenerateCustomLicenseWithoutUpstreamAttribution(t *testing.T) {
	dir := t.TempDir()
	writeSkillFile(t, dir, "custom/SKILL.md", "---\nname: custom\ndescription: Custom skill.\n---\n")
	writeSkillFile(t, dir, "custom/LICENSE", "Apache License 2.0\n\nCopyright 2026 Example Corp\n")

	out, err := generateReadme(dir)
	if err != nil {
		t.Fatalf("generateReadme returned error: %v", err)
	}

	wantLicense := "Licensed under the [MIT License](LICENSE). Adapted skills preserve their own license files ([`custom`](skills/custom/LICENSE))."
	if !strings.Contains(out, wantLicense) {
		t.Fatalf("expected license line:\n%s\n\ngot:\n%s", wantLicense, out)
	}
}

func TestGenerateErrors(t *testing.T) {
	cases := []struct {
		name    string
		setup   func(t *testing.T, dir string)
		wantErr string
	}{
		{
			name:    "empty directory",
			setup:   func(t *testing.T, dir string) {},
			wantErr: "no skills found",
		},
		{
			name: "stray file in skills directory",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "README.md", "stray")
			},
			wantErr: "expected skill directory",
		},
		{
			name: "missing SKILL.md",
			setup: func(t *testing.T, dir string) {
				if err := os.MkdirAll(filepath.Join(dir, "broken"), 0o755); err != nil {
					t.Fatal(err)
				}
			},
			wantErr: "SKILL.md",
		},
		{
			name: "missing frontmatter",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "no-fm/SKILL.md", "# Just markdown\n")
			},
			wantErr: "frontmatter",
		},
		{
			name: "unclosed frontmatter",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "unclosed/SKILL.md", "---\nname: unclosed\ndescription: hi\n")
			},
			wantErr: "frontmatter",
		},
		{
			name: "missing description",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "nodesc/SKILL.md", "---\nname: nodesc\n---\n")
			},
			wantErr: "description",
		},
		{
			name: "name mismatch",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "dir-a/SKILL.md", "---\nname: dir-b\ndescription: hi\n---\n")
			},
			wantErr: "does not match directory",
		},
		{
			name: "unterminated double-quoted description",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "badquote/SKILL.md", "---\nname: badquote\ndescription: \"unterminated\n---\n")
			},
			wantErr: "unterminated double-quoted string",
		},
		{
			name: "unterminated single-quoted description",
			setup: func(t *testing.T, dir string) {
				writeSkillFile(t, dir, "badsingle/SKILL.md", "---\nname: badsingle\ndescription: 'unterminated\n---\n")
			},
			wantErr: "unterminated single-quoted string",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			tc.setup(t, dir)
			_, err := generateReadme(dir)
			if err == nil {
				t.Fatalf("expected error containing %q, got nil", tc.wantErr)
			}
			if !strings.Contains(err.Error(), tc.wantErr) {
				t.Fatalf("expected error containing %q, got %q", tc.wantErr, err.Error())
			}
		})
	}
}
