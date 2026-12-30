# Shared Maintainer Skills

Install the shared [Crabbox maintainer skill](https://github.com/openclaw/crabbox/tree/6b3bbea1b6b999e440c5f945280e2a58841602f9/skills/crabbox) before running Crabbox proof. Use a GitHub CLI with `gh skill` support.

Before installing, move any existing `crabbox` directory or symlink entry
outside skill discovery and preserve any symlink target. Install into the empty
destination. If the operator configured a different skill directory, pass it to
`--dir`.

```sh
gh skill install openclaw/crabbox skills/crabbox --pin 6b3bbea1b6b999e440c5f945280e2a58841602f9 --dir "$HOME/.agents/skills"
```

Read the complete installed `~/.agents/skills/crabbox/SKILL.md` and its required
references before use. Honor an alternate installation location configured by
the operator. If the skill is missing, report that prerequisite.

Repository test, platform, live-access, and approval rules still apply. Installing
a skill grants no credentials or authority to run remote or live operations.
Follow the [source comment rules](../../AGENTS.md#source-comments) for repository-owned tooling.
Keep shared Crabbox workflow changes in `openclaw/crabbox`.
