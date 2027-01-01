# LocalAI Kit

[![Support me on Ko-fi](https://img.shields.io/badge/Support%20me-Ko--fi-FF5E5B?logo=ko-fi&logoColor=white&style=for-the-badge)](https://ko-fi.com/ttabouch12)

**Your own AI agent, running 100% on your Windows PC.** One command scans your hardware, picks the best local LLM for it, tunes it for speed, and installs a full agent setup: a Cowork-style desktop app, terminal agents, browser and desktop control, web search, Office/PDF skills, device tools (adb / ssh / telnet), memory, scheduled tasks and a Telegram phone bridge.

```powershell
irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 | iex
```

Run it in PowerShell. It downloads the kit, asks for admin rights, and opens the interface.

| Hardware scan + model recommendation | Pick what to install |
|---|---|
| ![Hardware and model](docs/screenshots/1-hardware-and-model.png) | ![Components](docs/screenshots/2-components.png) |
| **Live install progress** | **Manage: status, tune, open apps** |
| ![Install](docs/screenshots/3-install.png) | ![Manage](docs/screenshots/4-manage.png) |

| Mode | Command |
|---|---|
| Graphical interface (default) | `irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 \| iex` |
| Text wizard (questions) | `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1))) -Cli` |
| Unattended (recommended everything) | `... -Auto` |
| Just scan + recommend | `... -Scan` |
| Look around without installing | `... -Preview` |
| Other drive | `... -Root D:\LocalAI` |

## What it does

1. **Scans your hardware:** CPU, RAM, every GPU and its VRAM (NVIDIA, AMD, Intel), driver CUDA level, free disk.
2. **Recommends a model** for what you want (agent / general / fast) and your priority (quality / balanced / speed), with estimated speed and how it will run (fully on GPU, GPU + RAM expert offload, or CPU).
3. **Installs the right engine:** llama.cpp CUDA build for NVIDIA, Vulkan for AMD/Intel GPUs, CPU build otherwise.
4. **Tunes it:** benchmarks the GPU/CPU split (MoE expert offload) and thread count on your machine and saves the fastest settings.
5. **Installs the agent stack** you pick:

| Component | What you get |
|---|---|
| OpenWork | Open-source Cowork-style desktop app, wired to your local model |
| Pi (main agent) | `pi-local`: the Pi coding agent on your local model. Small system prompt, so it stays fast and on-task with local models |
| Claude Code (local) | `claude-local`: Anthropic's agent harness pointed at your local model: skills, hooks, memory, subagents, auto-compact. No account needed |
| OpenCode | `opencode-local`: open-source terminal agent |
| Browser control | Playwright driving Chrome with an agent-only profile (sign in once with `chrome-agent`) |
| Desktop control | Windows-MCP: the agent can open and click through Windows apps |
| Web search | DuckDuckGo connector, no API key, no Docker |
| Office skills | Create/edit Word, Excel, PowerPoint, PDF (Python libs in a private venv) |
| Device tools | `dev connect 192.168.1.50` auto-detects ssh / adb / telnet, registers the device, and the agent can run commands on it |
| Seamless mode | A tiny gate on port 8089 starts the model on the first request and stops it after 30 min idle |
| Memory | `mem add / find / forget`, loaded into every session |
| Scheduling | `lai-schedule add pi-disk daily 08:00 "check disk on the pi"` |
| Phone | `telegram-setup`: chat with your agent from Telegram (only your account is allowed) |
| Docker | Docker Desktop + WSL2 (RAM-capped so the model keeps its memory) |

## Main model: Qwen4 35B-A3B on PolyStrata

One model does everything: text, code, images and inputs up to 128K tokens. It runs on [PolyStrata](https://github.com/VecSzn/PolyStrata). Measured on a Dell Precision 5490 (RTX 2000 Ada 8 GB, 32 GB RAM): about 55-60 tokens per second writing and 1,300 reading.

Answer quality on a 31-question test with known answers (`payload\bin\quality-bench.js`):

| Setting | Right | Time per answer |
|---|---|---|
| No thinking, "answer briefly" | 12 of 26 | 1-2 s |
| Low thinking, temperature 0.6 | 27 of 30 | 6 s |
| **High thinking, temperature 0.6 (used)** | **30 of 30** | 9 s |
| High thinking, temperature 1.0 | 25 of 30 | 10 s |

**Code tool.** When Claude asks the local model through the `localai` bridge (`local_ask`), the model may run small JavaScript programs while it answers. They run in a separate Node process without files or network. On 24 new hard questions (planning, logic, maths, code) this raised the result from 21 to 23 right, and an answer took 24.5 s instead of 31 s (one run each).

### Model comparison (1 January 2027)

36 harder questions (`payload\bin\hard-bench.js`), thinking high, temperature 0.6, one run each. The coding job is a small multi-file feature with 4 hidden tests, run twice.

| Model | Hard questions | Coding job | Writing speed |
|---|---|---|---|
| **Qwen4 35B-A3B UD-IQ4_XS (used)** | **30 of 36** | 4/4, 4/4 | 55-60 tok/s |
| Swift-Qwen4 GSQ-RCO IQ3_S | 27 of 36 | 4/4, 4/4 | 59 tok/s |
| Qwen4 GSQ-RCO IQ3_XXS | 23 of 36 | 4/4, 4/4 | 70 tok/s |
| Flint v1.1 UD-Q3_K_XL | not tested, the server stopped | 4/4, 4/4 | 42 tok/s |

Two of the 36 questions were unclear in that run and have been reworded since, so new runs are not exactly comparable with this table.

Intel NPU, 22 simple side jobs (`payload\bin\npu-bench.js`):

| Model | Right | Speed | RAM |
|---|---|---|---|
| **Qwen3 4B (used)** | **19 of 22** | 10 tok/s | 4.1 GB |
| Qwen3 8B | 17 of 22 | 7 tok/s | 6.9 GB |

These did not run with OpenVINO Model Server 2026.5.1: LFM3 1.7B and Gemma 4 E4B (NPU compiler error), MiniCPM5 15B (not enough memory), Granite 4.1 8B (the NPU hung on the first request).

### Test a model yourself

- GPU: `model-test.ps1 -Config <strata json> -Label <name> -Body '<settings as JSON>'` runs speed, the coding job and the hard questions, then restores the normal setup. `-Only hard|speed|code` runs one part, `-Reserve 300` sets the video memory kept free.
- `hard-bench.js --check` prints the right answers and validates the code tests. `HB_SET=2` uses a second set of problems, to check that an improvement is real. `modes-example.json` shows runs with the code tool and with an extra instruction.
- NPU: `npu-test.ps1 -Dir <model folder> -Label <name> [-Mode think|steps]`.

The gate applies the best setting to every app. It also answers on Ollama's address (`127.0.0.1:11434`), so apps such as Open Cowork work with their Ollama option. A small Qwen3 4B runs on the Intel NPU (model name `npu`, about 10 tokens per second) for simple side jobs.

After the normal install, run `payload\polystrata\setup-polystrata.ps1`. It downloads about 36 GB, checks the files, installs a pinned PolyStrata release and makes Qwen4 the default. For the NPU helper, run `payload\polystrata\setup-npu.ps1` (about 3 GB).

## Claude skill

`skills\local-offload\SKILL.md` tells Claude how to use the local model. Upload `skills\local-offload.zip` once to each Claude account: it is a small loader that reads the newest `SKILL.md` from this repo through your PC (`payload\bin\skill-latest.ps1`). After that, a change pushed here reaches every account by itself. The PC needs the `localai` bridge, a clone of this repo in `Documents\localai-kit` and a git sign-in that can read it.

## Models in the catalog

| Model | Type | Good for |
|---|---|---|
| Qwen3.8 27B | dense | Best quality; 24 GB GPU |
| Qwen3.6 27B | dense | Excellent coder; 24 GB GPU |
| Qwen3.6 35B-A3B | MoE, 3B active | 6-16 GB GPU + 32 GB RAM (expert offload keeps it fast) |
| gpt-oss 20B | MoE | 16 GB GPU, or 8 GB GPU + 16 GB RAM |
| Gemma 4 12B | dense | 10-12 GB GPU |
| Ornith 1.5 9B | dense | Agent-tuned 9B; runs fully on an 8 GB GPU |
| Qwen3.5 9B | dense | 8 GB GPU / 16 GB RAM laptops |
| Qwen3.5 4B | dense | No GPU, 8-16 GB RAM |

Edit `models.json` to add your own.

## After install

| Command | |
|---|---|
| `LocalAI Cowork` (desktop shortcut) | Open the desktop app |
| `pi-local` | Main terminal agent (Pi) |
| `claude-local` / `opencode-local` | Other terminal agents |
| `llm-use [profile]` | List or switch model profiles |
| `bench-models` | Run the 20-task agent test on every installed model and keep the winner as default |
| `llm-status`, `llm-start`, `llm-stop`, `tune-llm` | Model control |
| `dev help`, `mem list`, `lai-schedule list` | Devices, memory, schedules |
| `agent-test` | Run 20 real requests and score the agent |
| `LocalAI Kit` (shortcut) | Reopen this installer: change model, re-tune, uninstall |

Everything lives in `C:\LocalAI` (or your `-Root`).

## Honest limits

- A local model is not a frontier cloud model. Expect solid help with scripts, devices, Docker, files and small/medium repos; weaker results on long, complex plans.
- The first message of a new session is slow (the agent's instructions are processed once, then cached).
- By default the agent acts **without approval prompts**. It is told to confirm irreversible actions in chat, but nothing technically blocks them. Untick "Agent acts without asking permission" if you want prompts.

## Requirements

Windows 10/11 x64, PowerShell 5.1+, winget (App Installer), ~25-40 GB free disk. NVIDIA GPU recommended.

## License

MIT. Models, OpenWork, Claude Code, llama.cpp and other components keep their own licenses.

## ☕ Support

This project is free and always will be. If it saved you time, or gave an old device a second life,
you can buy me a coffee. It's completely optional: stars, bug reports and pull requests help just as much.

<p>
  <a href="https://ko-fi.com/ttabouch12"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support me on Ko-fi" height="36"></a>
  <a href="https://github.com/ttabouch12/simbridge/blob/main/docs/donate.md#binance"><img src="https://raw.githubusercontent.com/ttabouch12/simbridge/main/docs/images/donate/binance.svg" alt="Support me on Binance" height="36"></a>
  <a href="https://github.com/ttabouch12/simbridge/blob/main/docs/donate.md#monero"><img src="https://raw.githubusercontent.com/ttabouch12/simbridge/main/docs/images/donate/monero.svg" alt="Support me with Monero" height="36"></a>
</p>
