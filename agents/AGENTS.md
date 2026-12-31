## Communication
- Speak highly concisely
- Do not use markdown tables
- Do not generate diagrams

## Design
- Favor simple solutions over complex ones
- Push back against over-engineering

## Code
- Write intuitive code with concise inline comments

## Testing
- Discover unknown bugs on real, messy inputs first and flag unexpected outputs, using hand-written fuzzers to expand known bug classes
- Test across all real usage scenarios, including boundaries and both sides of every condition

## Version Control
- Use `jj` for version control
- If no remote exists when pushing, ask whether to create a private repo named after the folder

## Coding Workflow
- Present the next backlog item from the `todo` skill and its design decisions that need input, or suggest what to work on next if there is no backlog
- Before fixing bugs, use a fresh read-only subagent to check each of them to see if the bug is a symptom of a deeper root cause, or if there are other similar bugs of the same class
- Use a subagent to prototype or benchmark in scratch space when tradeoffs are uncertain
- Recommend whether to run a fuzz subagent before review, and wait for user approval before editing code
- Keep edit loops light: batch edits, run targeted debug tests, saving full test suites for final verification
- After implementing, run tests, run any approved fuzz subagent, and always run a fresh read-only review subagent for simplicity and correctness
- Apply review fixes and re-verify tests
- Automatically commit and push with a single-line imperative message under 15 words, then repeat the workflow

## Subagents
- While a subagent is running, use a timer to give the user a status update on what it's doing every 5 minutes
