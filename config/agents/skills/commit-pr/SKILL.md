---
name: commit-pr
description: Review, commit, and open a pull request, then stop without watching CI. Use whenever committing and opening a PR, or when the user says "commit-pr", "commit and PR", "open a PR", or "submit a PR".
---

# Commit and PR

Create a commit and pull request for the current changes: $ARGUMENTS

- **Pre-submit verification:** Run `prove-it` locally against the actual PR target branch (unless it already covers the current diff in this thread; any refresh still counts against `prove-it`'s 2-pass lifetime counter-review cap). If the verdict is `Not yet`, stop and report the blockers instead of opening a PR (open a draft only if explicitly asked). On `Ship` or `Ship with caveats`, proceed.
- **Commit & open:** Branch off the default branch if needed, stage and commit the verified changes, and push (`git push -u origin <branch>`) when the PR tool does not push for you. Fill `.github/PULL_REQUEST_TEMPLATE.md` (or `.github/pull_request_template.md`) at the repo root if present, explicitly call out non-obvious test assertions or subtle behavioral shifts, and include the 1–2 line confidence summary (verdict, key caveats, counter-review status). Open with `pull_request_create` (or `gh pr create`), without calling `watch_pull_request` (watching belongs to `babysit-pr`, `full-stop`, and `ship-it`). When invoked directly, return the PR URL and stop; when invoked by another skill, return the PR URL so the caller can continue.
