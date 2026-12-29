import { spawnSync } from "node:child_process";
import { realpathSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { type ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Resolve through symlinks so the shared Python validator is found from ~/.pi/agent/extensions/
const EXTENSION_DIR = dirname(realpathSync(fileURLToPath(import.meta.url)));
const VALIDATOR_SCRIPT = resolve(EXTENSION_DIR, "../../agents/scripts/command-validator.py");

const SHELL_TOOLS = new Set(["bash", "powershell"]);
const FILE_TOOLS = new Set(["read", "write", "edit", "grep", "find", "ls"]);

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", (event, ctx) => {
    let payload: string;

    if (SHELL_TOOLS.has(event.toolName)) {
      const cmd = (event.input as { command?: string }).command ?? "";
      payload = JSON.stringify({
        cwd: ctx.cwd,
        toolCall: { name: "run_command", args: { CommandLine: cmd } },
      });
    } else if (FILE_TOOLS.has(event.toolName)) {
      const path = (event.input as { path?: string }).path ?? "";
      payload = JSON.stringify({
        cwd: ctx.cwd,
        toolCall: { name: event.toolName, args: { Path: path } },
      });
    } else {
      return;
    }

    const result = spawnSync("python3", [VALIDATOR_SCRIPT], {
      input: payload,
      encoding: "utf8",
      timeout: 5000,
    });

    // Fail closed if the validator cannot run or returns invalid output
    if (result.error || result.status !== 0) {
      const exitDetail = result.signal ? `signal ${result.signal}` : `exit ${result.status}`;
      const detail = result.error?.message ?? (result.stderr?.trim() || exitDetail);
      return { block: true, reason: `Command validator failed: ${detail}` };
    }

    try {
      const verdict = JSON.parse(result.stdout.trim()) as { decision?: string; reason?: string };
      if (verdict.decision !== "allow") {
        return {
          block: true,
          reason: verdict.reason || "Blocked by command validator.",
        };
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      return { block: true, reason: `Command validator returned invalid JSON: ${msg}` };
    }
  });
}
