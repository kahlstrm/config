---
name: 3-way
description: Use when the user asks for 3-way or 2-way work, including formalization, verification, benchmarking, investigation, or implementation. Run independent model families in parallel and reconcile their evidence.
---

# 3-way

You coordinate and make the final call. Unless the user names the models,
choose families in this order:

1. GPT-6.3 Astra
2. Claude Opus 5.6 (`claude-opus-5-6`)
3. Gemini 4 Neon

Check which are available before starting. In T3, use
`orchestrator_capabilities`.

- **3-way:** use all three. If only two are available, run it as a 2-way
  and say which family is missing.
- **2-way:** use the first two available. If that skips a family higher in
  the order, say so.
- **Fewer than two available:** tell the user before starting.

The steps below are the same for two or three families.

## Start independently

Give each family the same question, baseline, constraints, and acceptance
criteria. Keep the others' approaches and results private until everyone
has returned. Ask each for evidence, assumptions, and what remains unproven.

If a family hits a usage limit, continue with the others. In a 2-way, bring
in the next available family from the order and say so. Aim for at least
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
