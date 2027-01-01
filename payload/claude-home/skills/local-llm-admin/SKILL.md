---
name: local-llm-admin
description: Use when the user asks about the local model itself - speed, memory, restarting, switching models, images, or errors from the model server (PolyStrata or llama-server).
---

# Local LLM admin

All tools (Pi, OpenCode, OpenWork, claude-local, Telegram, the Claude bridge) talk to the gate at `http://127.0.0.1:8089`. The gate starts, switches and stops the model server on port 8090 by itself and stops it after 30 idle minutes.

| Profile | Model | Engine | Use |
|---|---|---|---|
| `qwen4` (default) | Qwen4 35B-A3B, 128K context, images, thinking on | PolyStrata | everything |
| model name `npu` | Qwen3 4B on the Intel NPU | OpenVINO (`bin\npu.ps1`) | small side jobs, starts on demand |
| `qwen36max` (if installed) | Qwen3.6 35B-A3B | llama.cpp | fallback only |

Important: you run on this server. Stopping or switching it ends your current reply. Tell the user to run these commands from a separate terminal.

## Commands (user runs)
- `llm-status`: gate, loaded model, RAM, VRAM
- `llm-use`: list profiles; `llm-use <profile>`: change the default for every tool
- `llm-stop`: stop the model server (it starts again on the next request)
- `tune-llm`: llama.cpp profiles only

## Files
- Active profile: `C:\LocalAI\config\llm.json`; profiles: `C:\LocalAI\config\profiles\`
- PolyStrata settings: `C:\LocalAI\config\polystrata-qwen4.json` (context, `--kv q8_0`, `--threads`, `--vram-reserve-mib`)
- Logs: `C:\LocalAI\logs\llm-gate.log`, `polystrata.log`, `llama-server.log`

## Troubleshooting
- Model does not start: read `polystrata.log`.
- Slow: use AC power and "Best performance" mode; close Docker, WSL builds and browsers. Qwen4 needs about 12.5 GB of RAM and 6.5 GB of VRAM.
- Gate down: `Start-ScheduledTask 'LocalAI Gate'`.
- Speed reference: 40-60 tok/s writing, 900 tok/s reading. About 20 tok/s means too little free RAM.
- Poor answers: check that the profile `qwen4.json` still has `requestForce` with `reasoning_effort` high and temperature 0.6. Test with `bin\quality-bench.js`.
- Reinstall PolyStrata only from its pinned release tag (`setup-polystrata.ps1` in localai-kit): newer source code pulls in Visual Studio Build Tools.
