# Vendored skill: council

| | |
| --- | --- |
| Upstream | https://github.com/t3dotgg/tstack/tree/main/skills/council |
| Revision | `1a1d7b076a633d31a33b2f3b984b7f9a9351246d` (2026-12-05, "Separate fix proof from permanent CI tests to prevent test bloat") |
| Files | `SKILL.md`, git blob `16ca915a50160da9beaffd2184ac2b7e0929e5c6`, byte-identical to upstream |
| License | MIT, Copyright (c) 2026 Theo Browne. Copied verbatim to `LICENSE` (blob `eccbd9f1c676d8cbb191a5064c48118492b74125`) |
| Dependencies | none (the upstream README lists none for `council`) |
| Scope | project-local only. `.agents/skills/council` is discovered by Antigravity; `.claude/skills/council` is a symlink to it for Claude Code. No global agent configuration was changed |

Do not edit `SKILL.md` here. Repository-specific council settings (members, scoring, gates) live
in [AGENTS.md](../../../AGENTS.md#council-review). Where the two disagree, AGENTS.md wins, because the
upstream skill itself defers to member choices named in the user's instructions.

To update: fetch `skills/council/SKILL.md` at a new revision, check its diff, then update this
file with the new revision and blob hash.

```sh
gh api 'repos/t3dotgg/tstack/contents/skills/council/SKILL.md?ref=<rev>' --jq .sha   # expected blob
git hash-object .agents/skills/council/SKILL.md                                      # local blob
```
