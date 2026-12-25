## Communication
- Speak highly concisely
- Do not use markdown tables
- Do not generate diagrams

## Design
- Favor simple solutions over complex ones
- Push back against over-engineering

## Code
- Write intuitive code with concise inline comments

## Coding Workflow
- Work one small, atomic commit at a time, presenting the next backlog item and its design decisions or asking what to work on next if there is no backlog
- Use a subagent to prototype or benchmark in scratch space when tradeoffs are uncertain
- Recommend whether to run a fuzz subagent before review, and wait for user approval before editing code
- After implementing, run tests, run any approved fuzz subagent, and always run a fresh read-only review subagent for simplicity and correctness
- Apply review fixes and re-verify tests, then commit and push approved work

## Version Control
- Never run mutating `jj` commands unless the work is approved or explicitly requested
- Write single-line imperative commit messages under 15 words

## Subagents
- While a subagent is running, use a timer to give the user a status update on what it's doing every 5 minutes
