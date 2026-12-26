---
name: local-llm-admin
description: Use when the user asks about the local model itself - speed, memory, restarting, switching models, images, or errors from the model server (PolyStrata or llama-server).
---

# Local LLM admin

All tools (Pi, OpenCode, OpenWork, claude-local, Telegram, the Claude bridge) talk to the gate at `http://127.0.0.1:8089`. The gate starts, switches and stops the model server on port 8090 by itself and stops it after 30 idle minutes.

| Profile | Model | Engine | Use |
|---|---|---|---|
| `qwen4` (default) | Qwen4 35B-A3B, 64K context, text only | PolyStrata | everything |
| `qwen36max` | Qwen3.6 35B-A3B, 128K context, images | llama.cpp | images (automatic), very long inputs, fallback |

Important: you run on this server. Stopping or switching it ends your current reply. Tell the user to run these commands from a separate terminal.

## Commands (user runs)
- `llm-status`: gate, loaded model, RAM, VRAM
- `llm-use`: list profiles; `llm-use qwen36max` or `llm-use qwen4`: change the default for every tool
- `llm-stop`: stop the model server (it starts again on the next request)
- `tune-llm`: llama.cpp profiles only

## Files
- Active profile: `C:\LocalAI\config\llm.json`; profiles: `C:\LocalAI\config\profiles\`
- PolyStrata settings: `C:\LocalAI\config\polystrata-qwen4.json` (context, `--kv q8_0`, `--threads`, `--vram-reserve-mib`)
- Logs: `C:\LocalAI\logs\llm-gate.log`, `polystrata.log`, `llama-server.log`

## Troubleshooting
- Model does not start: read `polystrata.log`. Fallback: `llm-use qwen36max`.
- Slow: use AC power and "Best performance" mode; close Docker, WSL builds and browsers. Qwen4 needs about 12.5 GB of RAM and 6.5 GB of VRAM.
- Gate down: `Start-ScheduledTask 'LocalAI Gate'`.
- Speed reference: Qwen4 46 tok/s writing, 900 tok/s reading; Qwen3.6 on llama.cpp 28 and 670.
- Reinstall PolyStrata only from its pinned release tag (`setup-polystrata.ps1` in localai-kit): newer source code pulls in Visual Studio Build Tools.
