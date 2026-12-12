---
name: one-pager
description: >-
  Render a scannable visual one-pager for a project status update, architecture
  proposal, or decision briefing, comparing what we do currently against the
  latest proposal or options. Use when the user asks for a "one-pager", "status
  report", "project status", "journey so far", "executive summary", or to
  visualize an architecture, proposal, or initiative's state.
---

Create a visual one-pager for: $ARGUMENTS (default: the current initiative, architecture, or thread's state)

1. **Frame around current reality vs. the latest proposal (or options):** Anchor comparisons against what we do currently. Omit intermediate drafts, dead-end experiments, and internal iteration history unless asked.
2. **Keep evidence honest:** Distinguish measured results, live/running work, and projections or open gates. Label summary statistics (such as averages, medians, or percentiles) and sample caveats accurately — never fabricate numbers or blur measured and projected data.
3. **Use semantic states, not decorative styling:** Convey meaning consistently (done/improvement, live/active, caveat/gate, risk/baseline) using the host's native styling rather than inventing a bespoke theme. Keep copy dense, tabular, and scannable in ~10 seconds — short labels, clear numbers, concrete `current → proposed` sublines, no prose paragraphs.
4. **Compose 3–4 compact cards (5 max) from the building blocks that fit the subject** (never force a timeline, KPI strip, or footer when the topic doesn't need one, and do not repeat the same facts across cards):
   - **Timeline / phases:** chronological steps showing what is done, running now, and next/gated *(natural lead for status updates)*.
   - **Headline numbers:** 3–4 key metrics pairing the headline figure with a short label and `current → proposed` subline.
   - **Architecture / flow diagram:** end-to-end system or data flow with a clear legend *(natural lead for architecture proposals)*.
   - **Design options / trade-offs:** side-by-side option cards with concise tags highlighting each trade-off.
   - **Data comparisons:** proportional bars, current-vs-proposed tables, capacity/headroom bars, or statistical distributions (only where real data exists).
   - **Proof, remaining gates & what's next:** status-tagged cards pairing verified guarantees with open risks, gates, and next decisions.
5. **Output format (default HTML; PNG when asked):**
   - **HTML (default):** When an inline HTML renderer is available (in T3 Code, look up `html_preview` and `html_render` via `tool_search` before assuming unavailable), follow the host's layout and theming rules, inspect the preview for text overflow, clipping, or awkward line wraps, and render inline (if preview fails, render with an estimated height). Do not announce or restate the rendered page; add only 1–2 concise lines for active work, open questions, or the file path. Without an HTML renderer, output concise Markdown using the same chosen sections.
   - **PNG (when asked for an image to post, send, or use elsewhere):** Produce a `.png` file (dark theme by default, light if requested) and return its path rather than rendering inline.
