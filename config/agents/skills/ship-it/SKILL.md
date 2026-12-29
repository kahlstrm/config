---
name: ship-it
description: Verify with prove-it, ship via PR (watch until green and approved, merge) or direct default-branch push when the repo ships without PRs, and watch post-merge/branch CI/deploy workflows until they finish. Use when the user says "ship it", "ship it with confidence", "full send", "watch and merge", or "merge and watch CI".
---

# Ship it

Take the current work or PR end to end: finish, verify with `prove-it`, ship (watch and merge the PR, or push directly to the default branch when the repo ships without PRs), and watch post-merge/branch CI/deploy runs until they finish.

## Grant & repo precedence

- Follow [full-stop](../full-stop/SKILL.md) (its grant, verification, review, ready, and asking rules), except its no-merge/no-default-branch-push rule does not apply where `ship-it` applies: invoking `ship-it` authorizes merging once the gate passes — or pushing directly to the default branch when the repository's documented ship procedure or the user ships without PRs — and watching post-merge/branch CI without asking again.
- If the repository defines its own ship procedure (for example `.agents/ship.md`), finish and verify the change with `prove-it` (stop on `Not yet`), then follow the repository's ship procedure to ship (marking any open draft PR ready before merging if the procedure does not), and continue here at **3. Watch post-merge CI**.
- If the repository ships by pushing directly to the default branch without a PR (per repo docs or explicit user instruction), finish, verify with `prove-it` (stop on `Not yet`), commit and push to the default branch, skip PR steps **1–2**, and continue directly at **3. Watch post-merge CI**.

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

- **PR vs. non-PR split:** `watch_pull_request` is for open PRs only (where `gh --watch` / `gh pr checks --watch` is forbidden in T3). For non-PR post-merge or direct-to-default-branch CI runs, `watch_pull_request` does not apply — use **one** event-driven background shell command (`gh run watch <id> --exit-status`) instead.
- **No timer/scheduler polling:** Never use `schedule`, `schedule_task`, `ScheduleWakeup`, or `sleep`-based CI status polling loops — not for recurring checks, not for one-shot timers, and not for a final check. Follow the repository's post-merge monitoring procedure when it has one while keeping this no-polling rule. Keep pre-merge PR watches unchanged.
- **Check applicability first:** Identify the pushed or merged `<sha>` and check workflow triggers and path filters. If no workflows apply, finish immediately.
- **One background wait:** Start **one** background shell command that:
  1. Handles brief run-startup delay (up to ~2 minutes for expected runs on `<sha>` to appear via `gh run list --commit <sha>`, proceeding as soon as expected runs are listed).
  2. Watches all active workflows for `<sha>` in parallel with `gh run watch <id> --exit-status`, checks already-completed runs for failures too, and exits non-zero if any run fails.
  3. Follows downstream workflows (by trigger and target branch when their SHA differs) in the same wait, and if a newer run supersedes one, verifies it covers the shipped change.
- **In T3 Code:** Immediately call `t3_background_wait({ taskIds: ["<task-id>"] })` (discover it via `tool_search` if deferred) to keep the thread `Working`, then end the turn so the harness wakes you once on completion with zero periodic status updates.
- **On completion:** Investigate missing expected runs and report any unresolved gaps. If any post-merge or deploy workflow fails, inspect its failed logs (`gh run view <id> --log-failed`), report the failure and likely cause, and **stop and ask before reverting**.

## 4. Report

Run the `confidence` skill on the final shipped state (re-read `confidence/SKILL.md` if many turns have passed, and render its `html_render` visual when available instead of falling back to a markdown table alone). Include `full-stop`'s report (PR URL or target branch, counter-review status, routine decisions), plus the merge/pushed commit SHA and the result (with links) of every post-merge workflow run.

---

Adapted from Theo Browne's skills and Mikael Siidorow's `systems` under the [MIT license](LICENSE).
