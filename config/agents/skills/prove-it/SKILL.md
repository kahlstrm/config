---
name: prove-it
description: Prove a change through direct evidence by closing verification gaps and running a risk-gated counter-review, then report with the confidence skill. Use before opening a PR, or when the user says "prove it", "build confidence", "raise confidence", or "verify and review".
---

# Prove it

Raise confidence in the current change through direct evidence and a bounded cross-model skeptic check. You own the change, its proof, and its diff size — the goal is honest, evidence-backed confidence, not chasing a reviewer's `APPROVE`.

## 1. Scope & baseline

Run `git status --short`. Do not stash, discard, or bundle unrelated edits; scope to change paths if separable, else stop and ask.

Find base after `git fetch origin`: for a PR, `git merge-base HEAD origin/<baseRefName>`; otherwise `git merge-base HEAD origin/<default-branch>` (use user base or `HEAD` only when no remote exists). State intent, out-of-scope, and sibling conventions in 1–2 sentences.

Draft an initial `confidence` claim list (intended behaviors, diff risks, environment assumptions) rated honestly by current-session evidence (`Verified live` > `Tested` > `Reasoned` > `Unverified`; evidence from an earlier SHA or run counts as `Reasoned`).

## 2. Self-verification (up to 3 passes)

Focus on the weakest practical gap first:

- **Close closeable gaps:** run covering builds/linters/tests, reproduce failures and verify fixes, add a focused test when behavior lacks coverage, or exercise UI/runtime paths live. Green mocked tests alone do not prove user-facing behavior.
- **Fix real issues cleanly:** apply the smallest fix (prefer deleting/narrowing over defensive bloat or bespoke guards), downgrade evidence on modified code back to `Reasoned`, and re-verify.
- **Don't spin on irreducible gaps:** if a claim genuinely cannot be verified locally (prod/deploy-only, CI-only platform, missing credentials), record it as an explicit caveat instead of spinning.
- Stop early once no practical local gap remains, a pass produces no net confidence gain, or at 3 passes.

## 3. Risk-gated counter-review (1 pass; hard cap 2 lifetime)

- **Skip** on trivial/low-risk diffs (docs, formatting, mechanical tweaks with green checks) and record `skipped (trivial)`.
- **Hard lifetime cap:** run **1 pass** by default on behavior, infra, or non-trivial changes to catch author blind spots, inflated evidence tiers, and realistic bugs. Run **at most 2 passes total across the lifetime of the task/PR** (counting every pass across `prove-it`, `commit-pr`, `full-stop`, `ship-it`, CI/review fixes, and rebases) — **never run a 3rd pass**, even if later fixes touch high-risk code.
- **Model & effort** (never hardcode a version; use a user-named model if given):
  - **Routine (default):** latest Sol (`gpt-*-sol`) at `medium`.
  - **High-risk/complex:** latest Astra (`gpt-*-astra`) at `medium` — only for auth/access-control/firewall/sandbox enforcement, crypto/secrets, irreversible data mutation/deletion, concurrency/distributed state, or large multi-module refactors.
  - **No effort escalation:** keep `medium` reasoning effort on every pass unless the user explicitly asks for `high` (never self-escalate to `high` on a 2nd pass or after findings).
- **Dispatch:**
  - **Check prior count first:** before every dispatch, count all counter-review passes already run for this task/PR (from thread history, callers, or handoffs, and include the count such as `1/2` or `2/2` in status/handoffs). With `0` run: run pass 1. With `1` run: dispatch pass 2 only if a fix modified high-risk code; otherwise refresh local evidence only. With `2` run: never dispatch — refresh local evidence only.
  - In T3: call `orchestrator_capabilities`, pick latest Sol or Astra, and run one `delegate_task` (`role: "review"`, `mode: "async"`, effort in `target.options.reasoningEffort`, fresh `clientRequestId`). Do not edit scoped files while it runs, poll, or spawn a parallel/duplicate reviewer.
  - Outside T3: use a native Sol/Astra subagent or read-only local `codex`.
  - **Unavailable / error:** cancel if hung and record the caveat instead of blocking. In T3, report the unavailable reviewer and use a self-check only (never substitute another model, native subagent, or CLI); outside T3, fall back (`codex review` → read-only reviewer subagent → self-check).
- **Brief discipline (no drift):** send the template below verbatim (filling only the `<...>` fields and, on a 2nd pass, naming the high-risk area modified). Do **not** rewrite it into a "strict", "adversarial", or fuzzing prompt, and do **not** ask the reviewer to invent repro tests or hunt theoretical edge cases.

Counter-review brief (self-contained; T3 children receive no history):

```
Counter-review only. Do not edit, commit, push, comment on PRs, or start subagents or threads.
Repo: <abs path> Base: <sha> Intent: <intent> Out of scope: <scope>
See: git diff <base> [-- <paths>]; git status --short (read untracked).
Claims & evidence:
<claim table + gaps + checks run>

Read surrounding and sibling code first. Challenge:
1. Missing risky claims not listed above.
2. Overclaimed evidence tiers (e.g. mocks rated live, check does not cover the diff).
3. Concrete bugs, broken callers, or intent mismatches on realistic inputs.
Rules: respect repo/sibling conventions and standard tool semantics; no adversarial fuzzing,
synthetic edge cases, or defensive bloat; skip style unless it hides a bug.
Reply concisely: id, kind (missing-claim | overclaim | bug), file:line, evidence, smallest fix/check.
```

**Answer findings locally (no approval ping-pong):** Judge every item yourself. Fix real bugs or run missing checks locally (re-running affected checks and trimming any diff bloat); dismiss synthetic, out-of-scope, or convention-breaking items with concrete reasons. Recurring findings in the same area signal a need to **simplify the design or ask the user**, not to stack defensive state or patches.

**Re-run & stop rule:** Do **not** loop back just to earn `APPROVE`. Only if a fix modifies high-risk code **and** fewer than 2 counter-review passes have run across the entire task/PR may you run **one final 2nd pass**. Never start a 3rd pass. If the 2nd pass still surfaces real high-risk issues, apply only small, clean local fixes (if clear), set the verdict to **`Not yet`** (mandatory handoff — even if the local fix passes checks, because no 3rd counter-review is allowed), and **stop to ask the user or hand back** rather than spawning pass 3+ or layering more defensive state.

## 4. Report & verdict

- **In chat:** finish by running the `confidence` skill on the final diff/SHA (with its `html_render` visual when available, verdict, and gaps). When invoked by `full-stop` or `ship-it` and continuing to watch or merge, defer the `html_render` visual to the caller's final report (still render it here when stopping on `Not yet`).
- **Verdict handling:** `Ship` and `Ship with caveats` may proceed to PR/merge; `Not yet` (unfixed bug, failing check, unresolved major gap, or mandatory handoff when pass 2 surfaces real high-risk issues) stops before opening a PR or merging (open a draft PR only if explicitly asked).
- **In PR descriptions:** add a 1–2 line summary:
  - `Confidence: Ship. Counter-review: <model | skipped (trivial)>.`
  - `Confidence: Ship with caveats (<brief gaps>). Counter-review: <model | fallback (<method>) | skipped (<reason>)>.`
