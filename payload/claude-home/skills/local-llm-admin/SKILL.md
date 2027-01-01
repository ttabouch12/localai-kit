---
name: local-llm-admin
description: Use when the user asks about the local model itself - speed, memory, restarting, switching models, images, or errors from the model server (PolyStrata or llama-server).
---

# Local LLM admin

All tools (Pi, OpenCode, OpenWork, claude-local, Telegram, the Claude bridge) talk to the gate at `http://127.0.0.1:8089`. The gate starts, switches and stops the model server on port 8090 by itself and stops it after 30 idle minutes.

| Profile | Model | Engine | Use |
|---|---|---|---|
| __MODEL_ID__ (default) | __MODEL_NAME__ | llama.cpp, or PolyStrata for Qwen4 on NVIDIA cards | everything |
| model name `npu` | Qwen3 4B on the Intel NPU | OpenVINO (`bin\npu.ps1`) | small side jobs, starts on demand |

Important: you run on this server. Stopping or switching it ends your current reply. Tell the user to run these commands from a separate terminal.

## Commands (user runs)
- `llm-status`: gate, loaded model, RAM, VRAM
- `llm-use`: list profiles; `llm-use <profile>`: change the default for every tool
- `llm-stop`: stop the model server (it starts again on the next request)
- To tune or compare models again: open LocalAI Kit and choose "Test and compare models only"

## Files
- Active profile: `__ROOT__\config\llm.json`; profiles: `__ROOT__\config\profiles\`
- Test results of this PC: `__ROOT__\results\summary.json`; PolyStrata settings, if used: `__ROOT__\config\polystrata-qwen4.json`
- Logs: `__ROOT__\logs\llm-gate.log`, `polystrata.log`, `llama-server.log`

## Troubleshooting
- Model does not start: read `polystrata.log`.
- Slow: use AC power and "Best performance" mode; close Docker, WSL builds and browsers. The model needs about __MODEL_RAM__ GB of RAM and VRAM together.
- Gate down: `Start-ScheduledTask 'LocalAI Gate'`.
- Speed reference: see `results\summary.json`. Much slower means too little free memory.
- Poor answers: check that the profile still has its `requestForce` settings (thinking mode found by the tests).
- Reinstall PolyStrata only from its pinned release tag (`setup-polystrata.ps1` in localai-kit): newer source code pulls in Visual Studio Build Tools.
