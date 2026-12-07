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
const LOG = path.join(ROOT, 'logs', 'mcp-usage.jsonl')
const MAX_FILE_CHARS = 160000 // ~45K tokens: fits the 64K context with room to answer
const VERSION = '1.1.0'
const REPLY_DEADLINE_S = Number(process.env.LOCALAI_DEADLINE_S || 110) // host gives up near 140 s
const jobs = new Map() // id -> { name, started, done, text, isError }
let jobSeq = 0

function cfg() {
  try { return JSON.parse(fs.readFileSync(path.join(ROOT, 'config', 'llm.json'), 'utf8').replace(/^\uFEFF/, '')) } catch { return {} }
}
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
const ROLES = { fast: 'qwen3.5-9b', light: 'qwen3.5-9b', careful: 'nemotron-3.5-lightning', agent: 'nemotron-3.5-lightning', main: 'nemotron-3.5-lightning', deep: 'qwen3.6-35b-a3b-max', vision: 'qwen3.6-35b-a3b-max', auto: 'auto' }
function pickModel(m, dflt) { const k = String(m || dflt || 'auto').toLowerCase(); return ROLES[k] || m }
async function chat(messages, maxTokens = 2048, timeoutS = 600, model) {
  const c = cfg()
  const t0 = Date.now()
  const r = await fetch(`${GATE}/v1/chat/completions`, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ model: model || c.alias || 'local', messages, max_tokens: maxTokens, stream: false }),
    signal: AbortSignal.timeout(timeoutS * 1000)
  })
  if (!r.ok) throw new Error(`local model HTTP ${r.status}: ${(await r.text()).slice(0, 300)}`)
  const j = await r.json()
  const text = (j.choices?.[0]?.message?.content || '').trim()
  const u = j.usage || {}
  const secs = Math.round((Date.now() - t0) / 100) / 10
  logUse({ tool: 'chat', model: c.alias, in: u.prompt_tokens || 0, out: u.completion_tokens || 0, secs })
  return { text, in: u.prompt_tokens || 0, out: u.completion_tokens || 0, secs, model: c.alias }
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
        files: { type: 'array', items: { type: 'string' }, description: 'Absolute Windows paths of files or folders to include (up to ~160K chars in total).' },
        system: { type: 'string', description: 'Optional system prompt.' },
        model: { type: 'string', description: 'Local model role: main/agent/careful = Nemotron 3.5 Lightning (default, ~39 tok/s, text only; good for web files, notes, shell chores), deep/vision = Qwen3.6 35B (images, 128K ctx; use it for Kotlin/Compose/Android code and for translations: in field tests it compiled where Nemotron failed and its Turkish/Persian were clearly better), fast/light = Qwen3.5-9B (small), auto = whatever is loaded. Switching models costs ~30-60 s load. Default: ask=auto, agent=agent.' },
        max_tokens: { type: 'integer', description: 'Answer length limit (default 2048).' }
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
        model: { type: 'string', description: 'Local model role: main/agent/careful = Nemotron 3.5 Lightning (default, ~39 tok/s, text only; good for web files, notes, shell chores), deep/vision = Qwen3.6 35B (images, 128K ctx; use it for Kotlin/Compose/Android code and for translations: in field tests it compiled where Nemotron failed and its Turkish/Persian were clearly better), fast/light = Qwen3.5-9B (small), auto = whatever is loaded. Switching models costs ~30-60 s load. Default: ask=auto, agent=agent.' },
        timeout_s: { type: 'integer', description: 'Default 480, max 1200. Short is better: split big jobs.' },
        idle_s: { type: 'integer', description: 'Stop after this many seconds without a tool call (default 240, max 600). Use ~420 for jobs that write a long file in one go.' }
      },
      required: ['task']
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
    const msgs = []
    msgs.push({ role: 'system', content: a.system || 'You are a precise assistant. Answer briefly and concretely. Use only facts present in the input. Copy names, identifiers, keys and numbers exactly as they appear in the input, in backticks. Never invent or guess identifiers; if something is not in the input, say "not found in input".' })
    let user = a.prompt
    if (inp.text) user = `${inp.text}\n\n===== TASK =====\n${a.prompt}`
    msgs.push({ role: 'user', content: user })
    const r = await chat(msgs, a.max_tokens || 2048, 600, pickModel(a.model, 'auto'))
    const notes = inp.notes.length ? `\n[input notes: ${inp.notes.join('; ')}]` : ''
    let check = ''
    if (inp.text) {
      const ids = [...new Set([...r.text.matchAll(/`([^`\n]{2,80})`/g)].map(m => m[1].trim()).concat([...r.text.matchAll(/\b[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)+\b/g)].map(m => m[0])))]
      const missing = ids.filter(x => !/^\d/.test(x) && !inp.text.includes(x)).slice(0, 12)
      if (missing.length) check = `\n[UNVERIFIED: not found verbatim in the input: ${missing.join(', ')}. Treat these as guesses.]`
      else if (ids.length) check = `\n[verified: ${ids.length} names found verbatim in the input]`
    }
    return r.text + notes + check + footer(r)
  }
  if (name === 'local_shell') {
    const cwd = a.cwd || path.join(ROOT, 'workspace')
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
        ], 1500)
        return head + s.text + footer(s)
      } catch (e) { return head + `[summary failed: ${e.message}]\n` + clip(r.out, max) }
    }
    return head + clip(r.out, max)
  }
  if (name === 'local_agent') {
    const cli = findPi()
    if (!cli) throw new Error('Pi is not installed (npm i -g @earendil-works/pi-coding-agent)')
    const c = cfg()
    const cwd = a.cwd || path.join(ROOT, 'workspace')
    const args = [cli, '--mode', 'json', '--no-session']
    const agentModel = pickModel(a.model, 'agent')
    if (c.alias) args.push('--provider', 'local', '--model', agentModel === 'auto' ? c.alias : agentModel)
    let dl = a.deliverable || []
    if (typeof dl === 'string') { try { dl = dl.trim().startsWith('[') ? JSON.parse(dl) : dl.split(/[;\n]/) } catch { dl = [dl] } }
    dl = [].concat(dl).map(x => String(x).trim()).filter(Boolean)
    const t0 = Date.now()
    const gitNew = () => { try { return new Set(execSync('git status --porcelain --untracked-files=all', { cwd, encoding: 'utf8', windowsHide: true, timeout: 20000 }).split(/\r?\n/).filter(l => l.startsWith('??')).map(l => l.slice(3).trim().replace(/^"|"$/g, ''))) } catch { return null } }
    const before = gitNew()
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
    const after = before ? gitNew() : null
    const norm = f => f.replace(/\\/g, '/').toLowerCase()
    const wanted = new Set(dl.map(f => norm(path.relative(cwd, path.isAbsolute(f) ? f : path.join(cwd, f)))))
    const extra = after ? [...after].filter(f => !before.has(f) && !wanted.has(norm(f))) : []
    const extraNote = extra.length ? `\nEXTRA FILES (not requested; review or delete): ${extra.slice(0, 15).join(', ')}` : ''
    return `${clip(final, 5000)}\n${verdict}${checkRes}${files}${extraNote}${tail}\n[local agent ${agentModel === 'auto' ? c.alias : agentModel}: ${r.secs}s, exit ${r.code}, tools: ${used}, ~${inTok} in / ${outTok} out tokens. Verify before trusting.]`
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
