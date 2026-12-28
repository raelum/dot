import { homedir } from "node:os";
import { isAbsolute, relative } from "node:path";
import type { ExtensionAPI, Theme, ToolRenderContext } from "@earendil-works/pi-coding-agent";
import { Box, type Component, Container, Text, TruncatedText } from "@earendil-works/pi-tui";

type RowState = {
  expandedCallComponent?: Component;
  expandedResultComponent?: Component;
  interval?: ReturnType<typeof setInterval>;
};

type TextBlock = { type: string; text?: string };

// Strip ANSI CSI/OSC escapes and collapse control chars/newlines for safe single-line display
const ANSI_ESCAPE_RE = /\x1b(?:\][^\x07\x1b]*(?:\x07|\x1b\\)|\[[0-9;?]*[ -/]*[@-~])/g;
const CONTROL_WS_RE = /[\r\n\t\x00-\x1f\x7f]+/g;

function sanitizeInline(text: string): string {
  return text.slice(0, 512).replace(ANSI_ESCAPE_RE, "").replace(CONTROL_WS_RE, " ").trim();
}

function str(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const cleaned = sanitizeInline(value);
  return cleaned.length > 0 ? cleaned : undefined;
}

function shortPath(rawPath: string, cwd?: string): string {
  if (isAbsolute(rawPath)) {
    if (cwd) {
      const rel = relative(cwd, rawPath);
      if (rel === "") return ".";
      if (rel !== ".." && !rel.startsWith("../") && !isAbsolute(rel)) return rel;
    }
    const home = homedir();
    if (rawPath === home) return "~";
    if (rawPath.startsWith(`${home}/`)) return `~/${rawPath.slice(home.length + 1)}`;
  }
  return rawPath;
}

function formatTarget(toolName: string, args: unknown, cwd?: string): string {
  if (!args || typeof args !== "object") return "";
  const input = args as Record<string, unknown>;

  if (toolName === "bash" || toolName === "powershell") {
    return str(input.command) ?? "";
  }
  if (toolName === "read" || toolName === "write" || toolName === "edit") {
    const path = str(input.path) ?? str(input.file_path);
    return path ? shortPath(path, cwd) : "";
  }
  if (toolName === "grep" || toolName === "find") {
    const pattern = str(input.pattern);
    const path = str(input.path);
    if (pattern && path) return `${pattern} in ${shortPath(path, cwd)}`;
    return pattern ?? (path ? shortPath(path, cwd) : "");
  }
  if (toolName === "ls") {
    return shortPath(str(input.path) ?? ".", cwd);
  }

  // Fallback for MCP/custom tools: show first non-empty string argument
  for (const value of Object.values(input)) {
    const text = str(value);
    if (text) return text;
  }
  return "";
}

function extractText(content: unknown): string {
  if (!Array.isArray(content)) return "";
  return (content as TextBlock[])
    .filter((block) => block?.type === "text" && typeof block.text === "string")
    .map((block) => block.text ?? "")
    .join("\n");
}

function firstNonEmptyLine(text: string): string {
  for (const line of text.split(/\r?\n/)) {
    const cleaned = sanitizeInline(line);
    if (cleaned) return cleaned;
  }
  return "";
}

function bgFor(context: ToolRenderContext, theme: Theme): (text: string) => string {
  const color = context.isPartial ? "toolPendingBg" : context.isError ? "toolErrorBg" : "toolSuccessBg";
  // Re-apply background after inner SGR resets (e.g. TruncatedText ellipsis)
  const bgAnsi = typeof theme.getBgAnsi === "function" ? theme.getBgAnsi(color) : "";
  return (text) => theme.bg(color, bgAnsi ? text.replaceAll("\x1b[0m", `\x1b[0m${bgAnsi}`) : text);
}

function wrapInBox(child: Component, context: ToolRenderContext, theme: Theme): Box {
  const box = new Box(context.outputPad ?? 1, 0, bgFor(context, theme));
  box.addChild(child);
  return box;
}

function formatExpandedCallFallback(toolName: string, args: unknown, theme: Theme): string {
  const title = theme.fg("toolTitle", theme.bold(toolName));
  if (args === undefined || args === null) return title;
  if (typeof args === "object" && Object.keys(args as Record<string, unknown>).length === 0) return title;
  try {
    return `${title} ${theme.fg("muted", JSON.stringify(args))}`;
  } catch {
    return `${title} ${theme.fg("muted", String(args))}`;
  }
}

function isBox(comp: Component): boolean {
  return comp instanceof Box || comp?.constructor?.name === "Box";
}

export default function (pi: ExtensionAPI) {
  pi.registerToolRenderer((toolName, next) => {
    // Preserve pi-subagents' own compact live-progress renderer
    if (toolName === "subagent" || toolName.startsWith("subagent_")) return next();
    const base = next();
    const baseSelfShell = base?.renderShell === "self" || toolName === "edit";

    return {
      renderShell: "self",

      renderCall(args, theme, context) {
        const state = context.state as RowState;

        if (context.expanded) {
          if (base?.renderCall) {
            // Avoid triggering edit's live-file diff preview after the file has already changed
            const argsComplete = toolName === "edit" && !context.isPartial ? false : context.argsComplete;
            const comp = base.renderCall(args, theme, {
              ...context,
              argsComplete,
              lastComponent: state.expandedCallComponent,
            });
            state.expandedCallComponent = comp;
            return baseSelfShell || isBox(comp) ? comp : wrapInBox(comp, context, theme);
          }
          return wrapInBox(new Text(formatExpandedCallFallback(toolName, args, theme), 0, 0), context, theme);
        }

        const icon = context.isPartial
          ? theme.fg("muted", "…")
          : context.isError
            ? theme.fg("error", "✗")
            : theme.fg("success", "✓");
        const target = formatTarget(toolName, args, context.cwd);
        const label = theme.fg("toolTitle", theme.bold(toolName));
        const suffix = target ? ` ${theme.fg("muted", target)}` : "";
        return wrapInBox(new TruncatedText(`${icon} ${label}${suffix}`, 0, 0), context, theme);
      },

      renderResult(result, options, theme, context) {
        const state = context.state as RowState;

        if (options.expanded) {
          if (base?.renderResult) {
            const comp = base.renderResult(result, options, theme, {
              ...context,
              lastComponent: state.expandedResultComponent,
            });
            state.expandedResultComponent = comp;
            return baseSelfShell || isBox(comp) ? comp : wrapInBox(comp, context, theme);
          }
          const output = extractText(result.content);
          if (!output) return new Container();
          return wrapInBox(new Text(theme.fg("toolOutput", output), 0, 0), context, theme);
        }

        // Stop any running timer started while expanded (restarts if re-expanded while partial)
        if (state.interval) {
          clearInterval(state.interval);
          state.interval = undefined;
        }

        // Keep collapsed view to one line; only surface a 1-line error preview on failure
        const hasError = context.isError || Boolean((result.details as { error?: unknown } | undefined)?.error);
        if (hasError) {
          const errLine = firstNonEmptyLine(extractText(result.content));
          if (errLine) {
            return wrapInBox(new TruncatedText(theme.fg("error", `  ${errLine}`), 0, 0), context, theme);
          }
        }
        return new Container();
      },
    };
  });
}
