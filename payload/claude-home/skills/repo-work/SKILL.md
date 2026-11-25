---
name: repo-work
description: Use for coding work in git repositories - cloning, exploring a codebase, making changes, running tests/builds, committing, branches and GitHub (gh) tasks like PRs and issues.
---

# Repository work

## Clone and orient
1. `git clone <url> __ROOT__\workspace\<name>` (or where the user says), then cd there.
2. Orient cheaply: `git log --oneline -10`, list top-level files, read README and the build file (package.json, pyproject.toml, *.csproj, go.mod, Cargo.toml, build.gradle).
3. Find code with Grep/Glob, not by reading whole folders.
4. If a CLAUDE.md or AGENTS.md exists in the repo, follow it.

## Change loop
1. Create a branch: `git switch -c <short-topic>`.
2. Reproduce first (failing test or command).
3. Smallest edit that fixes it. Read the file before editing.
4. Run tests/lint/build. Fix until green. Show the user `git diff --stat`.
5. Commit with a clear message only when the user asked: `git add -A; git commit -m "<what and why>"`.
6. Push / open PRs only when asked: `gh pr create --fill`.

## Examples

User: clone https://github.com/octocat/Hello-World and tell me what it is
```
git clone https://github.com/octocat/Hello-World __ROOT__\workspace\Hello-World
git -C __ROOT__\workspace\Hello-World log --oneline -5
```
Read README. Reply in 2-3 lines.

User: fix the failing test in my project
```
npm test 2>&1 | Select-Object -Last 40        (or pytest -x -q)
```
Read the failing file and test. Smallest fix. Re-run tests. Show `git diff --stat`.

## Environments
- Node: `npm ci` or `npm install`; Python: `python -m venv .venv; .\.venv\Scripts\Activate.ps1; pip install -r requirements.txt`.
- If the toolchain is missing, suggest a winget id or a Docker image (see docker-ops) instead of installing silently.

## Big repos
Context is limited. Work on one module at a time. Write findings to `NOTES.md` in the workspace so they survive compaction.

## Confirm in chat first
`git push --force`, rewriting published history, `git reset --hard` with uncommitted user work. Never commit secrets.
