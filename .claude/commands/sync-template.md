---
description: Sync CORE sections from the agent team template
allowed-tools: Read, Edit, Bash, Agent
---

Update this project's agent files with the latest CORE sections from the template repository.

1. Before syncing, check for an open pull request from any branch starting `chore/template-sync`. If there is one, stop: ask Tim to merge or close it first. Otherwise create a new branch named `chore/template-sync-v<version>-<YYYYMMDD-HHMMSS>`. Never reuse an old sync branch, because updating it can need a forced push, which the deny-list forbids. Tim tidies merged branches himself.
2. Run the team repository's copy of the sync script against this project, never this project's own copy of `scripts/sync-from-template.sh`: `bash "<master path>/scripts/sync-from-template.sh" "<master path>" "<this project's path>"`. A project's older copy has no check for the ci-tools folder move and could copy workflows that point at folders the project does not have. For the whole fleet, use `scripts/sync-all-projects.sh` from the team repository. If the master copy does not exist, tell Tim and stop.
3. The sync replaces only the content between the `<!-- BEGIN CORE -->` and `<!-- END CORE -->` markers in each agent file. It never touches the PROJECT OVERLAY section, so project-specific customisations are safe.
4. Show Tim a clear summary of what changed in each agent file. Also show Tim every line the script printed starting `KEPT:`. Each one names a workflow file left as the project's own version, so template changes to it, including security fixes, were not applied. Each is also listed in `.claude/workflow-review.md`. Commit that file with the sync, compare each listed file with the template, and recommend to Tim whether to copy changes in (see "On launch" in `sonja.md`). Also show Tim every `HISTORY WARNING:` line, every `PIN KEPT:` line and any `PINS HELD:` line. For a pin line, the project keeps a newer version of that action than the template.
5. Open a pull request from the new branch. Opening a pull request is a GitHub action: pre-approve it in the brief, or get Tim's approval at the time.
