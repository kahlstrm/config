---
name: 3-way
description: Use when the user asks for 3-way work, including formalization, verification, benchmarking, investigation, or implementation. Run independent model families in parallel and reconcile their evidence.
---

# 3-way

You coordinate and make the final call. Use GPT-6.3 Astra, Gemini 4 Neon,
and Claude Opus 5.6 (`claude-opus-5-6`) unless the user specifies otherwise.

## Start independently

Give each family the same question, baseline, constraints, and acceptance
criteria. Keep the others' approaches and results private until everyone
has returned. Ask each for evidence, assumptions, and what remains unproven.

If a family hits a usage limit, continue with the others. Aim for at least
two families. Report any shortfall and any missing review. Never silently
substitute a model or count multiple runs of one family as independent families.

## Formalize, verify, benchmark, or investigate

Use read-only access or isolated scratch space. Have each family report
directly to you. Skip the peer review round.

Compare assumptions before comparing conclusions. For proofs, identify
the property, bounds, and counterexamples. For benchmarks, check that the
workload, environment, and units match. Resolve disagreements with the
smallest decisive check available. Explain what the evidence establishes
and what remains open.

## Implement

1. Give each family an isolated worktree at the same base commit. Each
   independently implements and tests the change. Keep commits local.
2. Freeze the available candidates. Have each remaining family examine all
   of them read-only, including its own. Ask what it would keep, change, or
   discard from each and why. Use concrete failures and test results.
   Do not launch a separate panel of three blind reviewers.
3. Use the critiques to assemble one candidate. Request a security review
   of that exact candidate from the user's chosen reviewer or, by default,
   Astra 6.3. If the default is excluded or unavailable, use another
   permitted family and disclose the change. If the reviewer authored the
   synthesis, include a second permitted family when available. Report any
   missing independent review.
4. Make the final call. Resolve findings, verify the integrated change, and
   repeat affected checks after edits. Explain which approach you chose and
   which evidence changed your decision. Shipping requires separate authority.
