## Communication
- Speak highly concisely
- Do not use markdown tables
- Do not generate diagrams

## Design
- Favor simple solutions over complex ones
- Push back against over-engineering

## Code
- Write intuitive code with concise inline comments

## Version Control
- Use `jj` for version control
- If no remote exists when pushing, ask whether to create a private repo named after the folder

## Coding Workflow
- Global backlog lives in `~/sync/todo.md` as flat bullets (`- <Project>: <summary, key files, proposed approach>`); remove an item once committed and pushed
- When asked to "backlog" / "add to todo" / "save for later", append a self-contained bullet to `~/sync/todo.md` instead of implementing it
- Present the next backlog item and its design decisions that need input, or suggest what to work on next if there is no backlog
- Use a subagent to prototype or benchmark in scratch space when tradeoffs are uncertain
- Recommend whether to run a fuzz subagent before review, and wait for user approval before editing code
- After implementing, run tests, run any approved fuzz subagent, and always run a fresh read-only review subagent for simplicity and correctness
- Apply review fixes and re-verify tests
- Automatically commit and push with a single-line imperative message under 15 words, then repeat the workflow

## Subagents
- While a subagent is running, use a timer to give the user a status update on what it's doing every 5 minutes
