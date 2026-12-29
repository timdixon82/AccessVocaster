# Brief: 2026-12-29-workflow-updates

## Summary

Copy the 1.17.0 template versions of four workflows into the project. The main change makes CodeQL build jobs run with a read-only token.

- Status: `active`
- Branch: `chore/workflow-updates-1.17.0`
- Blockers: Depends on pull request 23 (template sync).

## Requirements

The team templates in `templates/.github/workflows/` of the team repository.

## Routing plan

Tier 2 (workflow permissions). Tim chose a reduced chain (Q3, option A): Sonja copies the files, Jed reviews, automated checks run.

## Out of scope

- Other workflow files.
- Application code.

## Risk and rollback

Risk: code scanning stops uploading results, or a required check changes.

Rollback: revert the merge commit through a new pull request.

## Definition of done

- [ ] The four workflows match the template.
- [ ] All pull request checks pass.
- [ ] After merge, all four CodeQL jobs succeed and new analyses appear (CodeQL does not run on pull requests).
- [ ] Jed returns pass.
- [ ] `.claude/workflow-review.md` records the decisions.

## Approved GitHub actions

- [x] Create a branch
- [x] Commit to a branch
- [x] Push a branch other than the main branch
- [x] Open a pull request
- [x] Comment on a pull request or an issue
- [x] Create an issue
