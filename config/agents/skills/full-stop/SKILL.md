---
name: full-stop
description: Take the work end to end to a green PR ready for review, without merging. Use when the user says "full stop", even as a closing "Full stop."
---

# Full stop

The user is not watching; they read your final message later. Own the work from its current state to a ready, green PR, and make routine calls yourself.

## Grant & boundaries

Invoking `full-stop` grants, for this task only:

- pushing (`--force-with-lease` on the task's branch), marking the PR ready, and requesting the reviewers documented by the repo;
- running the verification methods `confidence-loop` needs (tests, running the app, browser, simulators, screenshots). Repository testing rules and harness approval prompts still apply.

**Never merge, enable auto-merge, enter a merge queue, or push to the default branch.** If auto-merge is already enabled on the PR, turn it off (`gh pr merge --disable-auto`) and note that in the report.

## Steps

1. **Finish the change** with the smallest change that works. If on the default branch, branch first.
2. **Verify & review:** run `confidence-loop` against the PR target branch. If the verdict is `Not yet`, stop and ask instead of opening or readying a PR.
3. **Open or update the PR:** run `commit-pr` if none exists (reusing the `confidence-loop` run when it already covers the current diff, and respecting any repo or global PR-text approval rule). If a PR already exists, handle existing comments via `babysit-pr` step **3. Address CI & review feedback**, refresh affected `confidence-loop` claims and verdict if the diff changed (re-running counter-review only for high-risk fixes), commit and push, and confirm the remote PR `HEAD` matches local `HEAD`.
4. **Ready:** rebase onto the base branch if behind or conflicting (refreshing affected `confidence-loop` claims and verdict if conflict resolution changed code, before pushing with `git push --force-with-lease`), mark ready (`pull_request_update` with `ready: true`, or `gh pr ready`) if draft, and request the reviewers the repo's docs name.
5. **Bots & CI:** run `babysit-pr` until green on the latest `HEAD`. If CI fixes, review fixes, or conflict resolution change the diff after `confidence-loop` ran, refresh affected claims and verdict locally before pushing (and re-run counter-review only if a fix touches high-risk code).
6. **Gate & report:** verify the Gate on the latest `HEAD` (reporting `confidence-loop` results only when they cover the final diff), then hand off (see Gate and Report).

Stay active through steps 1–6: ending a turn while work is still pending stops progress. In T3, `babysit-pr`'s watch wakes you.

## Gate

On the latest `HEAD`: `confidence-loop` verdict is `Ship` or `Ship with caveats` covering the final diff, required checks are green, automated review bots have finished with each finding fixed or dismissed with a reason, no human review requests changes, and the branch is up to date and mergeable.

## Asking

Ask only when you cannot continue alone: `confidence-loop` ends `Not yet`, the gate cannot pass and you cannot fix it, the next step is outside the grant (production, deleting data, anything outside the repo, closing or force-pushing another PR), or the goal is ambiguous in a way that materially changes the result. Decide routine calls yourself and list them in the report.

Use the harness's question tool (`ask_question`, `AskUserQuestion`, `request_user_input`) with the PR link, the blocker, and options (recommended first). If no question tool is available or no answer arrives, take the safe path and lead your final message with the question.

## Report

Call `unwatch_pull_request` first (unless a caller such as `ship-it` is continuing to merge). Run the `confidence` skill on the final `HEAD` (re-reading `confidence/SKILL.md` if many turns have passed, including its `html_render` visual when available). Then report: PR URL, final `HEAD` SHA, verdict (**ready**, **waiting on approval**, or **blocked** and why), counter-review status, and routine decisions made.

---

Adapted from Theo Browne's skills and Mikael Siidorow's `systems` under the [MIT license](LICENSE).
