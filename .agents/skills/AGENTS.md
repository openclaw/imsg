# Shared Maintainer Skills

Install the shared [Crabbox maintainer skill](https://github.com/openclaw/crabbox/tree/6b3bbea1b6b999e440c5f945280e2a58841602f9/skills/crabbox) before running Crabbox proof.

For a new installation, follow the [Crabbox installation guide](https://github.com/openclaw/crabbox/blob/main/docs/integrations/agents.md).
Select the pinned owner commit listed above and an operator-owned skills
directory that resolves outside any shared catalog checkout, with no `crabbox`
entry. Keep an existing working `crabbox` skill in place until you can follow
the owner’s staged migration procedure.

Read the complete installed `~/.agents/skills/crabbox/SKILL.md` and its required
references before use. Honor an alternate installation location configured by
the operator. If the skill is missing, report that prerequisite.

Repository test, platform, live-access, and approval rules still apply. Installing
a skill grants no credentials or authority to run remote or live operations.
Follow the [source comment rules](../../AGENTS.md#source-comments) for repository-owned tooling.
Keep shared Crabbox workflow changes in `openclaw/crabbox`.
