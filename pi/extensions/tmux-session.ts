import { execFile } from "node:child_process";
import { type ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Record Pi's active session file on the tmux pane so tmux-resurrect can reopen it
export default function (pi: ExtensionAPI) {
  const paneId = process.env.TMUX_PANE;
  if (!paneId) return;

  const setPaneSession = (sessionFile?: string): Promise<void> =>
    new Promise((resolve) => {
      const args = sessionFile
        ? ["set-option", "-p", "-t", paneId, "@pi_session", sessionFile]
        : ["set-option", "-pu", "-t", paneId, "@pi_session"];
      execFile("tmux", args, { timeout: 2000 }, () => resolve());
    });

  pi.on("session_start", (_event, ctx) => {
    if (ctx.mode !== "tui") return;
    void setPaneSession(ctx.sessionManager.getSessionFile());
  });

  pi.on("session_shutdown", async (event, ctx) => {
    if (ctx.mode !== "tui") return;
    if (event.reason === "quit") {
      await setPaneSession(undefined);
    }
  });
}
