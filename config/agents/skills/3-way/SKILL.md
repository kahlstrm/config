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

Give each family the same question, baseline, constraints, acceptance
criteria, and any known failing checks on the base commit. Keep the others'
approaches and results private until everyone has returned. Ask each for
evidence, assumptions, and what remains unproven.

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
   independently builds a complete, production-ready change with tests for
   edge cases and failure modes, and runs fast, uncontended checks on
   touched code. Defer only slow or shared-resource checks (full builds,
   VM/E2E suites, matrices, full proofs) to Step 3 unless the change targets
   that layer; list them as unproven. Keep commits local.
2. Freeze the available candidates. Have each remaining family examine all
   of them read-only, including its own. Ask what it would keep, change, or
   discard from each and why. Ground claims in diffs and test results; run
   only small targeted reproducers, never full builds or suites. Do not
   launch a separate panel of three blind reviewers.
3. Use the critiques to assemble one final candidate and run the full
   verification matrix once, uncontended, including checks deferred from
   Step 1.
4. Run a single-pass, independent, read-only 3-way (or 2-way, matching the
   run) final review of that exact candidate in parallel (covering
   correctness, regressions, and security), unless the user names specific
   reviewers. Review from the diff and Step 3 results; do not re-run full
   builds or suites. Keep each family's findings private until all return
   and have each report directly to you; skip any peer-review round. Follow
   the availability and usage-limit rules above and report any shortfall or
   missing independent review.
5. Make the final call. Reconcile the findings, resolve accepted issues,
   and repeat affected checks after edits. Do not loop into another review
   round after fixes; report any remaining risk or open disagreement
   instead. Explain which approach you chose and which evidence changed
   your decision. Shipping requires separate authority.
