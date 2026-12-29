# Shared Maintainer Skills

If the [shared Crabbox maintainer skill](https://github.com/openclaw/agent-skills/tree/main/skills/crabbox)
is missing, install it before running Crabbox proof. In your retained
`openclaw/agent-skills` checkout, choose the command based on the installer file.

- If `scripts/install-skills.cjs` exists, run `node scripts/install-skills.cjs crabbox`.
  The v0.10.0 release includes this installer.
- If that file is absent and `scripts/install-skills` is the standalone Python
  installer, run `python3 scripts/install-skills crabbox` (`python` on Windows).
  The v0.9.1 release includes this installer.
- If neither installer is available in an unpinned checkout, update it or use
  a fresh checkout. For pinned source, see the
  [pinned-source installation instructions](https://github.com/openclaw/agent-skills/blob/main/docs/RELEASING.md#installing-a-pinned-source).

Add `--mode copy` when symlinks are unavailable on your platform.
Existing skill destinations are skipped; review them before explicit replacement.

Read the complete installed `~/.agents/skills/crabbox/SKILL.md` and its required
references before use. Honor an alternate installation location configured by
the operator. If the skill is missing, report that prerequisite.

Repository test, platform, live-access, and approval rules still apply. Installing
a skill grants no credentials or authority to run remote or live operations.
Follow the [source comment rules](../../AGENTS.md#source-comments) for repository-owned tooling.
Keep shared workflow changes in the catalog, rather than copying them here.

Installation guidance follows [agent-skills#416](https://github.com/openclaw/agent-skills/pull/416).
