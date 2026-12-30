---
name: ship-it
description: Verify with prove-it, ship (merge PR once green and approved, or push directly when the repo ships without PRs), and watch post-merge CI/deploy workflows until they finish. Use when the user says "ship it", "ship it with confidence", "full send", "watch and merge", or "merge and watch CI".
---

# Ship it

Take the current work end to end: finish, verify with `prove-it`, ship, and watch post-merge CI/deploy runs.

## Grant & repo precedence

- Follow [full-stop](../full-stop/SKILL.md) (its grant, verification, review, ready, and asking rules), except invoking `ship-it` authorizes merging once the gate passes — or pushing directly to the default branch when repo docs or the user ship without PRs — and watching post-merge CI without asking again.
- If the repo defines its own ship procedure (for example `.agents/ship.md`) or ships by pushing directly to the default branch without a PR, finish and verify with `prove-it` (stop on `Not yet`), follow that procedure (marking any open draft PR ready before merging), skip inapplicable PR steps, and continue at **3. Watch post-merge CI**.

## 1. PR, readiness check & watch

- Complete `full-stop` steps 1–4 (finish, `prove-it`, open/update PR via `commit-pr`, rebase and mark ready if draft). Stop without merging if `prove-it` ends `Not yet`.
- Evaluate the **2. Merge gate** immediately before starting a watch. If the PR is already ready to merge, go straight to merging (do not call `watch_pull_request` on an already-ready PR, because existing green checks and approvals are treated as baseline and will not wake).
- Otherwise, run `babysit-pr` with `watch_pull_request(until: "merged")` so T3 wakes the thread on checks, reviews, approvals, and conflicts until the gate passes. Apply `full-stop`'s re-verification rules (including `prove-it`'s hard 2-pass lifetime counter-review cap — never run a 3rd counter-review) to any CI fixes, review fixes, or conflict resolutions pushed during babysitting, then re-verify **2. Merge gate** on the resulting `HEAD` before merging.

## 2. Merge gate

Before watching and on each wake, check the latest `HEAD` (`pull_request_read` with `include: ["checks", "threads", "comments"]`):

- `prove-it` verdict on the current `HEAD` is `Ship` or `Ship with caveats` (refreshed locally after late fixes without exceeding `prove-it`'s 2-pass lifetime counter-review cap; never merge on `Not yet`).
- All required checks have passed on the current `HEAD` (none pending or failing).
- Automated review bots expected by the repository have finished on the current `HEAD` with each finding fixed or dismissed with a reason.
- The host's current review decision satisfies required approvals, no reviewer is requesting changes, and no review threads remain unresolved. If the repo requires approval on the exact current `HEAD`, verify review `commit_id` via `gh api`.
- The PR is mergeable (`git fetch`; if new base commits conflict with or touch the PR's files, rebase, push with `--force-with-lease`, and keep watching).

When the gate passes:

- Choose the merge method documented by the repo, else the only method allowed by the repo (`gh api repos/{owner}/{repo}` → `allow_*_merge`), else `squash`. Do not use admin bypass unless repo docs explicitly allow it.
- Merge with `pull_request_merge` passing both `expectedHeadSha` (`headSha`) and `method` (the selected method). Outside T3, pass the selected method (`--squash`, `--merge`, or `--rebase`) to `gh pr merge <number> --<method> --match-head-commit <sha>`.
- If the repo uses a merge queue or auto-merge, wait until GitHub reports the PR merged and capture the merge commit SHA.

## 3. Watch post-merge CI

- Follow the repository's post-merge monitoring procedure when it has one. Never poll CI with timers or scheduled follow-up turns (`schedule`, `schedule_task`, `ScheduleWakeup`, or `sleep` loops on `gh run view`), including one-shot timers and final checks.
- Identify the pushed or merged `<sha>` and check workflow triggers and path filters. If no workflows apply, finish immediately.
- `watch_pull_request` is for open PRs only. For non-PR post-merge or default-branch runs, start **one** background shell command that waits briefly (up to ~2 minutes) for expected runs on `<sha>` to register (`gh run list --commit <sha>`), watches all active runs in parallel with `gh run watch <id> --exit-status` (checking completed runs and downstream workflows too), and exits non-zero if any fails. If a newer run supersedes one, verify it covers the shipped change.
- In T3 Code, pair that background shell with `t3_background_wait({ taskIds: [...] })` (keeping the thread `Working`) and end the turn so the harness wakes you once on completion without periodic updates.
- On completion, investigate missing runs and report any unresolved gaps. If any workflow fails, inspect its failed logs (`gh run view <id> --log-failed`), report the failure and likely cause, and **stop and ask before reverting**.

## 4. Report

Run the `confidence` skill on the final shipped state (re-read `confidence/SKILL.md` if many turns have passed, and render its `html_render` visual when available instead of falling back to a markdown table alone). Include `full-stop`'s report (PR URL or target branch, counter-review status, routine decisions), plus the merge/pushed commit SHA and the result (with links) of every post-merge workflow run.

---

Adapted from Theo Browne's skills and Mikael Siidorow's `systems` under the [MIT license](LICENSE).
