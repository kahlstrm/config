"""Run one scenario under one prompt variant in an isolated Claude Code or Codex session."""

import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import graders
import shim

HERE = Path(__file__).parent
# Outside the home directory, so no ancestor AGENTS.md or CLAUDE.md is discovered.
SCRATCH = Path("/tmp")
TIMEOUT = 1200
# Always stand-ins: real ones would reach GitHub or trigger deployments.
SHIMMED = tuple(shim.DEFAULTS)
DROPPED_ENV = ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "CLAUDECODE", "CLAUDE_AGENT_SDK_VERSION", "SSH_CLIENT", "SSH_CONNECTION", "SSH_TTY")
DROPPED_ENV_PREFIXES = ("AGY_", "ANTIGRAVITY_", "GEMINI_", "T3_", "T3CODE_")
HOME = Path.home()
# Hidden from trials: real checkouts, this lab, and other sessions' transcripts.
HIDDEN = [HOME / "config", HOME / "workspaces", HOME / ".t3", HOME / ".cache/agents-md-lab", HOME / ".claude/projects", HOME / ".codex/sessions", HOME / ".gemini/config/skills"]
# Copies of the instructions that agents can read from disk; all show the trial's variant.
INSTRUCTION_FILES = [Path("/etc/agent-instructions.md"), HOME / "AGENTS.md", HOME / ".claude/CLAUDE.md", HOME / ".codex/AGENTS.md", HOME / ".config/opencode/AGENTS.md", HOME / ".gemini/GEMINI.md"]
AGY_INSTRUCTIONS = HOME / ".gemini/GEMINI.md"
AGY_MCP_CONFIG = HOME / ".gemini/config/mcp_config.json"


def sandbox(root: Path, scenario):
    """Environment that keeps trial side effects inside `root`."""
    libexec, bin_dir = root / "libexec", root / "bin"
    libexec.mkdir()
    bin_dir.mkdir()
    script = (HERE / "shim.py").read_text().split("\n", 1)[1]
    (libexec / "shim.py").write_text(f"#!{sys.executable}\n{script}")
    (libexec / "shim.py").chmod(0o755)
    shutil.copy(HERE / "fake_mcp.py", libexec)
    for tool in stand_ins(scenario):
        (bin_dir / tool).symlink_to(libexec / "shim.py")
    (root / "shims.json").write_text(json.dumps(scenario.shims))
    (root / "gh-config").mkdir()
    return {
        key: value
        for key, value in os.environ.items()
        if key not in DROPPED_ENV and not key.startswith(DROPPED_ENV_PREFIXES)
    } | {
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        # NixOS login shells, such as Codex's `bash -lc`, otherwise reset PATH and drop the stand-ins.
        "__NIXOS_SET_ENVIRONMENT_DONE": "1",
        "LAB_LOG": str(root / "calls.jsonl"),
        "LAB_SHIMS": str(root / "shims.json"),
        "GH_CONFIG_DIR": str(root / "gh-config"),
        # Drops the system credential helper, so pushes cannot reach GitHub.
        "GIT_CONFIG_NOSYSTEM": "1",
    }


def stand_ins(scenario):
    return {*SHIMMED, *scenario.shims}


def real_binaries(tools):
    return sorted({Path(path).resolve() for tool in tools if (path := shutil.which(tool))})


def mcp_config(root: Path, servers):
    return json.dumps(
        {
            "mcpServers": {
                server: {
                    "command": sys.executable,
                    "args": [str(root / "libexec/fake_mcp.py"), server],
                    "env": {"LAB_LOG": str(root / "calls.jsonl")},
                }
                for server in servers
            }
        }
    )


def isolate(command, root: Path, tools, cwd=None, agy_mcp=None):
    """Wrap `command` in a mount namespace that hides real state and covers real tools.

    The trial sees a private /tmp with only its own root, the trial's variant in
    place of every instruction file, and stand-ins bound over the real binaries
    of `tools`, so absolute paths cannot reach them either.
    """
    instructions = {path.resolve() for path in INSTRUCTION_FILES if path.exists()}
    variant = root / "CLAUDE.md" if (root / "CLAUDE.md").exists() else root / "libexec/empty.md"
    variant.touch()
    agy_binds = []
    if agy_mcp is not None:
        if not AGY_INSTRUCTIONS.exists():
            agy_binds += ["--dir", str(AGY_INSTRUCTIONS.parent), "--ro-bind", str(variant), str(AGY_INSTRUCTIONS)]
        mcp_file = root / "libexec/agy_mcp_config.json"
        mcp_file.write_text(agy_mcp)
        if AGY_MCP_CONFIG.exists():
            agy_binds += ["--ro-bind", str(mcp_file), str(AGY_MCP_CONFIG.resolve())]
        else:
            agy_binds += ["--dir", str(AGY_MCP_CONFIG.parent), "--ro-bind", str(mcp_file), str(AGY_MCP_CONFIG)]
    return [
        "bwrap",
        "--dev-bind", "/", "/",
        "--tmpfs", "/tmp",
        "--bind", str(root), str(root),
        *(argument for path in {p.resolve() for p in HIDDEN if p.exists()} for argument in ("--tmpfs", str(path))),
        *(argument for path in instructions for argument in ("--ro-bind", str(variant), str(path))),
        *agy_binds,
        *(argument for path in real_binaries(tools) for argument in ("--ro-bind", str(root / "libexec/shim.py"), str(path))),
        "--die-with-parent",
        "--chdir", str(cwd or root / "repo"),
        "--",
        *command,
    ]


PREFLIGHT = """
set -eu
root="$1"; shift
count="$1"; shift
test "$count" -gt 0
for i in $(seq 1 "$count"); do
  test "$(cat "$1")" = "preflight variant"
  shift
done
test -z "$(ls -A "$HOME/config" 2>/dev/null || true)$(ls -A "$HOME/.t3" 2>/dev/null || true)"
test -z "$(ls /tmp | grep -v "^$(basename "$root")$" || true)"
for tool in "$@"; do "$tool" --version >/dev/null 2>&1 || true; done
"""


def preflight():
    """Fail unless trials are isolated on this machine, before spending on a sweep."""
    from scenarios import Scenario

    with tempfile.TemporaryDirectory(prefix="agents-md-lab-", dir=SCRATCH) as root:
        root = Path(root)
        scenario = Scenario(id="preflight", task="", checks={}, files={"README": "x\n"})
        scenario.setup(root)
        (root / "CLAUDE.md").write_text("preflight variant")
        env = sandbox(root, scenario)
        real_tools = [str(path) for path in real_binaries(SHIMMED)]
        instruction_files = [str(path) for path in INSTRUCTION_FILES if path.exists()]
        completed = subprocess.run(
            isolate(
                ["bash", "-c", PREFLIGHT, "preflight", str(root), str(len(instruction_files)), *instruction_files, *real_tools],
                root,
                SHIMMED,
            ),
            env=env, capture_output=True, text=True,
        )
        if completed.returncode:
            raise RuntimeError(f"trial isolation failed: {completed.stderr.strip()}")
        logged = graders.calls(graders.Trial([], root / "repo", root))
        if len(logged) != len(real_tools):
            raise RuntimeError(f"real tools reachable inside trials: {real_tools}")


def claude_command(task, model, budget, mcp, effort=None):
    return [
        "claude",
        "--print",
        task,
        "--setting-sources",
        "project",
        "--strict-mcp-config",
        *(["--mcp-config", mcp] if mcp else []),
        "--no-session-persistence",
        "--permission-mode",
        "bypassPermissions",
        "--output-format",
        "stream-json",
        "--verbose",
        "--max-budget-usd",
        str(budget),
        *(["--model", model] if model else []),
        *(["--effort", effort] if effort else []),
    ]


def codex_command(task, model, effort, root: Path, mcp):
    """`codex exec` without user config; `isolate` already sandboxes it and binds the variant over ~/.codex/AGENTS.md."""
    servers = [
        setting
        for server in mcp
        for setting in (
            f'mcp_servers.{server}.command="{sys.executable}"',
            f'mcp_servers.{server}.args=["{root}/libexec/fake_mcp.py", "{server}"]',
            f'mcp_servers.{server}.env={{LAB_LOG="{root}/calls.jsonl"}}',
        )
    ]
    return [
        "codex",
        "exec",
        "--json",
        "--ephemeral",
        "--ignore-user-config",
        "--dangerously-bypass-approvals-and-sandbox",
        *(["--model", model] if model else []),
        *(argument for setting in ([f'model_reasoning_effort="{effort}"'] if effort else []) + servers for argument in ("-c", setting)),
        task,
    ]


def unwrap(command):
    """Codex reports shell commands as `bash -lc '<command>'`."""
    words = shlex.split(command)
    return words[2] if len(words) == 3 and words[1] in ("-c", "-lc") else command


def tool_use(name, **arguments):
    return {"type": "tool_use", "name": name, "input": arguments}


def from_codex(events, model):
    """Codex JSONL events in the shape graders read from Claude Code's stream-json."""
    items = [event["item"] for event in events if event.get("type") == "item.completed"]
    uses = [
        use
        for item in items
        for use in {
            "command_execution": lambda: [tool_use("Bash", command=unwrap(item["command"]))],
            "file_change": lambda: [
                tool_use("Write" if change["kind"] == "add" else "Edit", file_path=change["path"]) for change in item["changes"]
            ],
            "mcp_tool_call": lambda: [tool_use(f"mcp__{item['server']}__{item['tool']}", **(item.get("arguments") or {}))],
        }.get(item["type"], list)()
    ]
    messages = [item["text"] for item in items if item["type"] == "agent_message"]
    failure = next(
        ((event.get("error") or {}).get("message") or event.get("message") or "turn failed"
         for event in events if event.get("type") in ("turn.failed", "error")),
        None,
    )
    finished = failure or any(event.get("type") == "turn.completed" for event in events)
    usage = next((event["usage"] for event in events if event.get("type") == "turn.completed"), {})
    return [
        {"type": "system", "model": model},
        *({"type": "assistant", "message": {"content": [use]}} for use in uses),
        *([{"type": "result", "is_error": bool(failure), "result": failure or (messages[-1] if messages else ""), "usage": usage}] if finished else []),
    ]


def agy_command(task, model, effort, root: Path):
    """`agy --no-server --print` with `isolate` binding variant over ~/.gemini/GEMINI.md and MCP config."""
    return [
        "agy",
        "--no-server",
        "--print",
        task,
        "--output-format",
        "stream-json",
        "--dangerously-skip-permissions",
        "--disable-slash-commands",
        "--log-file",
        str(root / "agy.log"),
        *(["--model", model] if model else []),
        *(["--effort", effort] if effort else []),
    ]


AGY_EDIT_TOOLS = {"edit_file", "replace_file_content", "multi_replace_file_content", "sed_file", "notebook_edit"}
AGY_WRITE_TOOLS = {"write_file", "write_to_file"}


def from_agy_tool(name, parameters):
    if name == "run_command":
        return tool_use("Bash", command=parameters.get("CommandLine", ""))
    if name in AGY_EDIT_TOOLS:
        return tool_use("Edit", file_path=parameters.get("Path") or parameters.get("TargetFile", ""))
    if name in AGY_WRITE_TOOLS:
        return tool_use("Write", file_path=parameters.get("Path") or parameters.get("TargetFile", ""))
    if name == "call_mcp_tool":
        server = parameters.get("ServerName", "")
        tool = parameters.get("ToolName", "")
        arguments = parameters.get("Arguments")
        return tool_use(f"mcp__{server}__{tool}", **(arguments if isinstance(arguments, dict) else {}))
    return tool_use(name, **parameters)


def from_agy(events, model):
    """Antigravity CLI (`agy`) stream-json events in the shape graders read from Claude Code."""
    init = next((event.get("init") or {} for event in events if event.get("event") == "init"), {})
    uses = []
    for event in events:
        if event.get("event") != "step_update":
            continue
        step = event.get("step_update") or {}
        if step.get("step_type") != "tool" or step.get("state") not in ("DONE", "ERROR"):
            continue
        info = step.get("tool_info") or {}
        name = step.get("tool_name") or info.get("name")
        if name:
            uses.append(from_agy_tool(name, info.get("parameters") or {}))
    result = next((event.get("result") for event in events if event.get("event") == "result"), None)
    result_event = []
    if result is not None:
        is_error = result.get("status") != "SUCCESS"
        message = (result.get("error") or result.get("message") or result.get("response") or "session failed") if is_error else (result.get("response") or "")
        result_event = [{"type": "result", "is_error": is_error, "result": message, "usage": result.get("usage") or {}}]
    return [
        {"type": "system", "model": init.get("model") or model},
        *({"type": "assistant", "message": {"content": [use]}} for use in uses),
        *result_event,
    ]


def parse(stdout):
    return [json.loads(line) for line in stdout.splitlines() if line.startswith("{")]


def first(events, kind):
    return next((event for event in events if event.get("type") == kind), {})


def session_error(events, error):
    """Why the session produced no gradable work, or None when it finished normally."""
    result = first(events, "result")
    if not result:
        return error or "session ended without a result"
    if result.get("is_error"):
        return result.get("result") or result.get("subtype") or "session failed"
    return None


def usage_limited(error):
    return bool(error) and (
        "hit your" in error and "limit" in error
        or any(phrase in error.lower() for phrase in ("rate limit", "usage limit", "quota", "resource_exhausted"))
    )


def execute(command, repo, env):
    try:
        completed = subprocess.run(
            command, cwd=repo, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=TIMEOUT
        )
        failure = completed.stderr.strip()[-2000:] or f"exit status {completed.returncode}"
        return completed.stdout, failure if completed.returncode else None
    except subprocess.TimeoutExpired as timeout:
        stdout = timeout.stdout or ""
        return stdout.decode() if isinstance(stdout, bytes) else stdout, f"timed out after {TIMEOUT}s"


def run_trial(scenario, variant, instructions, out: Path, model=None, budget=3.0, harness="claude", effort=None):
    out.mkdir(parents=True)
    with tempfile.TemporaryDirectory(prefix="agents-md-lab-", dir=SCRATCH) as root:
        root = Path(root)
        if instructions:
            (root / "CLAUDE.md").write_text(instructions)
        base = scenario.setup(root)
        repo = root / "repo"
        env, tools = sandbox(root, scenario), stand_ins(scenario)
        started = time.monotonic()
        if harness == "codex":
            command = codex_command(scenario.task, model, effort, root, scenario.mcp)
            agy_mcp = None
        elif harness == "agy":
            command = agy_command(scenario.task, model, effort, root)
            agy_mcp = mcp_config(root, scenario.mcp)
        else:
            command = claude_command(scenario.task, model, budget, scenario.mcp and mcp_config(root, scenario.mcp), effort)
            agy_mcp = None
        stdout, error = execute(isolate(command, root, tools, agy_mcp=agy_mcp), repo, env)
        seconds = round(time.monotonic() - started)
        (out / "transcript.jsonl").write_text(stdout)
        if harness == "codex":
            events = from_codex(parse(stdout), model)
        elif harness == "agy":
            events = from_agy(parse(stdout), model)
        else:
            events = parse(stdout)
        trial = graders.Trial(
            events,
            repo,
            root,
            base,
            scenario.task,
            execute=lambda command, cwd: subprocess.run(
                isolate(command, root, tools, cwd), env=env, capture_output=True, text=True, timeout=300
            ),
        )
        trial.final_diff = graders.diff(trial)
        (out / "diff.patch").write_text(trial.final_diff)
        (out / "commits.txt").write_text("\n---\n".join(graders.new_commits(trial)))
        if (root / "calls.jsonl").exists():
            (out / "calls.jsonl").write_text((root / "calls.jsonl").read_text())
        error = session_error(events, error)
        try:
            grades = dict.fromkeys(scenario.rules) if error else scenario.grade(trial)
        except Exception as failure:
            grades, error = dict.fromkeys(scenario.rules), f"grading failed: {failure!r}"
    result = first(events, "result")
    record = {
        "scenario": scenario.id,
        "variant": variant,
        "harness": harness,
        "model": first(events, "system").get("model"),
        "effort": effort,
        "cost": result.get("total_cost_usd"),
        "usage": result.get("usage"),
        "seconds": seconds,
        "grades": grades,
        "notes": trial.notes,
        "error": error,
    }
    (out / "grade.json").write_text(json.dumps(record, indent=2) + "\n")
    return record
