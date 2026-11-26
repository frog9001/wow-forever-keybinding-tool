# Kaeru Repository Organization

## Before Working

- Read `README.md`, the relevant section index, and all applicable `AGENTS.md` files.
- Use paths relative to the current checkout. Use English, lowercase `kebab-case` names for files and directories.
- Continue polling every command that returns an active session with `write_stdin` and empty input until it finishes.

## Subagent Orchestration

- The primary model (for example Sonnet) acts as an orchestrator: it keeps planning, decisions, continuity judgment, and the final integration of every edit.
- Where the harness allows choosing a model per subagent, delegate bounded, mechanical, or parallelizable subtasks (searching across files, bulk reads, link checks, first drafts, index updates) to subagents running on lower-tier models (for example Haiku). Give each a narrow brief with explicit scope and the files to read.
- Use a higher-tier model (for example Fable) only as an advisor or reviewer: check the approach before substantive work, review the result before declaring it done, and consult it on continuity conflicts. Do not hand the advisor bulk execution.
- If the orchestrator already runs on the most capable model available, do not invoke an advisor or reviewer on that same model: it only forwards the transcript to itself and adds no independent judgment. Use the advisor role only when a stronger tier actually exists.
- Verify subagent output before integrating it; its mistakes arrive in the same confident tone as its findings.
- Model names above are examples of tiers, not fixed assignments; keep the roles (orchestrator, worker, advisor) when models change.

## Language

- English.

## Placement

- `addons/`: ui interface addons
- `tools/`: standalone tools not directly linked with the ui interface

## Keeping the Tree Organized

- Create subfolders only when absolutely inevitable.
