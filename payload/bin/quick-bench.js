// quick-bench.js <runs.json> : fast A/B of model servers. Same requests, timed client-side by streaming, so engines compare fairly.
// runs.json: [{label, exe, cwd, args, port, env, url?, model?, body?}]; url = already running server (not started or stopped here).
'use strict'
const fs = require('fs'), path = require('path'), { spawn, execFileSync } = require('child_process')
const LOGS = 'C:\\LocalAI\\logs', OUT = path.join(LOGS, 'quick.jsonl')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const sh = c => { try { return execFileSync('powershell.exe', ['-NoProfile', '-Command', c], { windowsHide: true, timeout: 30000 }).toString().trim() } catch { return '' } }
async function ask(base, run, content, max_tokens, extra = {}) {
  const t0 = performance.now(); let first = 0, last = 0, text = '', think = 0, usage = null, buf = ''
  const r = await fetch(base + '/v1/chat/completions', { method: 'POST', headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(300000),
    body: JSON.stringify({ model: run.model || 'local', messages: [{ role: 'user', content }], max_tokens, temperature: 0.2, stream: true, stream_options: { include_usage: true }, ...(run.body || {}), ...extra }) })
  if (!r.ok) throw new Error(`${r.status} ${(await r.text()).slice(0, 250)}`)
  const dec = new TextDecoder()
  for await (const c of r.body) {
    buf += dec.decode(c, { stream: true }); let i
    while ((i = buf.indexOf('\n')) >= 0) {
      const l = buf.slice(0, i).trim(); buf = buf.slice(i + 1)
      if (!l.startsWith('data:') || l.includes('[DONE]')) continue
      let j; try { j = JSON.parse(l.slice(5)) } catch { continue }
      if (j.usage) usage = j.usage
      const d = j.choices?.[0]?.delta; const s = d?.content || d?.reasoning_content || d?.reasoning
      if (s) { last = performance.now(); if (!first) first = last; if (d.content) text += d.content; else think += s.length }
    }
  }
  const n = usage?.completion_tokens || 0, p = usage?.prompt_tokens || 0
  return { text, think, n, p, read: p / ((first - t0) / 1000), write: (n - 1) / ((last - first) / 1000), secs: (performance.now() - t0) / 1000 }
}
const LOG = Array.from({ length: 300 }, (_, i) => `2026-12-01T08:${String(i % 60).padStart(2, '0')}:00 INFO [svc${i % 7}] request ${i} handled in ${(i * 37) % 400} ms by worker ${(i * 13) % 9}`).join('\n')
const CODE = 'Write a complete Node.js Express REST API for a todo list with GET, POST, PUT, DELETE routes, input validation, error handling and a test file. Code only.'
const CHECKS = [
  ['Ali is 3 years older than Bora. In 5 years the sum of their ages will be 41. How old is Ali now? End with: ANSWER: <number>', /ANSWER:\s*\**17\b/],
  ['A train leaves at 09:47. The trip takes 2 h 38 min and it is delayed 17 minutes. When does it arrive? End with: ANSWER: HH:MM', /ANSWER:\s*\**12:42/],
  ['Five servers A, B, C, D, E restart one at a time. A first, E last. A before C, C before D, D before B. Full order? End with: ANSWER: <five letters>', /ANSWER:\s*\**ACDBE/]]
const r1 = x => Number.isFinite(x) ? +x.toFixed(1) : null
;(async () => {
  for (const run of JSON.parse(fs.readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, ''))) {
    const base = run.url || `http://127.0.0.1:${run.port || 8095}`, res = { label: run.label, t: new Date().toISOString() }
    let p, dead = false, fd; const lf = path.join(LOGS, 'quick-server.log')
    try {
      const t0 = Date.now()
      if (!run.url) { fd = fs.openSync(lf, 'w'); p = spawn(run.exe, run.args.map(String), { cwd: run.cwd, env: { ...process.env, ...(run.env || {}) }, windowsHide: true, stdio: ['ignore', fd, fd] }); p.on('exit', () => { dead = true }); p.on('error', () => { dead = true }) }
      for (;;) {
        if (dead) throw new Error('exited: ' + fs.readFileSync(lf, 'utf8').slice(-500))
        if (Date.now() - t0 > 300000) throw new Error('load timeout')
        try { const h = await fetch(base + '/health', { signal: AbortSignal.timeout(3000) }); if (h.ok) break } catch {}
        await sleep(1000)
      }
      res.loadS = Math.round((Date.now() - t0) / 1000)
      await ask(base, run, 'Say ok.', 8)
      const L = await ask(base, run, `${LOG}\n\nSummarize this log in detail.`, 150); res.promptTok = L.p; res.read = r1(L.read); res.write12k = r1(L.write)
      const C = await ask(base, run, CODE, 400); res.writeCode = r1(C.write); res.codeTok = C.n; res.thinkChars = C.think
      res.vram = +sh('nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits'); res.freeRamMB = +sh('[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)')
      res.correct = 0; for (const [q, re] of CHECKS) if (re.test((await ask(base, run, q, 1200)).text)) res.correct++
    } catch (e) { res.error = String(e.message).slice(-500) }
    if (p && !dead) { p.kill(); for (let i = 0; i < 40 && !dead; i++) await sleep(500) }
    if (fd) fs.closeSync(fd)
    fs.appendFileSync(OUT, JSON.stringify(res) + '\n'); console.log(JSON.stringify(res)); await sleep(3000)
  }
  console.log('QUICK DONE')
})()
