#!/usr/bin/env python3
"""tmux-resurrect post-save-layout hook to restore agy chats, pi sessions, and nvim buffers."""

import hashlib
import os
import re
import shlex
import stat
import subprocess
import sys
import tempfile
import time

_UUID_PAT = r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
UUID_STR_RE = re.compile(rf"^{_UUID_PAT}$")
PRESENCE_RE = re.compile(r"/antigravity-cli/presence/([0-9a-fA-F-]+)\.lock$")
CLI_LOG_RE = re.compile(r"/antigravity-cli/log/cli-[^/]+\.log$")
AGY_LOG_DIR = os.path.expanduser("~/.gemini/antigravity-cli/log")
SAFE_NAME_RE = re.compile(r"[^A-Za-z0-9_-]")

_UUID_BYTES = _UUID_PAT.encode("ascii")
_GLOG = rb"^I\d{4} \d{2}:\d{2}:\d{2}\.\d+\s+\d+\s+"

LOG_EVENT_RE = re.compile(
    _GLOG
    + rb"(?:"
    rb"server\.go:\d+\] Starting language server process with pid (?P<pid>\d+)\r?$"
    rb"|common\.go:\d+\] Resuming conversation (?P<resume>" + _UUID_BYTES + rb")\r?$"
    rb"|conversation_manager\.go:\d+\] Starting new conversation \("
    rb"|conversation_manager\.go:\d+\] Stopping conversation stream\r?$"
    rb"|conversation_manager\.go:\d+\] Streaming conversation (?P<stream>" + _UUID_BYTES + rb")\r?$"
    rb"|conversation_manager\.go:\d+\] Forwarding user message to conversation (?P<forward>" + _UUID_BYTES + rb") \("
    rb"|server\.go:\d+\] Created conversation (?P<created>" + _UUID_BYTES + rb") \("
    rb")",
    re.MULTILINE,
)

# Multiline shell commands logged by go_command.go can contain raw lines mimicking glog headers.
_GO_CMD_START_RE = re.compile(_GLOG + rb"go_command\.go:\d+\] command \(\[")
_GO_CMD_END_RE = re.compile(
    rb"\]\) ended (?:by \"[^\"]*\" from outside the server; reporting exit code \d+"
    rb"|with unrecognized status \"[^\"]*\"; reporting it as canceled)\r?$"
)

# Loader flags that consume a following argument token before the target executable.
_LD_LINUX_VALUE_FLAGS = frozenset({
    "--library-path", "--glibc-hwcaps-prepend", "--glibc-hwcaps-mask",
    "--inhibit-rpath", "--audit", "--preload", "--argv0",
})
_QEMU_VALUE_FLAGS = frozenset({
    "-L", "-E", "-U", "-0", "-B", "-R", "-d", "-D", "-g", "-p", "-s",
    "-cpu", "-r", "-trace", "-plugin", "-seed", "-pagesize", "-reserved-va",
    "-stack-size", "-dfilter",
})

# Go flag names (1-2 leading dashes) that consume a following argument token.
_AGY_VALUE_FLAG_NAMES = frozenset({
    "i", "prompt-interactive",
    "p", "print", "prompt",
    "r", "resume", "conversation",
    "add-dir", "agent", "effort", "hub-port", "input-format",
    "json-schema", "log-file", "mode", "model", "output-format",
    "print-timeout", "project", "settings",
})
_RESUME_FLAG_NAMES = frozenset({"r", "resume", "conversation"})

STATE_HOME = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
NVIM_SESSIONS_DIR = os.path.join(STATE_HOME, "nvim", "tmux-sessions")
STALE_SESSION_DAYS = 30


def build_children_map() -> dict[int, list[int]]:
    """Map parent PID -> child PIDs by reading /proc/*/stat once."""
    children: dict[int, list[int]] = {}
    try:
        entries = os.listdir("/proc")
    except OSError:
        return children

    for name in entries:
        if not name.isdigit():
            continue
        pid = int(name)
        try:
            with open(f"/proc/{pid}/stat", "r", encoding="utf-8", errors="ignore") as f:
                stat_text = f.read()
            # Process comm sits inside (...); parse fields after the final ')'
            rest = stat_text.rsplit(")", 1)[1].split()
            ppid = int(rest[1])
            children.setdefault(ppid, []).append(pid)
        except (OSError, IndexError, ValueError):
            continue
    return children


def _read_proc_cmdline(pid: int) -> list[str]:
    """Read /proc/<pid>/cmdline as a list of surrogate-escaped argv tokens."""
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            raw = f.read()
    except OSError:
        return []
    return [part.decode("utf-8", "surrogateescape") for part in raw.split(b"\x00") if part]


def _split_cmd(full_cmd: str) -> list[str]:
    """Split a shell command string with shlex, returning [] on syntax errors."""
    try:
        return shlex.split(full_cmd)
    except ValueError:
        return []


def _find_agy_arg_start(tokens: list[str]) -> int:
    """Return the index after the agy executable token, unwrapping qemu/ld-linux loaders."""
    i = 0
    while i < len(tokens):
        prog = os.path.basename(tokens[i])
        if prog == "agy" or prog.startswith("agy."):
            return i + 1
        if prog.startswith("ld-linux"):
            val_flags = _LD_LINUX_VALUE_FLAGS
        elif prog.startswith("qemu-"):
            val_flags = _QEMU_VALUE_FLAGS
        else:
            return -1

        i += 1
        while i < len(tokens):
            tok = tokens[i]
            if tok == "--":
                i += 1
                break
            if tok in val_flags:
                i += 2
                continue
            if tok.startswith("-") and tok != "-":
                i += 1
                continue
            break
    return -1


def _parse_agy_args(tokens: list[str], start: int) -> tuple[bool, str | None]:
    """Parse Go-style agy flags from tokens[start:], returning (is_server, resume_uuid)."""
    resume_id: str | None = None
    i = start
    while i < len(tokens):
        tok = tokens[i]
        if tok == "--":
            break
        if len(tok) < 2 or tok[0] != "-":
            # Go's flag.FlagSet stops parsing flags at the first non-flag positional token.
            if tok == "server":
                return True, None
            return False, resume_id

        stripped = tok[2:] if tok.startswith("--") else tok[1:]
        if not stripped or stripped[0] in ("-", "="):
            break

        name, eq, val = stripped.partition("=")
        if name in _AGY_VALUE_FLAG_NAMES:
            if not eq:
                if i + 1 >= len(tokens):
                    break
                val = tokens[i + 1]
                i += 2
            else:
                i += 1
            if name in _RESUME_FLAG_NAMES and UUID_STR_RE.match(val):
                resume_id = val
            continue
        i += 1
    return False, resume_id


def _find_pane_agy_procs(
    pane_pid: int, children: dict[int, list[int]]
) -> list[tuple[int, list[str], int]]:
    """BFS from pane_pid returning top-level (pid, tokens, arg_start) agy processes.

    Stops descending at matched agy processes so child tool commands are never inspected.
    """
    queue = [pane_pid]
    seen = {pane_pid}
    procs: list[tuple[int, list[str], int]] = []
    while queue:
        pid = queue.pop(0)
        tokens = _read_proc_cmdline(pid)
        arg_start = _find_agy_arg_start(tokens)
        if arg_start >= 0:
            procs.append((pid, tokens, arg_start))
            continue
        for child in children.get(pid, ()):
            if child not in seen:
                seen.add(child)
                queue.append(child)
    return procs


def _strip_deleted(target: str) -> str:
    return target[:-10] if target.endswith(" (deleted)") else target


def _build_agy_log_owners() -> dict[tuple[int, int], set[int]]:
    """Map (st_dev, st_ino) -> live agy PIDs holding each regular cli-*.log fd open."""
    owners: dict[tuple[int, int], set[int]] = {}
    try:
        entries = os.listdir("/proc")
    except OSError:
        return owners

    for name in entries:
        if not name.isdigit():
            continue
        pid = int(name)
        if _find_agy_arg_start(_read_proc_cmdline(pid)) < 0:
            continue
        fd_dir = f"/proc/{pid}/fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            fd_path = f"{fd_dir}/{fd}"
            try:
                target = _strip_deleted(os.readlink(fd_path))
                if not CLI_LOG_RE.search(target):
                    continue
                st = os.stat(fd_path)
            except OSError:
                continue
            if stat.S_ISREG(st.st_mode):
                owners.setdefault((st.st_dev, st.st_ino), set()).add(pid)
    return owners


def is_agy_server_cmd(full_cmd: str) -> bool:
    """Return True if a tmux-resurrect full_cmd represents `agy server ...`."""
    tokens = _split_cmd(full_cmd)
    start = _find_agy_arg_start(tokens)
    return start >= 0 and _parse_agy_args(tokens, start)[0]


def is_agy_server_pane(
    pane_pid: int | None,
    children: dict[int, list[int]],
    full_cmd: str = "",
    *,
    agy_procs: list[tuple[int, list[str], int]] | None = None,
) -> bool:
    """Return True if the pane (live /proc first, full_cmd fallback) is running `agy server`."""
    procs = (
        _find_pane_agy_procs(pane_pid, children)
        if agy_procs is None and pane_pid is not None
        else (agy_procs or [])
    )
    if procs:
        return any(_parse_agy_args(tokens, start)[0] for _, tokens, start in procs)
    return bool(full_cmd) and is_agy_server_cmd(full_cmd)


def _is_agy_pane(
    cmd: str,
    full_cmd: str,
    pane_pid: int | None,
    children: dict[int, list[int]],
    *,
    agy_procs: list[tuple[int, list[str], int]] | None = None,
) -> bool:
    """Return True if the pane is running agy (directly or via ld-linux/qemu)."""
    base = os.path.basename(cmd)
    is_direct = base == "agy" or base.startswith("agy.")
    is_loader = base.startswith("ld-linux") or base.startswith("qemu-")
    if not (is_direct or is_loader):
        return False
    if pane_pid is not None:
        procs = _find_pane_agy_procs(pane_pid, children) if agy_procs is None else agy_procs
        if procs:
            return True
    if is_direct:
        return True
    return _find_agy_arg_start(_split_cmd(full_cmd)) >= 0


def agy_pane_log_path(session: str, window: str, pane: str) -> str:
    """Build a deterministic, collision-free, length-bounded per-pane --log-file path."""
    key_bytes = b"\x00".join(os.fsencode(s) for s in (session, window, pane))
    digest = hashlib.sha256(key_bytes).hexdigest()[:12]
    prefix = SAFE_NAME_RE.sub("_", f"{session}-{window}-{pane}").strip("_-")[:32] or "pane"
    return os.path.join(AGY_LOG_DIR, f"cli-tmux-{prefix}-{digest}.log")


def parse_agy_log(
    log_path: str, owner_pids: set[int] | None = None
) -> tuple[str | None, bool]:
    """Derive the active conversation UUID from an agy CLI glog file.

    Returns (conv_id, had_events). `conv_id` is None for fresh panes before the
    first message and for panes cleared via /clear before any message is sent.
    `had_events` is False when the log belongs to a foreign PID (same-second
    collision) or contains no conversation lifecycle events yet.
    """
    try:
        with open(log_path, "rb") as f:
            data = f.read()
    except OSError:
        return None, False

    active: str | None = None
    created_empty: set[str] = set()
    log_pids: set[int] = set()
    had_events = False
    in_go_cmd = False

    for line in data.split(b"\n"):
        if in_go_cmd:
            if _GO_CMD_END_RE.search(line):
                in_go_cmd = False
            continue
        if not line.startswith(b"I"):
            continue
        if _GO_CMD_START_RE.match(line):
            if not _GO_CMD_END_RE.search(line):
                in_go_cmd = True
            continue

        m = LOG_EVENT_RE.match(line)
        if not m:
            continue

        pid_bytes = m.group("pid")
        if pid_bytes:
            log_pids.add(int(pid_bytes))
            continue

        had_events = True
        resume = m.group("resume")
        if resume:
            active = resume.decode("ascii")
            continue
        created = m.group("created")
        if created:
            created_empty.add(created.decode("ascii"))
            continue
        stream = m.group("stream")
        if stream:
            uid = stream.decode("ascii")
            active = None if uid in created_empty else uid
            continue
        forward = m.group("forward")
        if forward:
            uid = forward.decode("ascii")
            created_empty.discard(uid)
            active = uid
            continue
        # Starting new conversation or Stopping conversation stream
        active = None

    if owner_pids is not None and log_pids and (log_pids - owner_pids):
        return None, False
    return active, had_events


def find_agy_conversation(
    pane_pid: int,
    children: dict[int, list[int]],
    *,
    agy_procs: list[tuple[int, list[str], int]] | None = None,
    log_owners: dict[tuple[int, int], set[int]] | None = None,
) -> str | None:
    """Find the active Antigravity conversation UUID via lock fd, log fd, or cmdline."""
    procs = _find_pane_agy_procs(pane_pid, children) if agy_procs is None else agy_procs
    lock_matches: list[tuple[float, str]] = []
    log_fds: dict[tuple[int, int], tuple[float, str]] = {}
    owner_pids: set[int] = set()
    cmdline_resume: str | None = None

    for pid, tokens, arg_start in procs:
        is_srv, res_id = _parse_agy_args(tokens, arg_start)
        if is_srv:
            continue
        owner_pids.add(pid)
        if cmdline_resume is None and res_id is not None:
            cmdline_resume = res_id

        fd_dir = f"/proc/{pid}/fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            fd_path = f"{fd_dir}/{fd}"
            try:
                target = _strip_deleted(os.readlink(fd_path))
            except OSError:
                continue
            m = PRESENCE_RE.search(target)
            if m:
                try:
                    mtime = os.stat(fd_path).st_mtime
                except OSError:
                    mtime = 0.0
                lock_matches.append((mtime, m.group(1)))
                continue
            if CLI_LOG_RE.search(target):
                try:
                    st = os.stat(fd_path)
                except OSError:
                    continue
                if stat.S_ISREG(st.st_mode):
                    inode_key = (st.st_dev, st.st_ino)
                    prev = log_fds.get(inode_key)
                    if prev is None or st.st_mtime > prev[0]:
                        log_fds[inode_key] = (st.st_mtime, fd_path)

    if lock_matches:
        lock_matches.sort(key=lambda item: item[0], reverse=True)
        return lock_matches[0][1]

    if log_fds:
        owners = _build_agy_log_owners() if log_owners is None else log_owners
        ranked_logs = sorted(log_fds.items(), key=lambda item: item[1][0], reverse=True)
        for inode_key, (_, fd_path) in ranked_logs:
            if owners.get(inode_key, set()) - owner_pids:
                continue
            conv_id, had_events = parse_agy_log(fd_path, owner_pids=owner_pids)
            if had_events:
                return conv_id

    return cmdline_resume


def list_live_panes() -> dict[tuple[str, str, str], dict[str, str]]:
    """Query tmux once for all live panes and their saved session metadata."""
    fmt = "#{session_name}\t#{window_index}\t#{pane_index}\t#{pane_pid}\t#{pane_current_command}\t#{@pi_session}\t#{@nvim_session}"
    out = subprocess.check_output(
        ["tmux", "list-panes", "-a", "-F", fmt],
        encoding="utf-8",
        errors="surrogateescape",
    )
    panes: dict[tuple[str, str, str], dict[str, str]] = {}
    for line in out.rstrip("\n").split("\n") if out else ():
        parts = line.split("\t")
        if len(parts) < 7:
            continue
        key = (parts[0], parts[1], parts[2])
        panes[key] = {
            "pid": parts[3],
            "cmd": parts[4],
            "pi_session": parts[5],
            "nvim_session": parts[6],
        }
    return panes


def prune_stale_nvim_sessions(active_sessions: set[str]) -> None:
    """Remove old per-pane nvim session files not referenced by any live pane."""
    if not os.path.isdir(NVIM_SESSIONS_DIR):
        return
    cutoff = time.time() - STALE_SESSION_DAYS * 86400
    try:
        for name in os.listdir(NVIM_SESSIONS_DIR):
            path = os.path.join(NVIM_SESSIONS_DIR, name)
            if path in active_sessions:
                continue
            try:
                if os.path.isfile(path) and os.path.getmtime(path) < cutoff:
                    os.remove(path)
            except OSError:
                continue
    except OSError:
        pass


def rewrite_resurrect_file(path: str) -> None:
    path = os.path.realpath(path)
    if not os.path.isfile(path):
        return

    panes = list_live_panes()
    children = build_children_map()
    log_owners: dict[tuple[int, int], set[int]] | None = None
    active_nvim = {
        info["nvim_session"] for info in panes.values() if info["nvim_session"]
    }

    with open(path, "r", encoding="utf-8", errors="surrogateescape", newline="\n") as f:
        lines = f.readlines()

    out_lines: list[str] = []
    for line in lines:
        if not line.startswith("pane\t"):
            out_lines.append(line)
            continue

        raw = line.rstrip("\r\n")
        parts = raw.split("\t")
        if len(parts) < 11:
            out_lines.append(line)
            continue

        info = panes.get((parts[1], parts[2], parts[5]))
        if not info:
            out_lines.append(line)
            continue

        cmd = info["cmd"]
        full_cmd = parts[10][1:] if parts[10].startswith(":") else parts[10]
        try:
            pane_pid: int | None = int(info["pid"])
        except ValueError:
            pane_pid = None

        base_cmd_name = os.path.basename(cmd)
        may_be_agy = (
            base_cmd_name == "agy"
            or base_cmd_name.startswith(("agy.", "ld-linux", "qemu-"))
        )
        agy_procs = (
            _find_pane_agy_procs(pane_pid, children)
            if may_be_agy and pane_pid is not None
            else None
        )

        if may_be_agy and _is_agy_pane(cmd, full_cmd, pane_pid, children, agy_procs=agy_procs):
            if is_agy_server_pane(pane_pid, children, full_cmd, agy_procs=agy_procs):
                parts[10] = ":"
            else:
                if log_owners is None:
                    log_owners = _build_agy_log_owners()
                conv_id = (
                    find_agy_conversation(
                        pane_pid, children, agy_procs=agy_procs, log_owners=log_owners
                    )
                    if pane_pid is not None
                    else None
                )
                log_path = agy_pane_log_path(parts[1], parts[2], parts[5])
                base_cmd = f":agy --log-file {shlex.quote(log_path)}"
                parts[10] = f"{base_cmd} -r {conv_id}" if conv_id else base_cmd
        elif cmd == "pi":
            pi_session = info["pi_session"]
            if pi_session and os.path.isfile(pi_session):
                parts[10] = f":pi --session {shlex.quote(pi_session)}"
            else:
                parts[10] = ":pi"
        elif cmd == "nvim":
            nvim_session = info["nvim_session"]
            if nvim_session and os.path.isfile(nvim_session):
                parts[10] = f":nvim -S {shlex.quote(nvim_session)}"
            elif NVIM_SESSIONS_DIR in full_cmd:
                # Downgrade stale managed -S argv after all named buffers were closed
                parts[10] = ":nvim"

        # Preserve any managed nvim session still referenced in the saved file
        if NVIM_SESSIONS_DIR in parts[10]:
            for tok in _split_cmd(parts[10][1:]):
                if tok.startswith(NVIM_SESSIONS_DIR + os.sep):
                    active_nvim.add(tok)

        out_lines.append("\t".join(parts) + "\n")

    prune_stale_nvim_sessions(active_nvim)

    # Replace atomically so an interrupted save never leaves a truncated file
    dir_name = os.path.dirname(path)
    fd, tmp_path = tempfile.mkstemp(dir=dir_name, prefix=".resurrect-panes-")
    try:
        with os.fdopen(
            fd, "w", encoding="utf-8", errors="surrogateescape", newline="\n"
        ) as f:
            f.writelines(out_lines)
        os.replace(tmp_path, path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def main() -> None:
    if len(sys.argv) < 2:
        return
    try:
        rewrite_resurrect_file(sys.argv[1])
    except Exception:
        # Never break tmux-resurrect saves if inspection fails
        return


if __name__ == "__main__":
    main()
