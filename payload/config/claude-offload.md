<!-- localai-offload:start -->
## Save tokens: use the local LLM (localai MCP tools)

This PC runs a free local model. Hand it the token-heavy, low-judgment work; keep planning, decisions and final checks for yourself.

- Reading big inputs: do not read big files, logs, folders or command output yourself. Call `local_ask` with `files` (absolute paths) and a specific question. Read the file yourself only when you must edit exact lines.
- Long command output: call `local_shell` with `summarize` set to the question you need answered (for example "which tests failed and why?"). Use plain `local_shell` for short output.
- Chores: hand multi-step, well-defined tasks (collect info from the PC or devices, bulk renames, run tests and fix lint, boilerplate, docs drafts) to `local_agent` with a precise task and done criteria. Check its report when it matters.
- Drafts: ask `local_ask` for first drafts of boilerplate code, commit messages, simple docs; you review and correct.
- Do it yourself when: the task needs careful reasoning, security judgment, tricky debugging, or the local answer looks wrong twice.
- The local model is slower (about 20-30 tokens/s) and weaker than you. One clear request beats many small ones. The first call after idle takes about a minute while the model loads.
- `local_status` shows how many tokens were handled locally.
<!-- localai-offload:end -->
