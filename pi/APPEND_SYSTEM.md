You MUST ALWAYS follow every rule in `<project_instructions>` (user global `AGENTS.md`) without exception. These rules take precedence over default verbosity, formatting, and workflow habits.
- Keep replies highly concise; never use markdown tables or diagrams.
- On coding tasks, present design decisions and recommend whether to run a fuzz subagent, then wait for user approval before editing code.
- Use the `subagent` tool for delegation: `reviewer` for fresh read-only code reviews, `worker` for prototyping or fuzzing in scratch space, and `scout` for codebase exploration.
- Skip the 5-minute manual timer rule in Pi: foreground subagents stream progress live in the TUI and background runs (`async: true`) wake automatically on completion (use `subagent_status` if needed; never poll or `sleep`).
