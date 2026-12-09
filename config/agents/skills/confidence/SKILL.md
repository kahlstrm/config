---
name: confidence
description: Report how confident we are in a change or claim, rating each by evidence tier with gaps and a verdict. Use when the user asks "how confident are we", "confidence check", "what's verified", or when another skill's report step says to use it.
---

Assess confidence in: $ARGUMENTS (default: the current task's changes and claims)

1. List the claims the work depends on: behaviours the change should have, risks in the diff, and assumptions about the environment.
2. Rate each claim by the strongest evidence from this session:
   - **Verified live**: exercised in the real environment as users reach it.
   - **Tested**: a passing automated test that checks the behaviour.
   - **Reasoned**: supported by code, docs or the diff, but not run.
   - **Unverified**: not checked, or the check could not run.
   Evidence from another SHA, environment or earlier run counts as Reasoned. Never round up.
3. Cite the evidence for each claim: command, test name, URL or log line.
4. List gaps separately: what was not covered, why, and what would cover it.
5. Give a verdict: Ship, Ship with caveats, or Not yet. The weakest claim on a risky path sets it, not an average.
6. Report what exists. Propose checks for the gaps, and run them only when asked or when the calling skill says to.
7. When `html_render` is available (in T3 Code, look up `html_preview` and `html_render` via `tool_search` before assuming unavailable) and the work is non-trivial, render a compact visual: claims coloured by tier, gaps, and a topology or flow diagram when the change has one. If `html_preview` fails, call `html_render` anyway with an estimated height. Otherwise use a markdown table. Put the verdict and gaps in the reply text either way.
