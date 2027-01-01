#!/usr/bin/env node
// LocalAI MCP bridge: lets Claude (desktop app or Claude Code) hand work to the local model,
// so big files, long logs and multi-step chores are processed locally and only short results
// go back to Claude. Stdio MCP server, no dependencies (Node 18+).
//
// Tools: local_ask, local_shell, local_agent, local_status
// Usage log: C:\LocalAI\logs\mcp-usage.jsonl (local_status totals it)
'use strict'
const fs = require('fs')
const path = require('path')
const { spawn, execSync } = require('child_process')

const ROOT = path.resolve(__dirname, '..')
const GATE = process.env.LOCALAI_URL || 'http://127.0.0.1:8089'
let BC = {}; try { BC = JSON.parse(fs.readFileSync(path.join(ROOT, 'config', 'bridge.json'), 'utf8').replace(/^\uFEFF/, '')) } catch {}
const PVE_URL = process.env.LOCALAI_PVE_URL || BC.secondUrl || '' // optional second model server in your network (config\bridge.json: { "secondUrl": "http://<ip>:8091" }), model name "pve"
const LOG = path.join(ROOT, 'logs', 'mcp-usage.jsonl')
const MAX_FILE_CHARS = Math.min(200000, Math.round((+cfg().ctx || 131072) * 1.5)) // fits the context of the model with room to answer
const VERSION = '1.7.1'
const REPLY_DEADLINE_S = Number(process.env.LOCALAI_DEADLINE_S || 110) // host gives up near 140 s
const jobs = new Map() // id -> { name, started, done, text, isError }
let jobSeq = 0

function cfg() {
  try { return JSON.parse(fs.readFileSync(path.join(ROOT, 'config', 'llm.json'), 'utf8').replace(/^\uFEFF/, '')) } catch { return {} }
}
// the workspace may be a link to another drive; without that drive, work in the install folder
function workDir() { const w = path.join(ROOT, 'workspace'); try { fs.readdirSync(w); return w } catch { return ROOT } }
function logUse(rec) {
  try { fs.mkdirSync(path.dirname(LOG), { recursive: true }); fs.appendFileSync(LOG, JSON.stringify({ t: new Date().toISOString(), ...rec }) + '\n') } catch {}
}
function clip(s, max) {
  s = String(s || '')
  if (s.length <= max) return s
  const head = Math.floor(max * 0.6), tail = max - head
  return s.slice(0, head) + `\n... [${s.length - max} chars cut] ...\n` + s.slice(-tail)
}

// ---------------------------------------------------------------- local model
// One main model for everything (the active profile). npu = small helper on the Intel AI Boost chip, pve = optional second server.
const Q4 = cfg().alias || 'auto'
const HAS_NPU = fs.existsSync(path.join(ROOT, 'models', 'Qwen3-4B-NPU', 'openvino_model.bin'))
const MODELS = `main = ${cfg().name || Q4} (default for everything)${HAS_NPU ? ', npu = Qwen3 4B on the Intel AI Boost chip (~10 tok/s, inputs under ~9,000 characters; only simple side jobs such as titles, short summaries and classification; no logic, no agent jobs)' : ''}${PVE_URL ? ', pve = the second model server (slow, short inputs, no agent jobs)' : ''}`
const ROLES = { main: Q4, agent: Q4, code: Q4, deep: Q4, careful: Q4, fast: Q4, light: Q4, vision: Q4, long: Q4, qwen4: Q4, auto: 'auto', npu: 'npu', helper: 'npu', background: 'npu', pve: 'pve', proxmox: 'pve' }
const remoteModel = m => ['pve', 'npu'].includes(pickModel(m, 'auto'))
function pickModel(m, dflt) { const k = String(m || dflt || 'auto').toLowerCase(); return ROLES[k] || m }
async function chat(messages, maxTokens = 2048, timeoutS = 600, model, opts = {}) {
  const c = cfg()
  const t0 = Date.now()
  const remote = model === 'pve'
  if (remote && !PVE_URL) throw new Error('no second model server is set up (config\\bridge.json, key secondUrl)')
  const r = await fetch(`${remote ? PVE_URL : GATE}/v1/chat/completions`, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ model: model || c.alias || 'local', messages, max_tokens: maxTokens, stream: false, ...opts }),
    signal: AbortSignal.timeout(timeoutS * 1000)
  })
  if (!r.ok) throw new Error(`local model HTTP ${r.status}: ${(await r.text()).slice(0, 300)}`)
  const j = await r.json()
  const message = j.choices?.[0]?.message || {}
  let text = (message.content || '').trim()
  if (j.choices?.[0]?.finish_reason === 'length') text += '\n[CUT OFF at the token limit: this answer is incomplete. Ask again with a larger max_tokens or a narrower question.]'
  const u = j.usage || {}
  const secs = Math.round((Date.now() - t0) / 100) / 10
  const mname = remote ? 'pve-gpt-oss-20b' : (model && model !== 'auto' ? model : c.alias)
  logUse({ tool: 'chat', model: mname, in: u.prompt_tokens || 0, out: u.completion_tokens || 0, secs })
  return { text, in: u.prompt_tokens || 0, out: u.completion_tokens || 0, secs, model: mname, message }
}

// Code tool: the main model may run small JavaScript programs while it answers (calculate, search all cases, test its own code).
// The program runs in a separate Node process with --permission: no files, no other programs, no network; stopped after 20 s.
const RUN_JS = [{ type: 'function', function: { name: 'run_js', description: 'Runs a JavaScript program with Node and returns what it prints with console.log. No files, no network. Use it to calculate, to search all possibilities, to run given code, to count or filter in the input, and to test code you wrote. If the task came with files, their full text is in the variable INPUT.', parameters: { type: 'object', properties: { code: { type: 'string' } }, required: ['code'] } } }]
const RUN_JS_HINT = ' You have the tool run_js. Use it whenever the answer can be calculated, counted, searched exhaustively, or checked by running code. Test functions you write on edge cases before you answer. For plain reading or writing tasks answer directly.'
const canRunJs = process.allowedNodeEnvironmentFlags.has('--permission')
function runJs(code, input) {
  return new Promise(done => {
    const p = spawn(process.execPath, ['--permission', '-'], { windowsHide: true, env: { SystemRoot: process.env.SystemRoot || '' } })
    let out = '', err = '', late = false
    const t = setTimeout(() => { late = true; p.kill('SIGKILL') }, 20000)
    p.stdout.on('data', d => { if (out.length < 20000) out += d }); p.stderr.on('data', d => { if (err.length < 2000) err += d })
    p.on('error', e => { clearTimeout(t); done('run_js failed: ' + e.message) }); p.stdin.on('error', () => {})
    p.on('close', () => { clearTimeout(t); done((clip(out.trim(), 4000) + (err ? '\n[stderr] ' + err.slice(0, 700) : '') + (late ? '\n[stopped after 20 s]' : '')).trim() || '(no output: print the result with console.log)') })
    p.stdin.end(`const INPUT = ${JSON.stringify(input || '')};\n${code}`)
  })
}
async function chatWithCode(msgs, maxTokens, timeoutS, model, opts, input) {
  const sum = { in: 0, out: 0, secs: 0 }; let calls = 0, r
  for (let turn = 0; turn < 10; turn++) {
    r = await chat(msgs, maxTokens, timeoutS, model, turn < 9 ? { ...opts, tools: RUN_JS } : opts)
    sum.in += r.in; sum.out += r.out; sum.secs = Math.round((sum.secs + r.secs) * 10) / 10
    const tc = r.message.tool_calls || []
    if (!tc.length) break
    msgs.push(r.message)
    for (const c of tc) { calls++; let code = ''; try { code = JSON.parse(c.function.arguments).code || '' } catch {} msgs.push({ role: 'tool', tool_call_id: c.id, content: code ? await runJs(code, input) : 'ERROR: send valid JSON arguments with the key "code"' }) }
  }
  return { ...r, ...sum, calls }
}

function readInputs(paths) {
  let total = 0, parts = [], notes = []
  for (const p of paths || []) {
    try {
      const st = fs.statSync(p)
      let body
      if (st.isDirectory()) {
        body = listDir(p, 2).join('\n')
      } else {
        const buf = fs.readFileSync(p)
        if (buf.subarray(0, 8000).includes(0)) { notes.push(`${p}: binary, skipped`); continue }
        body = buf.toString('utf8')
      }
      const room = MAX_FILE_CHARS - total
      if (room <= 0) { notes.push(`${p}: skipped (input limit)`); continue }
      if (body.length > room) { notes.push(`${p}: cut to ${room} of ${body.length} chars`); body = clip(body, room) }
      total += body.length
      parts.push(`===== ${p} =====\n${body}`)
    } catch (e) { notes.push(`${p}: ${e.code || e.message}`) }
  }
  return { text: parts.join('\n\n'), notes }
}
function listDir(dir, depth, prefix = '', out = []) {
  let ents = []
  try { ents = fs.readdirSync(dir, { withFileTypes: true }) } catch { return out }
  for (const e of ents) {
    if (out.length > 2000) break
    if (['node_modules', '.git'].includes(e.name)) { out.push(prefix + e.name + '/ (skipped)'); continue }
    const full = path.join(dir, e.name)
    if (e.isDirectory()) { out.push(prefix + e.name + '/'); if (depth > 0) listDir(full, depth - 1, prefix + '  ', out) }
    else { let sz = ''; try { sz = ' ' + fs.statSync(full).size } catch {}; out.push(prefix + e.name + sz) }
  }
  return out
}

// ---------------------------------------------------------------- processes
function run(cmd, args, { cwd, timeoutS = 300, env, guard } = {}) {
  return new Promise(resolve => {
    const t0 = Date.now()
    let out = '', done = false
    if (cwd) { try { fs.mkdirSync(cwd, { recursive: true }) } catch {} }
    const p = spawn(cmd, args, { cwd, env: env || process.env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] })
    let guardHit = false
    p.stdout.on('data', d => {
      out += d; if (out.length > 4e6) out = out.slice(-2e6)
      if (guard && !guardHit) { const why = guard(String(d)); if (why) { guardHit = true; out += `\n[${why}; killed]`; try { execSync(`taskkill /PID ${p.pid} /T /F`, { stdio: 'ignore' }) } catch { try { p.kill() } catch {} } } }
    })
    p.stderr.on('data', d => { out += d; if (out.length > 4e6) out = out.slice(-2e6) })
    const timer = setTimeout(() => {
      if (done) return
      out += `\n[timeout after ${timeoutS}s: killed]`
      try { execSync(`taskkill /PID ${p.pid} /T /F`, { stdio: 'ignore' }) } catch { try { p.kill() } catch {} }
    }, timeoutS * 1000)
    p.on('error', e => { out += `\n[spawn error: ${e.message}]` })
    const finish = code => { if (done) return; done = true; clearTimeout(timer); try { p.stdout.destroy(); p.stderr.destroy() } catch {}; resolve({ out, code, secs: Math.round((Date.now() - t0) / 100) / 10 }) }
    p.on('exit', code => setTimeout(() => finish(code), 400)) // do not wait for grandchildren holding the pipes (adb daemon, servers)
    p.on('close', code => finish(code))
  })
}
function shellEnv() {
  const env = { ...process.env }
  const bin = path.join(ROOT, 'bin')
  if (!(env.Path || env.PATH || '').toLowerCase().includes(bin.toLowerCase())) env.Path = (env.Path || env.PATH || '') + ';' + bin
  return env
}

let piCli = null
function findPi() {
  if (piCli) return piCli
  try {
    const g = execSync('npm root -g', { encoding: 'utf8', windowsHide: true }).trim()
    const pkg = path.join(g, '@earendil-works', 'pi-coding-agent')
    const pj = JSON.parse(fs.readFileSync(path.join(pkg, 'package.json'), 'utf8'))
    const bin = typeof pj.bin === 'string' ? pj.bin : Object.values(pj.bin)[0]
    piCli = path.join(pkg, bin)
  } catch { piCli = null }
  return piCli
}

// stops an agent that repeats the same tool call (name+args): 4 in a row or 8 in total
function loopGuard(idleS = 240) {
  let buf = '', prev = '', consec = 0; const counts = {}; let lastTool = Date.now()
  return chunk => {
    if (Date.now() - lastTool > idleS * 1000) return `NO-PROGRESS GUARD: no tool call for ${idleS}s (model was only talking/thinking)`
    buf += chunk; const lines = buf.split('\n'); buf = lines.pop()
    for (const line of lines) {
      if (line.includes('toolcall_')) lastTool = Date.now() // writing a long file streams tool-call args: that is progress
      if (!line.startsWith('{') || !line.includes('tool_execution_start')) continue
      let e; try { e = JSON.parse(line) } catch { continue }
      lastTool = Date.now()
      const key = e.toolName + ' ' + JSON.stringify(e.args || {})
      counts[key] = (counts[key] || 0) + 1
      consec = key === prev ? consec + 1 : 1; prev = key
      if (consec >= 4 || counts[key] >= 8) return `LOOP GUARD: ${e.toolName} repeated ${counts[key]}x with identical arguments: ${key.slice(0, 160)}`
    }
    return null
  }
}

// ---------------------------------------------------------------- tools
const TOOLS = [
  {
    name: 'local_ask',
    description: 'Ask the local LLM on this PC (free, private). Pass file or folder paths in `files`: they are read on the PC and never sent to Claude. Use it to summarize, search, explain or review big files, logs and code, draft text or code, classify, or extract data. Returns only the answer.',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'What to do. Ask for a short, specific answer.' },
        files: { type: 'array', items: { type: 'string' }, description: 'Absolute Windows paths of files or folders to include (up to ~200K chars in total).' },
        system: { type: 'string', description: 'Optional system prompt.' },
        mode: { type: 'string', description: 'Set "code" for writing or reviewing code: low randomness (temperature 0.2, top_p 0.9, no repeat penalty).' },
        temperature: { type: 'number', description: 'Override sampling temperature (0-1.5).' },
        model: { type: 'string', description: `Local model: ${MODELS}. Leave it out for the main model.` },
        max_tokens: { type: 'integer', description: 'Limit for the visible answer (default 3000). Room for the model to think is added on top.' },
        effort: { type: 'string', enum: ['low', 'high'], description: 'How hard the model thinks. high = default (30/30 on the quality test, ~9 s per answer). low = about a third faster, for simple lookups only (27/30), without the code tool.' },
        tools: { type: 'boolean', description: 'Default true: the main model may run small sandboxed JavaScript programs while it answers (23/24 instead of 21/24 on hard questions, and faster). false switches that off.' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'local_shell',
    description: 'Run a command in WINDOWS POWERSHELL 5.1 (not bash) on this PC (no approval prompt). PowerShell syntax: `;` between commands (no `&&`), `$env:NAME`, single quotes for literal strings, quote a remote adb command once: adb -s SERIAL shell \'dumpsys telecom\'. Empty output is reported as EMPTY: treat it as a failure unless you expected nothing. Default timeout 120 s; always pass explicit timeouts to device commands (adb, ssh). For binary output use cmd: `cmd /c "adb exec-out screencap -p > C:\\path\\shot.png"` (PowerShell > corrupts bytes). LocalAI helpers (dev, mem, llm-use, llm-status) are on PATH. Long output is cut to max_chars; set `summarize` to a question to have the local LLM condense long PROSE output (build logs, test runs). Do NOT summarize structured dumps (dumpsys, JSON, tables): the model invents structure; filter them with Select-String / ConvertFrom-Json instead.',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string', description: 'PowerShell command or script.' },
        cwd: { type: 'string', description: 'Working folder (default C:\\LocalAI\\workspace).' },
        timeout_s: { type: 'integer', description: 'Default 120.' },
        max_chars: { type: 'integer', description: 'Output limit returned (default 6000).' },
        summarize: { type: 'string', description: 'If output is longer than max_chars, the local LLM answers this question about it.' }
      },
      required: ['command']
    }
  },
  {
    name: 'local_agent',
    description: 'Hand a BOUNDED multi-step chore to the local agent (Pi on the local LLM; runs commands, edits files on this PC). Works for: numbered step-by-step tasks with ONE exact output file, repetitive edits inside a scaffold you already set up, collecting info into a file. Fails on open-ended research, tool-chain setup (Gradle, SDKs) or exploratory debugging: do those yourself. Always set `deliverable`; the result says whether it exists, and lists EXTRA FILES the agent created that were not asked for. Keep each file under ~300 lines (bigger single-file jobs failed). Stopped automatically after 4 identical tool calls or `idle_s` (default 240) without any tool call.',
    inputSchema: {
      type: 'object',
      properties: {
        task: { type: 'string', description: 'Numbered steps with exact paths and commands, plus the done criteria.' },
        deliverable: { type: 'array', items: { type: 'string' }, description: 'Absolute path(s) of the file(s) the task must create or change. Checked after the run (exists, updated, >= min_bytes).' },
        min_bytes: { type: 'integer', description: 'Smallest acceptable size per deliverable (default 200). A stub below this reports TOO SMALL.' },
        check: { type: 'string', description: 'PowerShell command run in cwd AFTER the agent finishes, e.g. ".\\gradlew.bat assembleDebug -q", "node --check probe.js; node probe.js https://x", "npm test". Exit code 0 = CHECK PASS. Strongly recommended: it is the real verdict.' },
        cwd: { type: 'string', description: 'Working folder (default C:\\LocalAI\\workspace).' },
        model: { type: 'string', description: `Local model: ${MODELS}. Leave it out for the main model.` },
        timeout_s: { type: 'integer', description: 'Default 480, max 1200. Short is better: split big jobs.' },
        idle_s: { type: 'integer', description: 'Stop after this many seconds without a tool call (default 240, max 600). Use ~420 for jobs that write a long file in one go.' }
      },
      required: ['task']
    }
  },
  {
    name: 'local_web',
    description: 'Research with proof. Fetches web pages ON THE PC (its network, no Claude tokens for the page text), and the local model answers with a verbatim quote + URL for every claim. Each quote is checked against the fetched text: unverifiable claims are flagged. Use for docs, release notes, API references, changelogs.',
    inputSchema: {
      type: 'object',
      properties: {
        urls: { type: 'array', items: { type: 'string' }, description: 'Up to 5 page URLs to read.' },
        question: { type: 'string', description: 'What to find out. Narrow is better.' },
        model: { type: 'string', description: 'Model role (default main = Qwen4).' }
      },
      required: ['urls', 'question']
    }
  },
  {
    name: 'local_cache',
    description: 'Save or restore the local model\'s processed context (KV cache) on disk, so a big input (API spec, repo files) is read once and reused in later calls. action: save (after a local_ask that read the files), restore (before asking about the same files), list, erase. Not available on the current main model (it reuses recent inputs from RAM by itself); kept for llama.cpp models.',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['save', 'restore', 'list', 'erase'] },
        name: { type: 'string', description: 'Cache name, e.g. simbridge-api (letters, digits, - and _).' }
      },
      required: ['action']
    }
  },
  {
    name: 'local_result',
    description: 'Get the result of a local job that was still running when its tool call returned (local_agent or a long local_ask/local_shell). Waits up to ~110 s; call again if it is still running.',
    inputSchema: { type: 'object', properties: { job: { type: 'string', description: 'Job id, e.g. j3.' } }, required: ['job'] }
  },
  {
    name: 'local_status',
    description: 'Local LLM status: active model, whether it is loaded, and how many tokens were handled locally (saved from Claude).',
    inputSchema: { type: 'object', properties: {} }
  }
]

function footer(r) { return `\n\n[local ${r.model}: ${r.in} in / ${r.out} out tokens, ${r.secs}s]` }

function waitJob(j, secs) {
  return new Promise(resolve => {
    if (j.done) return resolve(true)
    const t = setTimeout(() => resolve(false), secs * 1000)
    j.waiters.push(() => { clearTimeout(t); resolve(true) })
  })
}
// Run a tool; if it takes longer than the host allows, hand back a job id instead.
async function callWithDeadline(name, a) {
  if (name === 'local_result') {
    const j = jobs.get(String(a.job || ''))
    if (!j) return { text: `No job ${a.job}. Known: ${[...jobs.keys()].join(', ') || 'none'}`, isError: true }
    const ok = await waitJob(j, REPLY_DEADLINE_S)
    if (!ok) return { text: `STILL RUNNING: job ${a.job} (${j.name}), ${Math.round((Date.now() - j.started) / 1000)}s so far. Call local_result again or do other work meanwhile.` }
    return { text: j.text, isError: j.isError }
  }
  if (name === 'local_status') return { text: await callTool(name, a) + `\njobs: ${[...jobs.entries()].map(([k, j]) => `${k} ${j.name} ${j.done ? 'done' : 'running'}`).join(', ') || 'none'}` }
  const id = 'j' + Date.now().toString(36) + (++jobSeq)
  const j = { name, started: Date.now(), done: false, text: '', isError: false, waiters: [] }
  jobs.set(id, j)
  callTool(name, a).then(t => { j.text = t }, e => { j.text = `Error: ${e.message}`; j.isError = true })
    .finally(() => {
      j.done = true
      try { const d = path.join(ROOT, 'logs', 'jobs'); fs.mkdirSync(d, { recursive: true }); fs.writeFileSync(path.join(d, `${id}.txt`), (j.isError ? 'ERROR\n' : '') + j.text) } catch {} j.waiters.splice(0).forEach(f => f()); setTimeout(() => jobs.delete(id), 6 * 3600 * 1000) })
  const ok = await waitJob(j, REPLY_DEADLINE_S)
  if (ok) { jobs.delete(id); return { text: j.text, isError: j.isError } }
  return { text: `STILL RUNNING: ${name} continues on the PC as job ${id}. Do NOT run it again. Get the result with local_result {"job": "${id}"} (waits up to ~110 s per call), or read ${path.join(ROOT, 'logs', 'jobs', id + '.txt')} later.` }
}

async function callTool(name, a) {
  if (name === 'local_ask') {
    const inp = readInputs(a.files)
    if (remoteModel(a.model) && inp.text.length > 9000) { inp.text = inp.text.slice(0, 9000); inp.notes.push('this side model takes small inputs only: cut to 9000 chars; use the main model for big inputs') }
    const msgs = []
    msgs.push({ role: 'system', content: a.system || 'You are a precise assistant. Work the problem out fully and check your result before you answer; then keep the visible answer short and concrete. Use only facts present in the input. When two places in the input disagree, prefer the later or more specific one and say so. Copy names, identifiers, keys and numbers exactly as they appear in the input, in backticks. Never invent or guess identifiers; if something is not in the input, say "not found in input".' })
    let user = a.prompt
    if (inp.text) user = `${inp.text}\n\n===== TASK =====\n${a.prompt}`
    msgs.push({ role: 'user', content: user })
    const opts = a.mode === 'code' ? { temperature: 0.2, top_p: 0.9, repeat_penalty: 1.0, presence_penalty: 0 } : {}
    if (typeof a.temperature === 'number') opts.temperature = a.temperature
    if (!remoteModel(a.model)) opts.chat_template_kwargs = { reasoning_effort: a.effort === 'low' ? 'low' : 'high' }
    const useCode = canRunJs && !remoteModel(a.model) && a.effort !== 'low' && a.tools !== false, limit = (a.max_tokens || 3000) + (remoteModel(a.model) ? 0 : a.effort === 'low' ? 6000 : 16000), role = pickModel(a.model, a.mode === 'code' ? 'code' : 'auto')
    if (useCode) msgs[0].content += RUN_JS_HINT
    const r = useCode ? await chatWithCode(msgs, limit, 900, role, opts, inp.text) : await chat(msgs, limit, 900, role, opts)
    if (r.calls) inp.notes.push(`the model ran ${r.calls} small program${r.calls > 1 ? 's' : ''} to work this out`)
    const notes = inp.notes.length ? `\n[input notes: ${inp.notes.join('; ')}]` : ''
    let check = ''
    if (inp.text) {
      const ids = [...new Set([...r.text.matchAll(/`([^`\n]{2,80})`/g)].map(m => m[1].trim()).concat([...r.text.matchAll(/\b[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)+\b/g)].map(m => m[0])))]
      // a combined expression counts as found when every name and number inside it is in the input
      const flat = inp.text.replace(/\s+/g, ' ')
      const found = x => flat.includes(x.replace(/\s+/g, ' ')) || (w => w.length > 0 && w.every(y => flat.includes(y)))(x.match(/0x[0-9a-fA-F]+|[A-Za-z_$][\w$]*|\d+/g) || [])
      const missing = ids.filter(x => !/^\d/.test(x) && !found(x)).slice(0, 12)
      if (missing.length) check = `\n[UNVERIFIED: not found verbatim in the input: ${missing.join(', ')}. Treat these as guesses.]`
      else if (ids.length) check = `\n[verified: ${ids.length} names found verbatim in the input]`
    }
    return r.text + notes + check + footer(r)
  }
  if (name === 'local_shell') {
    const cwd = a.cwd || workDir()
    const max = a.max_chars || 6000
    const pre = '[Console]::OutputEncoding=[Text.Encoding]::UTF8; $ProgressPreference="SilentlyContinue"; '
    const r = await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', pre + a.command],
      { cwd, timeoutS: a.timeout_s || 120, env: shellEnv() })
    logUse({ tool: 'shell', chars: r.out.length, secs: r.secs })
    const empty = !r.out.trim()
    const head = `[PowerShell 5.1] exit ${r.code}, ${r.secs}s, ${r.out.length} chars${empty ? '\nEMPTY OUTPUT: no lines returned. If you expected matches, log lines or results, this is a FAILURE (wrong filter, tag, path or device), not a pass.' : ''}\n`
    if (r.out.length > max && a.summarize) {
      try {
        const s = await chat([
          { role: 'system', content: 'You condense command output. Answer the question briefly. Every claim must quote the exact output line that supports it. Do not infer states, statuses or relationships that are not literally printed; if the output does not say it, write "not shown in output". If the output is empty or has no matching lines, say so as a failure.' },
          { role: 'user', content: `Command: ${a.command}\nExit code: ${r.code}\n\nOutput:\n${clip(r.out, MAX_FILE_CHARS)}\n\nQuestion: ${a.summarize}` }
        ], 6000)
        return head + s.text + footer(s)
      } catch (e) { return head + `[summary failed: ${e.message}]\n` + clip(r.out, max) }
    }
    return head + clip(r.out, max)
  }
  if (name === 'local_agent') {
    const cli = findPi()
    if (!cli) throw new Error('Pi is not installed (npm i -g @earendil-works/pi-coding-agent)')
    const c = cfg()
    const cwd = a.cwd || workDir()
    const args = [cli, '--mode', 'json', '--no-session']
    const agentModel = pickModel(a.model, 'agent')
    if (agentModel === 'pve' || agentModel === 'npu') return 'ERROR: the side models (pve, npu) cannot run agent jobs; use local_ask with model pve for small single-shot jobs, or an agent on the laptop.'
    if (c.alias) args.push('--provider', 'local', '--model', agentModel === 'auto' ? c.alias : agentModel)
    let dl = a.deliverable || []
    if (typeof dl === 'string') { try { dl = dl.trim().startsWith('[') ? JSON.parse(dl) : dl.split(/[;\n]/) } catch { dl = [dl] } }
    dl = [].concat(dl).map(x => String(x).trim()).filter(Boolean)
    const t0 = Date.now()
    const gitNew = () => { try { return new Set(execSync('git status --porcelain --untracked-files=all', { cwd, encoding: 'utf8', windowsHide: true, timeout: 20000 }).split(/\r?\n/).filter(l => l.startsWith('??')).map(l => l.slice(3).trim().replace(/^"|"$/g, ''))) } catch { return null } }
    const walk = (dir, out = [], depth = 0) => { if (depth > 6 || out.length > 5000) return out; let ents = []; try { ents = fs.readdirSync(dir, { withFileTypes: true }) } catch { return out }; for (const e of ents) { if (/^(node_modules|\.git|build|\.gradle|\.idea|dist|out)$/.test(e.name)) continue; const f = path.join(dir, e.name); if (e.isDirectory()) walk(f, out, depth + 1); else out.push(path.relative(cwd, f).replace(/\\/g, '/')) } return out }
    const snap = () => gitNew() || new Set(walk(cwd))
    const before = snap()
    let task = a.task
    if (dl.length) task += `\n\nREQUIRED OUTPUT: create/update exactly: ${dl.join(', ')}. Write it early and update it as you go; an unfinished file is better than none.`
    task += '\nRules: act with tools right away, keep thinking short, do not repeat a failing command, stop after the done criteria are met.'
    task += '\nFiles: create only the files the task names; put scratch files in your temp folder, never in the task folder. Keep each file under ~300 lines; if one must be longer, write it in parts (write the first part, then append the rest).'
    if (a.check) task += `\nVerification: after you finish, the caller runs this PowerShell command in the task folder and it must exit 0: ${a.check}\nRun the equivalent yourself before you stop (in Git Bash: powershell.exe -NoProfile -Command "..." or the tool directly) and fix what fails.`
    task += '\nShell: your bash tool is Git Bash on Windows. Run Windows tools directly (adb, node, npm, git, gradlew.bat, curl). Wrap anything that can hang: `timeout 30 <cmd>`. Never write `cmd /c` (Git Bash mangles /c); if cmd is really needed use `cmd //c`. Use forward slashes in paths. Always `adb -s <serial>`.'
    task += '\nSafety: never uninstall apps, wipe data, factory-reset, force-push or delete files outside the task folder unless the task explicitly says so; use `adb install -r` to update. Do not try to decode obfuscated or encrypted data unless asked.'
    task += '\nIf a step fails twice, write the exact error into the output file under "Not determined" and continue with the next step.'
    task += '\nEmpty results are failures: 0 log lines, 0 matches, empty output or a missing file must be reported as FAILED with the exact command that returned nothing (likely a wrong tag, filter, path or device), never as "no errors" or a pass.'
    args.push(task)
    const r = await run(process.execPath, args, { cwd, timeoutS: Math.min(a.timeout_s || 480, 1200), env: shellEnv(), guard: loopGuard(Math.min(Math.max(a.idle_s || 240, 60), 600)) })
    let final = '', tools = {}, inTok = 0, outTok = 0, err = ''; const written = new Set(); const lastCalls = []
    for (const line of r.out.split(/\r?\n/)) {
      if (!line.startsWith('{')) continue
      let e; try { e = JSON.parse(line) } catch { continue }
      if (e.type === 'tool_execution_start') { lastCalls.push(`${e.toolName} ${JSON.stringify(e.args || {}).slice(0, 140)}`); if (lastCalls.length > 4) lastCalls.shift(); tools[e.toolName] = (tools[e.toolName] || 0) + 1; const fp = e.args && (e.args.path || e.args.file_path); if (fp && /^(write|edit)/i.test(e.toolName)) written.add(String(fp)) }
      if (e.type === 'message_end' && e.message?.role === 'assistant') {
        const t = (e.message.content || []).filter(b => b.type === 'text').map(b => b.text).join('\n').trim()
        if (t) final = t
        const u = e.message.usage || {}
        inTok += u.input || 0; outTok += u.output || 0
        if (e.message.stopReason === 'error') err = e.message.errorMessage || 'error'
      }
    }
    logUse({ tool: 'agent', model: c.alias, in: inTok, out: outTok, secs: r.secs })
    const loopNote = (r.out.match(/(LOOP|NO-PROGRESS) GUARD:[^\n\]]*/) || [''])[0]
    if (loopNote) final = `${final ? final + '\n\n' : ''}[agent stopped early] ${loopNote}. Do not trust a partial result; retry with a more specific task or do it directly.`
    const used = Object.entries(tools).map(([k, v]) => `${k} x${v}`).join(', ') || 'none'
    if (!final) final = err ? `Agent error: ${err}` : `No final answer. Last output:\n${clip(r.out.replace(/^\{.*$/gm, ''), 2000)}`
    const minB = a.min_bytes || 200
    const dlState = dl.map(f => { try { const st = fs.statSync(path.isAbsolute(f) ? f : path.join(cwd, f)); if (st.mtimeMs < t0 - 2000) return `STALE ${f} (exists but not changed by this run)`; return st.size < minB ? `TOO SMALL ${f} (${st.size} B < ${minB} B, likely a stub)` : `OK ${f} (${st.size} B, updated)` } catch { return `MISSING ${f}` } })
    let checkRes = ''
    if (a.check) {
      const pre = '[Console]::OutputEncoding=[Text.Encoding]::UTF8; $ProgressPreference="SilentlyContinue"; '
      const cr = await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', pre + a.check], { cwd, timeoutS: 300, env: shellEnv() })
      checkRes = `\nCHECK ${cr.code === 0 ? 'PASS' : 'FAIL'} (exit ${cr.code}, ${cr.secs}s): ${a.check}\n${clip(cr.out.trim(), 1500)}`
    }
    const tail = (r.code !== 0 || loopNote) && lastCalls.length ? `\nlast tool calls: ${lastCalls.join(' | ')}` : ''
    const verdict = dl.length ? `\nDELIVERABLE: ${dlState.join('; ')}` : '\nDELIVERABLE: none declared (verify yourself)'
    const files = written.size ? `\nfiles written: ${[...written].slice(0, 15).join(', ')}` : '\nfiles written: none'
    const after = before ? snap() : null
    const norm = f => f.replace(/\\/g, '/').toLowerCase()
    const wanted = new Set(dl.map(f => norm(path.relative(cwd, path.isAbsolute(f) ? f : path.join(cwd, f)))))
    const extra = after ? [...after].filter(f => !before.has(f) && !wanted.has(norm(f))) : []
    const extraNote = extra.length ? `\nEXTRA FILES (not requested; review or delete): ${extra.slice(0, 15).join(', ')}` : ''
    return `${clip(final, 5000)}\n${verdict}${checkRes}${files}${extraNote}${tail}\n[local agent ${agentModel === 'auto' ? c.alias : agentModel}: ${r.secs}s, exit ${r.code}, tools: ${used}, ~${inTok} in / ${outTok} out tokens. Verify before trusting.]`
  }
  if (name === 'local_web') {
    const urls = [].concat(a.urls || []).slice(0, 5)
    const pages = []; const notes = []
    for (const u of urls) {
      try {
        const r = await fetch(u, { headers: { 'user-agent': 'Mozilla/5.0 (LocalAI research)' }, signal: AbortSignal.timeout(30000), redirect: 'follow' })
        let t = await r.text()
        t = t.replace(/<script[\s\S]*?<\/script>/gi, ' ').replace(/<style[\s\S]*?<\/style>/gi, ' ').replace(/<!--[\s\S]*?-->/g, ' ')
          .replace(/<(br|p|div|li|h[1-6]|tr|pre|section|article)[^>]*>/gi, '\n').replace(/<[^>]+>/g, ' ')
          .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'")
          .replace(/[ \t]+/g, ' ').replace(/\n\s*\n+/g, '\n').trim()
        if (!r.ok) notes.push(`${u}: HTTP ${r.status}`)
        if (!t) { notes.push(`${u}: EMPTY page text (JavaScript-only site? use a browser instead)`); continue }
        pages.push({ u, t: t.slice(0, Math.floor(90000 / Math.max(1, urls.length))) }) // ~25K tokens total: fits every profile
      } catch (e) { notes.push(`${u}: ${e.message}`) }
    }
    if (!pages.length) return `FAILED: no page text fetched. ${notes.join('; ')}`
    const doc = pages.map(p => `===== URL: ${p.u} =====\n${p.t}`).join('\n\n')
    const r = await chat([
      { role: 'system', content: 'Answer only from the pages. For every claim write a line: CLAIM: <short claim> | QUOTE: "<exact words copied from the page, 5-30 words>" | URL: <url>. If the pages do not answer something, write NOT FOUND for it. No other text.' },
      { role: 'user', content: `${doc}\n\n===== QUESTION =====\n${a.question}` }
    ], 9000, 900, pickModel(a.model, 'deep'), { temperature: 0.2 })
    const squash = x => x.toLowerCase().replace(/[^a-z0-9\u00c0-\u024f\u0400-\u04ff]+/g, ' ').trim() // ignore markdown, pipes, quotes, punctuation
    const all = squash(doc)
    const lines = r.text.split(/\r?\n/).filter(l => l.trim())
    let ok = 0, bad = 0
    const out = lines.map(l => {
      if (!/^\s*CLAIM:/i.test(l)) return l
      const m = l.match(/QUOTE:\s*"?(.{8,600}?)"?\s*\|\s*URL:/i) || l.match(/QUOTE:\s*"([^"]{8,600})"/i)
      if (!m) { bad++; return l + '  [NO QUOTE: unverified]' }
      if (all.includes(squash(m[1]))) { ok++; return l + '  [quote verified]' }
      bad++; return l + '  [QUOTE NOT FOUND ON PAGE: treat as unverified]'
    })
    return `${out.join('\n')}\n[${ok} quotes verified, ${bad} not found${notes.length ? '; fetch notes: ' + notes.join('; ') : ''}]` + footer(r)
  }
  if (name === 'local_cache') {
    const n = String(a.name || '').replace(/[^\w-]/g, '')
    const dir = path.join(ROOT, 'kvcache')
    if (a.action === 'list') { let f = []; try { f = fs.readdirSync(dir).filter(x => x.endsWith('.bin')).map(x => { const st = fs.statSync(path.join(dir, x)); return `${x.replace(/\.bin$/, '')} (${Math.round(st.size / 1048576)} MB, ${new Date(st.mtimeMs).toISOString().slice(0, 16)})` }) } catch {}; return f.length ? f.join('\n') : 'no saved caches' }
    if (!n) throw new Error('name required')
    if (cfg().engine === 'polystrata') return `NOT SUPPORTED on the main model: ${cfg().alias} runs on PolyStrata, which has no disk cache for prompts. Ask follow-up questions with the same files right after each other: the processed text is reused from RAM automatically.`
    const r = await fetch(`${GATE}/slots/0?action=${a.action}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ filename: `${n}.bin` }), signal: AbortSignal.timeout(300000) })
    const t = await r.text()
    if (!r.ok) return `FAILED (${r.status}): ${t.slice(0, 300)}. The model server needs --slot-save-path; some models (hybrid/recurrent) may not support it.`
    return `${a.action} ${n}: ${t.slice(0, 300)}`
  }
  if (name === 'local_status') {
    const c = cfg()
    let up = 'unknown'
    try { const g = await (await fetch(`${GATE}/gate/status`, { signal: AbortSignal.timeout(3000) })).json(); up = JSON.stringify(g) } catch {
      try { up = (await fetch(`${GATE}/health`, { signal: AbortSignal.timeout(3000) })).ok ? 'up' : 'down' } catch { up = 'down (gate not running)' }
    }
    let tin = 0, tout = 0, calls = 0, today = 0; const by = {}
    const d0 = new Date().toISOString().slice(0, 10)
    try {
      for (const l of fs.readFileSync(LOG, 'utf8').split('\n')) {
        if (!l) continue
        const e = JSON.parse(l); const k = e.tool || '?'
        by[k] = by[k] || { n: 0, tok: 0, s: 0 }; by[k].n++; by[k].tok += (e.in || 0) + (e.out || 0); by[k].s += e.secs || 0
        if (e.tool === 'shell') continue
        calls++; tin += e.in || 0; tout += e.out || 0; if ((e.t || '').startsWith(d0)) today += (e.in || 0) + (e.out || 0)
      }
    } catch {}
    return `model: ${c.alias} (profile ${c.profile || '-'}, ctx ${c.ctx})\nserver: ${up}\nmodel tokens (local_ask, agent, summaries; shell excluded): ${calls} calls, ${tin} in + ${tout} out total, ${today} today\nby tool: ${Object.entries(by).map(([k, v]) => `${k} ${v.n} calls/${v.tok} tok/${Math.round(v.s)}s`).join(', ')}`
  }
  throw new Error(`unknown tool ${name}`)
}

// ---------------------------------------------------------------- MCP stdio (newline-delimited JSON-RPC)
function send(msg) { process.stdout.write(JSON.stringify(msg) + '\n') }
async function handle(m) {
  const { id, method, params } = m
  if (id === undefined) return // notification
  try {
    if (method === 'initialize') {
      return send({ jsonrpc: '2.0', id, result: {
        protocolVersion: params?.protocolVersion || '2025-06-18',
        capabilities: { tools: {} },
        serverInfo: { name: 'localai', version: VERSION },
        instructions: 'Tools that run on the user\'s own PC and its local LLM. Use them to save Claude tokens: send big files, logs and folders to local_ask by path instead of reading them yourself; use local_shell with `summarize` for long command output; hand multi-step chores to local_agent. Check the local result when it matters.'
      } })
    }
    if (method === 'ping') return send({ jsonrpc: '2.0', id, result: {} })
    if (method === 'tools/list') return send({ jsonrpc: '2.0', id, result: { tools: TOOLS } })
    if (method === 'tools/call') {
      try {
        const r = await callWithDeadline(params.name, params.arguments || {})
        return send({ jsonrpc: '2.0', id, result: { content: [{ type: 'text', text: r.text }], isError: !!r.isError } })
      } catch (e) {
        return send({ jsonrpc: '2.0', id, result: { content: [{ type: 'text', text: `Error: ${e.message}` }], isError: true } })
      }
    }
    if (method === 'resources/list') return send({ jsonrpc: '2.0', id, result: { resources: [] } })
    if (method === 'prompts/list') return send({ jsonrpc: '2.0', id, result: { prompts: [] } })
    send({ jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } })
  } catch (e) { send({ jsonrpc: '2.0', id, error: { code: -32603, message: e.message } }) }
}
let buf = ''
process.stdin.setEncoding('utf8')
process.stdin.on('data', d => {
  buf += d
  let i
  while ((i = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, i).trim(); buf = buf.slice(i + 1)
    if (!line) continue
    let m; try { m = JSON.parse(line) } catch { continue }
    handle(m)
  }
})
process.stdin.on('end', () => setTimeout(() => process.exit(0), 100))
