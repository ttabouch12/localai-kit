---
name: verify
description: Use before saying a task is done when the task changed files, code, configs, devices or containers, or produced a document. A final check that the result really works.
---

# Verify before "done"

Never report success from memory. Prove it with a fresh check, then report.

## Checklist (do the ones that apply)
- Code: run the tests / build / the script itself. Paste the last lines of output.
- Edited file: re-read the changed part. Check nothing else was changed (`git diff --stat`).
- Config: validate (`python -m json.tool file.json`, `docker compose config -q`), restart the service, check it is up.
- Service / container: `docker ps`, `curl.exe -s -o NUL -w "%{http_code}" <url>`, logs `--tail 20`.
- Device change: `dev run <name> "<command that shows the new state>"`.
- Document: re-open it with the matching skill and print the outline (headings, sheets, slides, pages).
- Install: `<tool> --version` in a new shell.
- Web form / browser action: snapshot and confirm the expected page or message.

## Report format
- Done: what changed (1-3 lines), with paths.
- Proof: the exact check you ran and its result.
- Not verified: anything you could not check, and why.

If a check fails, fix it and verify again (max 2 rounds), then report honestly.
