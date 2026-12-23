# Pattern: turn on the Dependency Graph for the dependency review check

## Status

- State: Active
- Supersedes: None
- Superseded by: None

"Active" means this pattern is current. It does not mean the Dependency Graph is already on for your repository.

## What this records

The `dependency-review` GitHub Actions job (in `.github/workflows/security.yml`) needs the GitHub Dependency Graph to be on for the repository. Public repositories get this at no cost, with no GitHub Advanced Security licence.

## How to turn it on

Turn on vulnerability alerts with the GitHub REST (web) API. This also turns on the Dependency Graph. Replace `OWNER/REPOSITORY` with your repository:

`gh api -X PUT "/repos/OWNER/REPOSITORY/vulnerability-alerts"`

A successful call returns status 204.

## Why this matters

The `actions/dependency-review-action` reads the Dependency Graph to compare dependencies between the base and head commits of a pull request. If the graph is off, the job fails with a message that the feature is not enabled. Once it is on, GitHub builds the graph from `package-lock.json` and similar lock files.

## When to do it

For a new public repository, do this when you create it. That avoids a failing `dependency-review` job on the first pull request.
