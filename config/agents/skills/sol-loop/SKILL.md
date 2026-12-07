---
name: sol-loop
description: Use when the user says "sol loop", or when a rule requires a Sol review before a pull request.
---

# sol-loop

Review changes with an OpenAI Codex reviewer before (or after) opening a PR.
You own the change and diff size; the reviewer is an advisor, not an authority
to appease. Fix real bugs, defend repo conventions, and reject contrived edge
cases or scope creep.

## Model and budget

- **Model & effort** (implementor picks unless the user names one; never
  hardcode a version):
  - **Routine (default):** latest Sol (`gpt-*-sol`) at `medium`.
  - **High-risk/complex:** latest Astra (`gpt-*-astra`) at `medium` (`high`
    only if asked) — only for auth/access-control/firewall/sandbox enforcement
    (not config keys mentioning "permissions"), crypto/secrets, irreversible
    data mutation/deletion, concurrency/distributed state, or large multi-module
    refactors.
- **Rounds:** Up to 3 (extend to 5 only if asked, or on a high-risk change with
  an open genuine-bug dispute). Round 1 is a full pragmatic review. Round 2+
  verifies open/fixed findings and regressions from fixes only — **no new
  non-regression findings after Round 1**.
- Stop early once no genuine `blocker`/`should` remains open. One reviewer only;
  it must not spawn subagents, threads, or reviewers.
- Keep a ledger: id, severity, outcome (`fixed`/`dismissed`/`disputed`/`declined`),
  usage if exposed (never guess).

## 1. Scope

Run `git status --short`. Do not stash, discard, or include unrelated changes;
scope to change paths if separable, else stop and ask.

After `git fetch origin`, find base:
- PR: `gh pr view <n> --json baseRefName,headRefOid`; check out only if clean;
  base `git merge-base HEAD origin/<baseRefName>`.
- Local: `git merge-base HEAD origin/<default-branch>` (no remote: user base or
  `HEAD`).

Use one diff command (base to working tree + untracked) all rounds. State
intent, out-of-scope, and intentionally matched sibling conventions/tools (e.g.
`jq like lib/t3-settings.nix`) in 1-2 sentences. Run covering checks; note
missing or pre-failing checks.

## 2. Start reviewer

In T3, call `orchestrator_capabilities`, pick latest Sol or Astra, and run
`delegate_task` (`role: "review"`, `mode: "async"`, effort in
`target.options.reasoningEffort`). Save `taskId`, use a new `clientRequestId`
per round, and never use `t3_thread_send`/`create_threads`/`t3_thread_launch`.
Outside T3, use a native Sol/Astra subagent or read-only local `codex` (verify
model) and keep its ID; in Claude Code, only a custom Sol/Astra subagent. If
unavailable, report the blocker — never substitute an unrelated model.

Do not edit scoped files while review runs, poll, or start a second reviewer.
Timeout, error, or no reply is not clearance; cancel, verify stop, and restart
with the ledger.

Round 1 brief (T3 children get no history):

```
Review only. Do not edit, commit, push, comment on PRs, or start subagents or threads.
Repo: <abs path> Base: <sha> Intent: <intent> Out of scope: <scope> Checks: <results>
See: git diff <base> [-- <paths>]; git status --short (read untracked).
Read surrounding code and sibling code first. Find real bugs, broken callers, and
intent mismatches on realistic inputs.
Rules:
- Respect repo conventions and standard tool/library behavior (e.g. jq, encoding/json)
  matching sibling code unless intent tightens them or realistic callers break.
- No adversarial fuzzing or synthetic edge cases (e.g. NaN/01 JSON literals, duplicate
  JSON keys, malformed inputs real tools do not emit).
- No one-off guards, bespoke parsers, new dependencies, or shared-code special cases
  for hypothetical misuse. Hold to the smallest change; skip style unless it hides a bug.
Severity:
- blocker = intended realistic case broken, or real data loss / security breach.
- should = concrete bug realistic callers will hit within intent.
- nit = everything else (never inflate rare/synthetic cases).
Reply:
VERDICT: APPROVE or CHANGES
S1 [blocker|should|nit] <file>:<line> <claim>. Fix: <suggestion> (stable ids)
```

## 3. Answer findings

Judge every finding and severity yourself; never cave to chase `APPROVE`.

- **Fix (`fixed`):** genuine bugs on realistic inputs within intent — smallest
  fix (prefer delete/narrow over new helpers/guards/shared-code branches) plus
  one focused test if intent needs it.
- **Dismiss (`dismissed`):** any finding (whatever its label) that relies on
  synthetic/contrived inputs, breaks sibling conventions or standard tool
  semantics without realistic failure, demands disproportionate machinery or
  shared-code one-offs, or raises a new non-regression issue after Round 1. Log
  the concrete reason and evidence (`file:line` / convention).
- **Dispute (`disputed`):** plausible realistic-bug claim you think is wrong —
  answer with evidence (`file:line`, test, output).
- **Decline (`declined`):** out of scope or nit in one line (note follow-up).

Re-run checks and `git diff --shortstat <base>`. If review bloated the diff,
trim defensive bloat first.

## 4. Next round

Run another round only if budget remains AND either behavior code changed or a
genuine `disputed` bug remains open. Do NOT loop just to re-argue `dismissed`
findings or beg for `APPROVE`.

Use a fresh `delegate_task` in T3 (or resume native/codex ID). Include the
**full Round 1 brief + Rules + Severity** (T3 children have no history), the
ledger, the same base diff, and the delta since last round. Add:

```
Round <N> — verification only. Check ONLY the open/fixed ids and regressions
introduced by fixes. Do NOT raise new non-regression findings or fuzz existing
code. Mark each old id `resolved` or `still open: <reason>`.
```

## 5. Stop and ship

- **Cleared:** current behavior diff reviewed (and behavior fixes verified), no
  genuine bug open/disputed, no concern of your own, and either `APPROVE` or all
  remaining items `dismissed` with reasons.
- **Stuck:** a genuine realistic-bug dispute persists after two replies, or
  budget ends with an unverified fix or unresolved genuine bug. Show both sides
  (2-3 lines each) for the user; budget end is not clearance.

Do not push mid-loop. Push after clearance only if asked. On PRs, add (with
`on <effort>` only if verified):
- `Reviewed with sol-loop: <N> rounds with <model>. Verdict: approved.`
- `Reviewed with sol-loop: <N> rounds with <model>. Verdict: cleared (dismissed <ids>: <brief reasons>).`

Report: rounds, model, changes made, diff size before/after, fixed/dismissed/
declined findings with reasons, usage if exposed (else say not), pushed or not.
