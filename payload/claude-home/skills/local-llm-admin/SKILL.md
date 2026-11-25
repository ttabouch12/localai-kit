---
name: local-llm-admin
description: Use when the user asks about the local model itself - speed, memory, restarting, tuning, switching quant or context size, enabling vision, or errors from llama-server.
---

# Local LLM admin

Config: `__ROOT__\config\llm.json`. Server: `__ROOT__\llama.cpp\llama-server.exe`. Logs: `__ROOT__\logs\llama-server.log`.

Important: you run on this server. Restarting it ends your current reply. Tell the user to run restart commands themselves from a separate terminal.

## Commands (user runs)
- `llm-status` - up/down, RAM, VRAM, settings
- `llm-start` / `llm-stop` / `llm-serve` (foreground with log)
- `tune-llm` - re-benchmark GPU/CPU split (5-10 min)
- `llm-start -Vision` - load image understanding (+0.9 GB VRAM)

## Knobs in llm.json
- `ncmoe`: layers whose experts stay in RAM. Lower = faster until VRAM is full. Tuned automatically.
- `threads`: CPU threads for generation (P-cores matter most).
- `ctx`: 131072 default. Claude Code needs at least 100000. Lower saves a little VRAM.
- `ubatch`: 2048. Higher = faster prompt processing, more VRAM.
- Model quant: re-run `setup.ps1 -Quant UD-Q4_K_XL` (better, +1.5 GB RAM) or `-Quant UD-IQ4_XS` (less RAM).

## Troubleshooting
- Slow: check `nvidia-smi` shows llama-server; laptop on AC power and "Best performance" mode; close Docker/browser to free RAM; re-run tune-llm.
- Out of memory at load: raise `ncmoe` by 3, or close apps.
- Errors after an NVIDIA driver update: `setup.ps1 -UpdateLlama`.

- llama.cpp flags change between builds. If the server will not start, `logs\llama-server.log` shows `invalid argument: <flag>`; fix it in `bin\start-llm.ps1`.
- Speed reference: run `llm-status`; tuned values live in `config\llm.json`.
