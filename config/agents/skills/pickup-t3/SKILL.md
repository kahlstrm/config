---
name: pickup-t3
description: Find, read, and continue work from a T3 Code thread—via native T3 tools, linked T3 environments, or read-only SQLite access over SSH. Use when the user asks to "pick up from T3", "find a T3 thread", or resume work from a T3 server on another host.
---

# Pick up T3 Code work

Locate and read a T3 Code thread, reconcile its state against Git/GitHub, and continue the work cleanly.

## 1. Prefer native T3 tools

When T3 MCP tools are available:
- Check `t3_environment_links` if the thread lives on a linked remote machine, and pass its `environmentId` to `t3_thread_list`, `t3_thread_search`, and `t3_thread_read`.
- When referring to a T3 thread returned by T3 tools, cite its `link` verbatim.

## 2. Fallback: read-only SQLite inspection (local or over SSH)

If T3 tools are unavailable or the target T3 host is not linked, open `~/.t3/userdata/statev2.sqlite` **read-only** (`file:<path>?mode=ro` with `uri=True` in `python3`) so you never write to a live `t3 serve` database. Keep queries short to minimize delays to WAL checkpoints. For a remote host, run the read-only query over `ssh -o BatchMode=yes <ssh-host>`.

- **List active top-level user threads** (excluding deleted, archived, and internal subagent/provider rows):
  ```sh
  python3 - <<'EOF'
  import json, os, sqlite3
  db = os.path.expanduser("~/.t3/userdata/statev2.sqlite")
  c = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
  c.row_factory = sqlite3.Row
  projects = {r["project_id"]: dict(r) for r in c.execute("SELECT * FROM projection_projects")}
  for r in c.execute("""
    SELECT t.thread_id, t.project_id, t.title, t.updated_at, t.payload_json,
           (SELECT COUNT(*) FROM orchestration_v2_projection_messages m WHERE m.thread_id = t.thread_id) AS msgs
    FROM orchestration_v2_projection_threads t
    WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
      AND t.thread_id NOT LIKE 'thread:provider:%'
      AND t.thread_id NOT LIKE 'thread:delegated-task:%'
      AND t.thread_id NOT LIKE 'thread:subagent:%'
    ORDER BY t.updated_at DESC LIMIT 20
  """):
      p = projects.get(r["project_id"], {})
      pname = p.get("title") or p.get("name") or p.get("workspace_root") or r["project_id"]
      branch = (json.loads(r["payload_json"]) if r["payload_json"] else {}).get("branch") or ""
      print(f'{r["thread_id"]} | {pname} | {r["title"]} | {r["updated_at"][:10]} | {r["msgs"]} | {branch}')
  EOF
  ```
- **Search and read messages:** Filter `orchestration_v2_projection_threads.title` (or `orchestration_v2_projection_messages.search_text`), then read `role`, `created_at`, and `json.loads(payload_json).get("text")` from `orchestration_v2_projection_messages` for the chosen `thread_id`, reading the latest messages first on long threads.

## 3. Reconcile with Git and PRs

- Check the thread's branch, any worktrees under `~/.t3/worktrees` on the target host, and current `origin/main` + open/merged PRs (`pull_request_list` / `gh pr list --state all`) to separate already-merged changes from remaining work.
- Do not modify or delete remote T3 worktrees or send messages to another T3 thread unless the user asks.

## 4. Hand off or continue

Report a concise pickup summary before editing:
1. Thread title/ID (or verbatim T3 `link`) and goal
2. What already merged vs what remains open
3. Branch/PR/worktree state and any blockers or open questions
