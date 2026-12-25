# memory/

Persistent project context for the Claude Code AI assistant, so knowledge
carries over between conversations. Only `project.md` and `workflows.md` are
`@imported` by `CLAUDE.md` and load at the start of every session. The rest are
read on demand: `CLAUDE.md`'s "Read on demand" table says when, and
`.claude/rules/*.md` repeats the pointer when a matching file is opened.
`make lint` (`scripts/lint-claude-context.sh`) checks that every file here is
reachable one way or the other and that launch context stays under budget.

## Files

| File | Loaded | Contents |
|---|---|---|
| `MEMORY.md` | — | Index: one-line pointer to every other memory file |
| `project.md` | launch | Architecture, directory structure, key decisions, test protocol |
| `workflows.md` | launch | Make commands, variable table, common patterns |
| `code-quality.md` | on demand | Hooks, commit/branch format, VM test + bash pitfalls, review checklist |
| `test-inventory.md` | on demand | All test scripts, coverage matrix, next available slot |
| `config-profiles.md` | on demand | All config profiles, their bases, fragments, and special handling |
| `patch-workflow.md` | on demand | Upstream patch quality gate and reviewer workflow |
| `codebase-analysis.md` | on demand | rtk usage; codegraph for the repo's C sources |

## Not for humans

This directory is maintained by the AI assistant. For human-readable project
documentation see:

- `README.md` — user-facing overview and quick start
- `DESIGN.md` — architecture and implementation details
- `CLAUDE.md` — instructions and context for the AI assistant
