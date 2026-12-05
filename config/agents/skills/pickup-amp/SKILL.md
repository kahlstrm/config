---
name: pickup-amp
description: Find, read, and continue work from an Amp thread using the local amp CLI. Use when the user asks to "pick up from Amp", "continue an Amp thread", "find in Amp", or gives an Amp thread ID or URL (T-...).
---

# Pick up Amp work

Pull context and current state from Amp (`ampcode.com`) via the local `amp` CLI, reconcile it with Git/GitHub, and continue the work locally.

## 1. Verify account

Run `amp account list` to confirm the active account. If a thread is missing and another saved account is listed, tell the user which account is active and let them switch (`amp account switch <account>`) or sign in (`amp login`). Do not switch accounts silently unless the user asks.

## 2. Find the thread

- If the user gave a thread ID (`T-...`) or URL (`https://ampcode.com/threads/T-...`), use it directly.
- Otherwise list or search threads as JSON and format with `jq`:
  ```sh
  amp threads list --limit 15 --json | jq -r '.[] | [.id, .title, .updated, .messageCount] | @tsv'
  amp threads search "<query>" --limit 20 --json | jq -r '.[] | [.id, .title, .updatedAt] | @tsv'
  ```
  `amp threads search` supports `repo:`, `pr:`, `after:`, `before:`, `archived:`, and `id:` filters.
- When multiple threads match, show a concise table (title, updated date, message count, ID) and confirm which one to pick up.

## 3. Read context without flooding the window

- For short threads (~50 messages or fewer), read directly with `amp threads markdown <thread-id>`.
- For long threads, extract user/assistant text blocks from `amp threads export <thread-id>` with `jq` and bound the output (for example, the last 30 text messages or a topic filter) instead of dumping raw tool logs or CI webhook JSON:
  ```sh
  amp threads export <thread-id> | jq -r '
    [ .messages[]
      | select(.role=="user" or .role=="assistant")
      | {t: (.meta.sentAt // .createdAt // ""), role, text: ([.content[]? | select(.type=="text") | .text] | join(" "))}
      | select(.text != "") ]
    | .[-30:][]
    | "\(.t) [\(.role)] \(.text[:500] | gsub("\n"; " "))"
  '
  ```
  Add `| select(.text | test("<topic>"; "i"))` inside the array before `]` when searching a long thread for a specific topic, then read targeted messages in full if needed.
- Note any referenced Amp artifacts (`ampcode.com/artifacts/...`), child/parent thread IDs, PR numbers, and branch names.

## 4. Reconcile with Git and PRs

- Cross-check the thread's claims against the current repository (`git fetch origin`, `git status`, `git branch -a`, and `pull_request_list` / `gh pr list --state all`) so you do not redo work that already merged or miss newer commits on `main`.
- If unpushed changes exist only inside a remote Amp Orb, ask the user before sending a remote follow-up (`amp threads continue <thread-id> -ox "<prompt>"`) to push a WIP branch—never mutate a remote Amp thread unasked.

## 5. Hand off or continue

Report a concise pickup summary before editing:
1. Thread ID/title and goal
2. What already landed on `main` vs what remains open
3. Active branch/PR/worktree and any blockers or open user decisions
