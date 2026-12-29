# Agentic Code Instructions

- With AWS CLI, list profiles via `aws configure list-profiles` and pass `--profile`.
- When IaC exists, use it for all infrastructure changes, including temporary ones and experiments.
- For behavior changes, write a failing test first; skip tests that only restate constants or code.
- Use the Conventional Commit specification for commit messages.
- Put new Linear/Jira issues in backlog instead of triage.
- Unless the repo overrides this, get explicit user approval on the exact text before publishing PR titles/descriptions or external messages (including PR comments and issue bodies).
- Write repo docs for the durable post-merge system; keep PR state, rollout steps, and one-time migration notes in the PR description.
- Put commands for the user in a single-line `sh` block joined with `&&`.
- End with a one-line TL;DR whenever the reply answers a question, reports a check, or explains something longer than a few lines: `**TL;DR:** <verdict or answer first>, <one caveat if any>.`
- Report or log I/O failures (database, network, file, subprocess) rather than letting them crash or vanish; don't wrap code that cannot fail.
- Extract repeated logic after 3+ uses (2+ for large identical blocks).
- Watch PR CI with `watch_pull_request`; watch non-PR branch/post-merge CI with one background `gh run watch` (paired with `t3_background_wait` in T3) — never poll CI with `schedule`, `schedule_task`, `ScheduleWakeup`, or `sleep` loops.
