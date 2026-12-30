#!/usr/bin/env python3
"""tmux-resurrect post-save-layout hook to restore agy chats, pi sessions, and nvim buffers."""

import os
import re
import shlex
import subprocess
import sys
import tempfile
import time

PRESENCE_RE = re.compile(r"/antigravity-cli/presence/([0-9a-fA-F-]+)\.lock$")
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
                stat = f.read()
            # Process comm sits inside (...); parse fields after the final ')'
            rest = stat.rsplit(")", 1)[1].split()
            ppid = int(rest[1])
            children.setdefault(ppid, []).append(pid)
        except (OSError, IndexError, ValueError):
            continue
    return children


def find_agy_conversation(pane_pid: int, children: dict[int, list[int]]) -> str | None:
    """Find the active Antigravity conversation UUID via open presence/*.lock fd."""
    queue = [pane_pid]
    seen = {pane_pid}
    matches: list[tuple[float, str]] = []

    while queue:
        pid = queue.pop(0)
        for child in children.get(pid, ()):
            if child not in seen:
                seen.add(child)
                queue.append(child)

        fd_dir = f"/proc/{pid}/fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            try:
                target = os.readlink(f"{fd_dir}/{fd}")
            except OSError:
                continue
            m = PRESENCE_RE.search(target)
            if m:
                try:
                    mtime = os.path.getmtime(target)
                except OSError:
                    mtime = 0.0
                matches.append((mtime, m.group(1)))

    if not matches:
        return None
    matches.sort(key=lambda item: item[0], reverse=True)
    return matches[0][1]


def list_live_panes() -> dict[tuple[str, str, str], dict[str, str]]:
    """Query tmux once for all live panes and their saved session metadata."""
    fmt = "#{session_name}\t#{window_index}\t#{pane_index}\t#{pane_pid}\t#{pane_current_command}\t#{@pi_session}\t#{@nvim_session}"
    out = subprocess.check_output(["tmux", "list-panes", "-a", "-F", fmt], text=True)
    panes: dict[tuple[str, str, str], dict[str, str]] = {}
    for line in out.splitlines():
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
    active_nvim = {
        info["nvim_session"] for info in panes.values() if info["nvim_session"]
    }

    with open(path, "r", encoding="utf-8") as f:
        lines = f.readlines()

    out_lines: list[str] = []
    for line in lines:
        if not line.startswith("pane\t"):
            out_lines.append(line)
            continue

        raw = line.rstrip("\n")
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

        if cmd == "agy" or (cmd.startswith("ld-linux") and "agy" in full_cmd):
            try:
                conv_id = find_agy_conversation(int(info["pid"]), children)
            except ValueError:
                conv_id = None
            parts[10] = f":agy -r {conv_id}" if conv_id else ":agy"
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
            try:
                for tok in shlex.split(parts[10][1:]):
                    if tok.startswith(NVIM_SESSIONS_DIR + os.sep):
                        active_nvim.add(tok)
            except ValueError:
                pass

        out_lines.append("\t".join(parts) + "\n")

    prune_stale_nvim_sessions(active_nvim)

    # Replace atomically so an interrupted save never leaves a truncated file
    dir_name = os.path.dirname(path)
    fd, tmp_path = tempfile.mkstemp(dir=dir_name, prefix=".resurrect-panes-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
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
