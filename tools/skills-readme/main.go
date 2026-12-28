package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type skill struct {
	Name        string
	Description string
	HasLicense  bool
	TheoAdapted bool
}

var prCompositionSkills = []string{
	"prove-it",
	"commit-pr",
	"babysit-pr",
	"full-stop",
	"ship-it",
	"confidence",
}

func main() {
	skillsDir := flag.String("skills", "", "path to directory containing skill subdirectories")
	outPath := flag.String("out", "", "path to write generated README.md (defaults to stdout)")
	flag.Parse()

	if *skillsDir == "" {
		fmt.Fprintln(os.Stderr, "skills-readme: -skills flag is required")
		os.Exit(1)
	}

	readme, err := generateReadme(*skillsDir)
	if err != nil {
		fmt.Fprintf(os.Stderr, "skills-readme: %v\n", err)
		os.Exit(1)
	}

	if *outPath == "" {
		if _, err := fmt.Fprint(os.Stdout, readme); err != nil {
			fmt.Fprintf(os.Stderr, "skills-readme: write stdout: %v\n", err)
			os.Exit(1)
		}
		return
	}

	if err := os.WriteFile(*outPath, []byte(readme), 0o644); err != nil {
		fmt.Fprintf(os.Stderr, "skills-readme: write %s: %v\n", *outPath, err)
		os.Exit(1)
	}
}

func generateReadme(skillsDir string) (string, error) {
	skills, err := loadSkills(skillsDir)
	if err != nil {
		return "", err
	}
	return renderReadme(skills), nil
}

func loadSkills(skillsDir string) ([]skill, error) {
	entries, err := os.ReadDir(skillsDir)
	if err != nil {
		return nil, fmt.Errorf("read skills directory %s: %w", skillsDir, err)
	}

	var skills []skill
	for _, entry := range entries {
		name := entry.Name()
		fullPath := filepath.Join(skillsDir, name)
		info, err := os.Stat(fullPath)
		if err != nil {
			return nil, fmt.Errorf("stat %s: %w", fullPath, err)
		}
		if !info.IsDir() {
			return nil, fmt.Errorf("%s: expected skill directory, got non-directory", name)
		}

		skillFile := filepath.Join(fullPath, "SKILL.md")
		data, err := os.ReadFile(skillFile)
		if err != nil {
			return nil, fmt.Errorf("read %s: %w", skillFile, err)
		}

		fm, err := parseFrontmatter(string(data))
		if err != nil {
			return nil, fmt.Errorf("%s: %w", skillFile, err)
		}

		fmName := strings.TrimSpace(fm["name"])
		if fmName == "" {
			return nil, fmt.Errorf("%s: missing required frontmatter field \"name\"", skillFile)
		}
		if fmName != name {
			return nil, fmt.Errorf("%s: frontmatter name %q does not match directory %q", skillFile, fmName, name)
		}

		desc := normalizeDescription(fm["description"])
		if desc == "" {
			return nil, fmt.Errorf("%s: missing required frontmatter field \"description\"", skillFile)
		}

		s := skill{
			Name:        fmName,
			Description: desc,
		}

		licensePath := filepath.Join(fullPath, "LICENSE")
		licenseData, err := os.ReadFile(licensePath)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				return nil, fmt.Errorf("read %s: %w", licensePath, err)
			}
		} else {
			s.HasLicense = true
			if strings.Contains(string(licenseData), "Theo Browne") {
				s.TheoAdapted = true
			}
		}

		skills = append(skills, s)
	}

	if len(skills) == 0 {
		return nil, fmt.Errorf("%s: no skills found", skillsDir)
	}

	sort.Slice(skills, func(i, j int) bool {
		return skills[i].Name < skills[j].Name
	})

	return skills, nil
}

func parseFrontmatter(content string) (map[string]string, error) {
	content = strings.TrimPrefix(content, "\uFEFF")
	content = strings.ReplaceAll(content, "\r\n", "\n")
	lines := strings.Split(content, "\n")

	if len(lines) == 0 || strings.TrimRight(lines[0], " \t") != "---" {
		return nil, errors.New("missing YAML frontmatter opening delimiter")
	}

	end := -1
	for i := 1; i < len(lines); i++ {
		trimmed := strings.TrimRight(lines[i], " \t")
		if trimmed == "---" || trimmed == "..." {
			end = i
			break
		}
	}
	if end == -1 {
		return nil, errors.New("unclosed YAML frontmatter")
	}

	fmLines := lines[1:end]
	fields := make(map[string]string)

	for i := 0; i < len(fmLines); {
		line := fmLines[i]
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			i++
			continue
		}
		if line[0] == ' ' || line[0] == '\t' {
			// Indented line belonging to an ignored nested structure.
			i++
			continue
		}

		colon := strings.IndexByte(line, ':')
		if colon == -1 {
			return nil, fmt.Errorf("invalid frontmatter line: %q", line)
		}

		key := strings.TrimSpace(line[:colon])
		rest := strings.TrimSpace(line[colon+1:])
		i++

		if isBlockScalarHeader(rest) {
			var parts []string
			for i < len(fmLines) {
				next := fmLines[i]
				if strings.TrimSpace(next) == "" {
					i++
					continue
				}
				if next[0] != ' ' && next[0] != '\t' {
					break
				}
				parts = append(parts, strings.TrimSpace(next))
				i++
			}
			fields[key] = strings.Join(parts, " ")
			continue
		}

		if rest == "" {
			// Skip nested mapping/sequence blocks unless needed.
			for i < len(fmLines) {
				next := fmLines[i]
				if strings.TrimSpace(next) == "" {
					i++
					continue
				}
				if next[0] != ' ' && next[0] != '\t' {
					break
				}
				i++
			}
			fields[key] = ""
			continue
		}

		val, err := parseInlineScalar(rest)
		if err != nil {
			return nil, fmt.Errorf("frontmatter key %q: %w", key, err)
		}

		// Plain (unquoted) scalars may continue on indented subsequent lines.
		if !isQuoted(rest) {
			parts := []string{val}
			for i < len(fmLines) {
				next := fmLines[i]
				if strings.TrimSpace(next) == "" {
					break
				}
				if next[0] != ' ' && next[0] != '\t' {
					break
				}
				cont := strings.TrimSpace(stripInlineComment(strings.TrimSpace(next)))
				if cont != "" {
					parts = append(parts, cont)
				}
				i++
			}
			val = strings.Join(parts, " ")
		}

		fields[key] = val
	}

	return fields, nil
}

func isBlockScalarHeader(s string) bool {
	if s == "" {
		return false
	}
	if s[0] != '>' && s[0] != '|' {
		return false
	}
	rest := s[1:]
	// Optional chomping indicator (-/+) and/or indentation digit (1-9), optionally followed by a comment.
	if idx := strings.IndexByte(rest, '#'); idx != -1 {
		rest = strings.TrimSpace(rest[:idx])
	}
	for _, r := range rest {
		if r != '-' && r != '+' && (r < '1' || r > '9') {
			return false
		}
	}
	return len(rest) <= 2
}

func isQuoted(s string) bool {
	return len(s) > 0 && (s[0] == '"' || s[0] == '\'')
}

func stripInlineComment(s string) string {
	for i := 0; i < len(s); i++ {
		if s[i] == '#' && (i == 0 || s[i-1] == ' ' || s[i-1] == '\t') {
			return strings.TrimRight(s[:i], " \t")
		}
	}
	return s
}

func validateTrailingAfterQuote(trailing string) error {
	if trailing == "" {
		return nil
	}
	trimmed := strings.TrimSpace(trailing)
	if trimmed == "" {
		return nil
	}
	if (trailing[0] == ' ' || trailing[0] == '\t') && strings.HasPrefix(trimmed, "#") {
		return nil
	}
	return fmt.Errorf("unexpected trailing content after quoted string: %q", trimmed)
}

func parseInlineScalar(s string) (string, error) {
	if len(s) > 0 && s[0] == '\'' {
		var b strings.Builder
		for i := 1; i < len(s); i++ {
			if s[i] == '\'' {
				if i+1 < len(s) && s[i+1] == '\'' {
					b.WriteByte('\'')
					i++
					continue
				}
				if err := validateTrailingAfterQuote(s[i+1:]); err != nil {
					return "", err
				}
				return b.String(), nil
			}
			b.WriteByte(s[i])
		}
		return "", errors.New("unterminated single-quoted string")
	}
	if len(s) > 0 && s[0] == '"' {
		var b strings.Builder
		for i := 1; i < len(s); i++ {
			if s[i] == '\\' {
				if i+1 >= len(s) {
					return "", errors.New("unterminated escape sequence in double-quoted string")
				}
				i++
				switch s[i] {
				case '"', '\\', '/':
					b.WriteByte(s[i])
				case 'n':
					b.WriteByte('\n')
				case 'r':
					b.WriteByte('\r')
				case 't':
					b.WriteByte('\t')
				default:
					b.WriteByte('\\')
					b.WriteByte(s[i])
				}
				continue
			}
			if s[i] == '"' {
				if err := validateTrailingAfterQuote(s[i+1:]); err != nil {
					return "", err
				}
				return b.String(), nil
			}
			b.WriteByte(s[i])
		}
		return "", errors.New("unterminated double-quoted string")
	}
	return stripInlineComment(s), nil
}

func normalizeDescription(s string) string {
	return strings.Join(strings.Fields(s), " ")
}

func escapeTableCell(s string) string {
	return strings.ReplaceAll(s, "|", `\|`)
}

func hasAllSkills(skills []skill, required []string) bool {
	present := make(map[string]bool, len(skills))
	for _, s := range skills {
		present[s.Name] = true
	}
	for _, name := range required {
		if !present[name] {
			return false
		}
	}
	return true
}

func renderReadme(skills []skill) string {
	var b strings.Builder

	b.WriteString("<!-- Generated automatically from kahlstrm/config. Do not edit manually. -->\n\n")
	b.WriteString("# skills\n\n")
	b.WriteString("Personal coding-agent skills, automatically mirrored from [`kahlstrm/config`](https://github.com/kahlstrm/config) (`config/agents/skills/`).\n\n")
	b.WriteString("> **Note:** Built and tested for [T3 Code](https://github.com/pingdotgg/t3code). Each skill includes fallbacks (`gh`, Markdown, local `codex`) for other harnesses, though your mileage may vary outside T3 Code.\n\n")
	b.WriteString("## Install\n\n")
	b.WriteString("```sh\n")
	b.WriteString("npx skills add kahlstrm/skills\n")
	b.WriteString("```\n\n")
	b.WriteString("Or copy/symlink `skills/` into `~/.agents/skills`, `~/.claude/skills`, or `~/.gemini/config/skills`.\n\n")
	b.WriteString("## Skills\n\n")
	b.WriteString("| Skill | Description |\n")
	b.WriteString("| --- | --- |\n")
	for _, s := range skills {
		fmt.Fprintf(&b, "| [`%s`](skills/%s/SKILL.md) | %s |\n", s.Name, s.Name, escapeTableCell(s.Description))
	}

	if hasAllSkills(skills, prCompositionSkills) {
		b.WriteString("\nThe PR skills compose cleanly: `prove-it` → `commit-pr` → `babysit-pr` → `full-stop` / `ship-it`, each ending with a `confidence` report.\n")
	}

	b.WriteString("\n## Mirror & License\n\n")
	b.WriteString("This repository is a read-only mirror of `config/agents/skills/` in [`kahlstrm/config`](https://github.com/kahlstrm/config). Changes happen there and sync here automatically on merge to `main`.\n\n")

	var licensed []string
	theoAdapted := false
	for _, s := range skills {
		if s.HasLicense {
			licensed = append(licensed, fmt.Sprintf("[`%s`](skills/%s/LICENSE)", s.Name, s.Name))
			if s.TheoAdapted {
				theoAdapted = true
			}
		}
	}

	b.WriteString("Licensed under the [MIT License](LICENSE).")
	if len(licensed) > 0 {
		fmt.Fprintf(&b, " Adapted skills preserve their own license files (%s)", strings.Join(licensed, ", "))
		if theoAdapted {
			b.WriteString(", including work adapted from Theo Browne's skills and Mikael Siidorow's `systems`")
		}
		b.WriteString(".")
	}
	b.WriteString("\n")

	return b.String()
}
