---
name: commit-pr
description: Review, commit, and open a pull request, then stop without watching CI. Use whenever committing and opening a PR, or when the user says "commit-pr", "commit and PR", "open a PR", or "submit a PR".
---

# Commit and PR

Create a commit and pull request for the current changes: $ARGUMENTS

- **Pre-submit review:** Run relevant repository checks, lint, and tests first, then run `sol-loop` locally against the actual PR target branch (unless it already cleared the current diff in this thread). If repo rules require `sol-loop` and its reviewer cannot run, follow the repo's unavailability rule; otherwise fall back to `codex review` → read-only reviewer subagent → self-review (stating why). Re-run affected checks after any review fixes.
- **Commit & open:** Branch off the default branch if needed, stage and commit the reviewed changes, and push (`git push -u origin <branch>`) when the PR tool does not push for you. Fill `.github/PULL_REQUEST_TEMPLATE.md` (or `.github/pull_request_template.md`) at the repo root if present, explicitly call out non-obvious test assertion or subtle behavioral shifts, and note which review ran. Open with `pull_request_create` (or `gh pr create`), without calling `watch_pull_request` (watching belongs to `babysit-pr`, `full-stop`, and `full-send`). When invoked directly, return the PR URL and stop; when invoked by another skill, return the PR URL so the caller can continue.
