# LocalAI Kit

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/ttabouch12)

One PowerShell command that finds the best local AI for your PC, proves it with a test, optimizes it, and sets up coding agents around it. For Windows 10 and 11, from a laptop without a graphics card to a 96 GB workstation.

```powershell
irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 | iex
```

Only look, change nothing (no administrator rights needed):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1))) -Scan
```

## What it does

1. **Scans the PC:** CPU, memory size and real memory speed, graphics cards, NPU, and every disk with free space and measured read and write speed. It picks the best disk for the models.
2. **Suggests models:** it estimates how each model in the list fits and how fast it would run.
3. **Tests the best ones on your PC:** speed, then 18 questions with known answers: logic, planning, reading code, maths, logs, documents, strict format, tool calls, coding and bug fixing. Code answers are run against hidden tests.
4. **Shows the results** in a table and lets you choose.
5. **Optimizes the winner:** CPU threads, the split between graphics card and RAM, and thinking on or off. A change stays only if it measures better.
6. **Installs everything:** Claude Code, Pi and OpenCode on your local model, the OpenWork desktop app (Cowork style), browser and desktop control, office files, web search.
7. **Connects Claude and writes a skill** with your PC's measured numbers, so Claude can hand big jobs to the free local model. Any other AI can read the same `SKILL.md`.

The model starts when an app needs it and stops after 30 idle minutes. Other apps can use it at `http://127.0.0.1:8089/v1` (OpenAI style) or `http://127.0.0.1:11434` (Ollama style).

## What to expect

These are estimates from the scan, for coding and agent use, with the model list of 1 January 2027. The test on your PC decides.

| PC | First suggestion | Good to know |
|---|---|---|
| No graphics card, 8 GB RAM | LFM3 1.7B | short texts and simple questions, not for coding agents |
| No graphics card, 32 GB RAM | Qwen4 35B-A3B | usable for coding, slow on long inputs |
| 1 to 4 GB VRAM | Nanbeige4.3 3B | small coding help |
| 8 to 16 GB VRAM, 32 GB RAM | Qwen4 35B-A3B | real coding agent work |
| 24 GB VRAM | Qwen4 35B-A3B or Muse Glimmer 1.5 30B | |
| 48 to 96 GB VRAM | Mistral 5 Nano 95B-A7B | check its licence before commercial use |

**NPU:** Intel NPUs (Core Ultra) get a small helper model for short side jobs, about 10 tokens per second on a Core Ultra 7 165H. Its input is limited to 4,096 tokens, too little for coding agents, so the main model still runs on the graphics card or the CPU. AMD and Qualcomm NPUs are detected but not used yet.

See what another PC would get: `.\LocalAIKit.ps1 -Simulate "vram=24;ram=64;gpu=NVIDIA;rambw=80"`

## Options

| Option | Effect |
|---|---|
| (none) | menu |
| `-Auto` | no questions: tests the best 3, optimizes, installs |
| `-Scan` | hardware and suggestions only |
| `-Test -Count 4` | test and compare only; `-Models id1,id2` picks the models |
| `-NoTest` | set up without tests |
| `-Gui` | window version |
| `-Use agent\|general\|fast`, `-Priority balanced\|quality\|speed` | for `-Scan` and `-Simulate` |
| `-Root D:\LocalAI` | install folder |

## The model list stays current

`models.json` is refreshed every Monday by a GitHub Action: file names, sizes and checksums from Hugging Face, plus a list of new popular models that nobody has rated yet. The kit always loads the newest list. Ratings come from the [Artificial Analysis](https://artificialanalysis.ai) Progress Index where it has the model; the others are marked as estimates. New ratings are added by hand, and your own test always has the last word.

## Safety

- The agents **ask before they act**. You can switch that off during setup; then they can change and delete files on their own.
- Every model file is checked against its published checksum. The OpenWork installer must have a valid signature.
- The model answers only to this PC (`127.0.0.1`).
- The kit installs programs with winget and npm (Node.js, Git and the agents you choose). "Remove LocalAI" in the menu takes out its tasks, shortcuts and settings; the folder with models and your files is deleted only if you type DELETE.
- Read the script before you run it, as with every script from the internet.

## Measured on one laptop

Dell Precision 5490 (Core Ultra 7 165H, 32 GB RAM, RTX 2000 Ada 8 GB), 1 January 2027, one run each:

| Model | 36 hard questions | Coding job (4 hidden tests, 2 runs) | Writing speed |
|---|---|---|---|
| **Qwen4 35B-A3B UD-IQ4_XS on PolyStrata** | **30** | 4/4, 4/4 | 55-58 tok/s |
| Swift-Qwen4 GSQ-RCO IQ3_S | 27 | 4/4, 4/4 | 59 tok/s |
| Qwen4 GSQ-RCO IQ3_XXS | 23 | 4/4, 4/4 | 70 tok/s |
| Flint v1.1 UD-Q3_K_XL | not tested, the server stopped | 4/4, 4/4 | 42 tok/s |

With the code tool of the Claude bridge, the main model got 23 of 24 new hard questions right instead of 21. On the NPU, Qwen3 4B did 19 of 22 side jobs.

[PolyStrata](https://github.com/VecSzn/PolyStrata) is used for Qwen4 on NVIDIA cards with 8 to 16 GB and 32 GB RAM; everything else runs on [llama.cpp](https://github.com/ggml-org/llama.cpp).

## Commands after the setup

| Command | Use |
|---|---|
| `claude-local`, `pi-local`, `opencode-local` | coding agents on the local model |
| `cowork` | desktop app |
| `llm-status`, `llm-stop`, `llm-use <profile>` | see, stop or switch the model |
| `dev connect <ip>` | let the agent control a device over ssh, adb or telnet |

Deeper tests: `payload\bin\hard-bench.js` (36 questions), `model-test.ps1` (PolyStrata models), `npu-test.ps1` (NPU models).

## Claude skill of this repo

`skills\local-offload.zip` is a small loader for the owner's Claude accounts: it reads `skills\local-offload\SKILL.md` from this repo through the PC. Your own skill is in `<install folder>\skill` after the setup.

## Support

<p>
  <a href="https://ko-fi.com/ttabouch12"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support me on Ko-fi" height="36"></a>
  <a href="https://github.com/ttabouch12/simbridge/blob/main/docs/donate.md#binance"><img src="https://raw.githubusercontent.com/ttabouch12/simbridge/main/docs/images/donate/binance.svg" alt="Support me on Binance" height="36"></a>
  <a href="https://github.com/ttabouch12/simbridge/blob/main/docs/donate.md#monero"><img src="https://raw.githubusercontent.com/ttabouch12/simbridge/main/docs/images/donate/monero.svg" alt="Support me with Monero" height="36"></a>
</p>

MIT licence.
