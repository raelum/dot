#!/usr/bin/env python3
"""PreToolUse hook that validates shell commands and file-tool paths against safety policies."""

import json
import os
import re
import shlex
import sys
from urllib.parse import unquote, urlparse

HOME = os.path.realpath(os.path.expanduser("~"))
HOME_RAW = os.path.normpath(os.path.expanduser("~"))

# Narrow set of home credential files/directories agents must not read or modify
PROTECTED_FILES = {
    os.path.join(base, rel)
    for base in (HOME, HOME_RAW)
    for rel in (
        os.path.join(".config", "rclone", "rclone.conf"),
        os.path.join(".pi", "agent", "auth.json"),
        os.path.join(".pi", "agent", "mcp-auth.json"),
        ".termux_authinfo",
    )
}
PROTECTED_DIRS = {os.path.join(base, ".ssh") for base in (HOME, HOME_RAW)}
# Parent directories whose secret files would be scanned by recursive hidden grep
PROTECTED_GREP_DIRS = {os.path.dirname(p) for p in PROTECTED_FILES} - {HOME, HOME_RAW}

# Patterns catching shell access to protected secrets even via cd/relative paths or rclone dump
SECRET_CMD_PATTERNS = (
    r"\brclone\.conf\b",
    r"\.pi/agent/(?:mcp-)?auth\.json\b",
    r"\.termux_authinfo\b",
    r"(?:^|[\s/\"'~=:,<>(])\.ssh(?:/|$|[\s\"'&;|)])",
    r"\brclone\b[^;&|\n]*\bconfig\s+(?:show|dump)\b",
)

FILE_TOOLS = {"read_file", "write_file", "edit_file", "read", "write", "edit", "grep", "find", "ls"}
DIR_DEFAULT_TOOLS = {"grep", "find", "ls"}
SECRET_DENY = {
    "decision": "deny",
    "reason": "Access to protected local secret/credential files is prohibited.",
}


def is_protected_path(candidate: str, tool_name: str = "") -> bool:
    if candidate in PROTECTED_FILES:
        return True
    if any(candidate == d or candidate.startswith(d + os.sep) for d in PROTECTED_DIRS):
        return True
    if tool_name == "grep" and candidate in PROTECTED_GREP_DIRS:
        return True
    return False


def check_path(raw_path: str, cwd: str | None = None, tool_name: str = "") -> dict:
    if not raw_path:
        if tool_name in DIR_DEFAULT_TOOLS:
            raw_path = "."
        else:
            return {"decision": "allow"}

    if raw_path.startswith("file://"):
        raw_path = unquote(urlparse(raw_path).path)

    expanded = os.path.expanduser(raw_path)
    if not os.path.isabs(expanded):
        base = os.path.expanduser(cwd) if cwd else os.getcwd()
        expanded = os.path.join(base, expanded)

    # Check both normalized path (for nonexistent targets) and realpath (for symlinks)
    for candidate in (os.path.normpath(expanded), os.path.realpath(expanded)):
        if is_protected_path(candidate, tool_name):
            return SECRET_DENY

    return {"decision": "allow"}


def extract_path_candidates(cmd: str) -> list[str]:
    try:
        # punctuation_chars splits unspaced operators (;, |, &, <, >, (, )) off path tokens
        lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        tokens = list(lex)
    except ValueError:
        tokens = re.findall(r"[^\s;&|<>()\"']+", cmd)

    candidates = []
    for tok in tokens:
        if not tok or re.fullmatch(r"[();<>|&]+", tok):
            continue
        # Check both raw tokens and key=val values (--config=path, if=path)
        parts = [tok.split("=", 1)[1]] if "=" in tok else [tok]
        if "=" in tok and not tok.startswith("-"):
            parts.insert(0, tok)
        for part in parts:
            if not part or part.startswith("-"):
                continue
            candidates.append(part.replace("$HOME", HOME).replace("${HOME}", HOME))
    return candidates


def check_command(cmd: str, cwd: str | None = None) -> dict:
    if not cmd:
        return {"decision": "allow"}

    # Block catastrophic wipes (root, home, and naked wildcards)
    wipe_pattern = r"\brm\s+-[^\s]*r[^\s]*\s+(?:/|/\*|~|~/|~/\*|\$HOME|\$HOME/|\$HOME/\*|\*|\.\*)(?:\s|$)"
    if re.search(wipe_pattern, cmd):
        return {
            "decision": "deny",
            "reason": "Destructive deletion of root, home, or naked wildcards is prohibited.",
        }

    # Block direct or indirect access to protected local secret files (and commands run inside ~/.ssh)
    if cwd and check_path(".", cwd).get("decision") != "allow":
        return SECRET_DENY
    for pat in SECRET_CMD_PATTERNS:
        if re.search(pat, cmd):
            return SECRET_DENY
    for candidate in extract_path_candidates(cmd):
        verdict = check_path(candidate, cwd)
        if verdict.get("decision") != "allow":
            return verdict

    # Enforce Jujutsu over Git (allow git submodule commands)
    for match in re.finditer(r"(?:^|[;&|]\s*)git(?:\s+(.*?))?(?=[;&|]|$)", cmd):
        args_str = (match.group(1) or "").strip()
        if not re.search(r"^submodule\b", args_str):
            return {
                "decision": "deny",
                "reason": "Prefer using Jujutsu (jj) for all version control.",
            }

    return {"decision": "allow"}


def main():
    try:
        # Deny if invoked with empty input
        raw_input = sys.stdin.read().strip()
        if not raw_input:
            print(json.dumps({
                "decision": "deny",
                "reason": "Command validator error: Received empty payload on stdin.",
            }))
            return

        payload = json.loads(raw_input)
        cwd = payload.get("cwd")
        tool_call = payload.get("toolCall", {})
        tool_name = tool_call.get("name", "")
        args = tool_call.get("args", {}) or {}

        if tool_name == "run_command":
            cmd = args.get("CommandLine", "")
            print(json.dumps(check_command(cmd, cwd)))
            return

        if tool_name in FILE_TOOLS:
            path = args.get("Path") or args.get("path") or ""
            print(json.dumps(check_path(path, cwd, tool_name)))
            return

        print(json.dumps({"decision": "allow"}))

    except Exception as exc:
        # Convert exceptions into a structured denial
        print(json.dumps({
            "decision": "deny",
            "reason": f"Command validator error: {exc}",
        }))


if __name__ == "__main__":
    main()
