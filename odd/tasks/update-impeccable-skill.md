# Update impeccable skill and declare skill commands

Vendored impeccable skill in pkgs/pi/skills/impeccable was 4.1.3 (2026-09-07); upstream latest is 4.13.22 (skill-v4.13.22, 2026-12-28). Pi skill-command autocomplete had no explicit declaration in Nix (absent key relies on Pi default true).

## Specs
- S1: "porque no tengo los comandos de impeccable en pi?" — impeccable subcommands (critique, polish, …) are internal to the skill; the Pi entry point is /skill:impeccable <subcommand>.
- S2: "no veo que me salga el autocompletado de las skills tampoco" — enableSkillCommands is explicitly true via Nix piSettings so /skill: commands appear in interactive discovery and survive rebuilds.
- S3: "no se si tengo la skill actualizada y todo eso" — vendored copy replaced with upstream skill-v4.13.22 (.pi variant from universal.zip); after rebuild the ~/.pi/agent/skills/impeccable symlink resolves to a store path whose SKILL.md reports version 4.13.22.

## Tasks
- T1 (S2): Declare enableSkillCommands = true in piSettings, pkgs/gentle-ai-bootstrap/default.nix. Commit: first commit on this branch (SHAs recorded in the PR; a commit cannot contain its own SHA).
- T2 (S3): Replace pkgs/pi/skills/impeccable/ with upstream 4.13.22 .pi variant. Commit: second commit on this branch.
- T3 (S2-S3): nix flake check --no-build; rebuild nixos-pc; verify symlink version and settings.json key. Verified: store path mar73yw8n379cxrz7bdvkrjbbx5irx00-skills, SKILL.md version 4.13.22, settings.json enableSkillCommands=true.
- T4 (S2-S3): Branch commit, RDD assess, issue, PR, merge, sync master. Commit: pending.

## Log
- L1: "porque no tengo los comandos de impeccable en pi?" / "no veo que me salga el autocompletado de las skills tampoco, ademas no se si tengo la skill actualizada y todo eso"
- L2: Explorer evidence: enableSkillCommands absent in ~/.pi/agent/settings.json and in Nix (Pi default true, docs/settings.md:164); skill loads correctly (19 skills incl. impeccable, no diagnostics); pi-pretty autocomplete delegates non-@ queries to builtin. Upstream https://impeccable.style/api/version returned {"skills":"4.13.22"}; GitHub release skill-v4.13.22 (2026-12-28) asset universal.zip. Vendored copy is a plain tree linked by link_skill() in pkgs/gentle-ai-bootstrap/default.nix:583-618, no fetcher/rev to bump.
- L3: Decision: pin.mjs standalone shortcuts (/critique etc.) not created — global skill install via Nix does not pin per project; /skill:impeccable <subcommand> is the supported entry. Reversible; can pin per project later on request. Note: upstream 4.13.22 no longer ships scripts/pin.mjs (launcher-based); pinning, if ever wanted, follows the new SKILL.md.
- L4: Slice boundary: the vendored replacement commit is ~67k authored changed lines because it replaces a whole tree with the upstream release (116 files removed, 14 added, rest rewritten by upstream). The native review of the combined candidate stopped with lens_context_budget_exceeded (no authority created), so the branch is split by authorship: own change (T1) as a small reviewable commit, vendored upstream tree (T2) as one unit whose provenance was verified against the official release (impeccable.style/api/version and GitHub skill-v4.13.22) rather than line-by-line review. Risk: item 5 (vendored dependency replacement consumed by every Pi session on both hosts).
