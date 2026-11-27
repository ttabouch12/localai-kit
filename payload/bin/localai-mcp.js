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
const VERSION = '1.0.0'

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
async function chat(messages, maxTokens = 2048, timeoutS = 600) {
  const c = cfg()
  const t0 = Date.now()
  const r = await fetch(`${GATE}/v1/chat/completions`, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ model: c.alias || 'local', messages, max_tokens: maxTokens, stream: false }),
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
function run(cmd, args, { cwd, timeoutS = 300, env } = {}) {
  return new Promise(resolve => {
    const t0 = Date.now()
    let out = '', done = false
    const p = spawn(cmd, args, { cwd, env: env || process.env, windowsHide: true })
    p.stdout.on('data', d => { out += d; if (out.length > 4e6) out = out.slice(-2e6) })
    p.stderr.on('data', d => { out += d; if (out.length > 4e6) out = out.slice(-2e6) })
    const timer = setTimeout(() => {
      if (done) return
      out += `\n[timeout after ${timeoutS}s: killed]`
      try { execSync(`taskkill /PID ${p.pid} /T /F`, { stdio: 'ignore' }) } catch { try { p.kill() } catch {} }
    }, timeoutS * 1000)
    p.on('error', e => { out += `\n[spawn error: ${e.message}]` })
    p.on('close', code => { done = true; clearTimeout(timer); resolve({ out, code, secs: Math.round((Date.now() - t0) / 100) / 10 }) })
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
        max_tokens: { type: 'integer', description: 'Answer length limit (default 2048).' }
      },
      required: ['prompt']
    }
  },
  {
    name: 'local_shell',
    description: 'Run a PowerShell command on this Windows PC (no approval prompt). LocalAI helpers (dev, mem, llm-use, llm-status) are on PATH. Long output is cut to max_chars; set `summarize` to a question to have the local LLM condense long output instead, so only the summary comes back.',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string', description: 'PowerShell command or script.' },
        cwd: { type: 'string', description: 'Working folder (default C:\\LocalAI\\workspace).' },
        timeout_s: { type: 'integer', description: 'Default 300.' },
        max_chars: { type: 'integer', description: 'Output limit returned (default 6000).' },
        summarize: { type: 'string', description: 'If output is longer than max_chars, the local LLM answers this question about it.' }
      },
      required: ['command']
    }
  },
  {
    name: 'local_agent',
    description: 'Hand a whole multi-step task to the local agent (Pi on the local LLM): it can run commands, read and edit files, use git, docker, adb and ssh helpers on this PC, then reports back. Good for chores: collecting info, refactors in a repo, running and fixing tests, device checks. Slower than you (minutes), but costs no Claude tokens. Give a precise task and the folder.',
    inputSchema: {
      type: 'object',
      properties: {
        task: { type: 'string', description: 'The task, with clear done criteria and what to report.' },
        cwd: { type: 'string', description: 'Working folder (default C:\\LocalAI\\workspace).' },
        timeout_s: { type: 'integer', description: 'Default 900.' }
      },
      required: ['task']
    }
  },
  {
    name: 'local_status',
    description: 'Local LLM status: active model, whether it is loaded, and how many tokens were handled locally (saved from Claude).',
    inputSchema: { type: 'object', properties: {} }
  }
]

function footer(r) { return `\n\n[local ${r.model}: ${r.in} in / ${r.out} out tokens, ${r.secs}s]` }

async function callTool(name, a) {
  if (name === 'local_ask') {
    const inp = readInputs(a.files)
    const msgs = []
    msgs.push({ role: 'system', content: a.system || 'You are a precise assistant. Answer briefly and concretely. If the input does not contain the answer, say so.' })
    let user = a.prompt
    if (inp.text) user = `${inp.text}\n\n===== TASK =====\n${a.prompt}`
    msgs.push({ role: 'user', content: user })
    const r = await chat(msgs, a.max_tokens || 2048)
    const notes = inp.notes.length ? `\n[input notes: ${inp.notes.join('; ')}]` : ''
    return r.text + notes + footer(r)
  }
  if (name === 'local_shell') {
    const cwd = a.cwd || path.join(ROOT, 'workspace')
    const max = a.max_chars || 6000
    const pre = '[Console]::OutputEncoding=[Text.Encoding]::UTF8; $ProgressPreference="SilentlyContinue"; '
    const r = await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', pre + a.command],
      { cwd, timeoutS: a.timeout_s || 300, env: shellEnv() })
    logUse({ tool: 'shell', chars: r.out.length, secs: r.secs })
    const head = `exit ${r.code}, ${r.secs}s, ${r.out.length} chars\n`
    if (r.out.length > max && a.summarize) {
      try {
        const s = await chat([
          { role: 'system', content: 'You condense command output. Answer the question briefly. Quote exact error lines, names and numbers.' },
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
    if (c.alias) args.push('--provider', 'local', '--model', c.alias)
    args.push(a.task)
    const r = await run(process.execPath, args, { cwd, timeoutS: a.timeout_s || 900, env: shellEnv() })
    let final = '', tools = {}, inTok = 0, outTok = 0, err = ''
    for (const line of r.out.split(/\r?\n/)) {
      if (!line.startsWith('{')) continue
      let e; try { e = JSON.parse(line) } catch { continue }
      if (e.type === 'tool_execution_start') tools[e.toolName] = (tools[e.toolName] || 0) + 1
      if (e.type === 'message_end' && e.message?.role === 'assistant') {
        const t = (e.message.content || []).filter(b => b.type === 'text').map(b => b.text).join('\n').trim()
        if (t) final = t
        const u = e.message.usage || {}
        inTok += u.input || 0; outTok += u.output || 0
        if (e.message.stopReason === 'error') err = e.message.errorMessage || 'error'
      }
    }
    logUse({ tool: 'agent', model: c.alias, in: inTok, out: outTok, secs: r.secs })
    const used = Object.entries(tools).map(([k, v]) => `${k} x${v}`).join(', ') || 'none'
    if (!final) final = err ? `Agent error: ${err}` : `No final answer. Last output:\n${clip(r.out.replace(/^\{.*$/gm, ''), 2000)}`
    return `${clip(final, 6000)}\n\n[local agent ${c.alias}: ${r.secs}s, exit ${r.code}, tools: ${used}, ~${inTok} in / ${outTok} out tokens]`
  }
  if (name === 'local_status') {
    const c = cfg()
    let up = 'unknown'
    try { const g = await (await fetch(`${GATE}/gate/status`, { signal: AbortSignal.timeout(3000) })).json(); up = JSON.stringify(g) } catch {
      try { up = (await fetch(`${GATE}/health`, { signal: AbortSignal.timeout(3000) })).ok ? 'up' : 'down' } catch { up = 'down (gate not running)' }
    }
    let tin = 0, tout = 0, calls = 0, today = 0
    const d0 = new Date().toISOString().slice(0, 10)
    try {
      for (const l of fs.readFileSync(LOG, 'utf8').split('\n')) {
        if (!l) continue
        const e = JSON.parse(l); if (e.tool === 'shell') continue
        calls++; tin += e.in || 0; tout += e.out || 0; if ((e.t || '').startsWith(d0)) today += (e.in || 0) + (e.out || 0)
      }
    } catch {}
    return `model: ${c.alias} (profile ${c.profile || '-'}, ctx ${c.ctx})\nserver: ${up}\nhandled locally: ${calls} calls, ${tin} in + ${tout} out tokens total, ${today} today`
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
        const text = await callTool(params.name, params.arguments || {})
        return send({ jsonrpc: '2.0', id, result: { content: [{ type: 'text', text }] } })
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
