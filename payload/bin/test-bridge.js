// test-bridge.js: call localai-mcp.js tools directly over stdio (same protocol as the Claude app).
// usage: node test-bridge.js <tests.json> <out.json>
// tests.json: [{ "id": "web1", "tool": "local_web", "args": {...} }, ...]   (runs sequentially)
'use strict'
const { spawn } = require('child_process')
const fs = require('fs')
const path = require('path')
const tests = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const outFile = process.argv[3]
const env = { ...process.env, LOCALAI_DEADLINE_S: '3600' } // no job hand-off in tests: wait for the real result
const p = spawn(process.execPath, [path.join(__dirname, 'localai-mcp.js')], { env, stdio: ['pipe', 'pipe', 'inherit'] })
let buf = '', id = 0
const waiting = new Map()
p.stdout.on('data', d => {
  buf += d; let i
  while ((i = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, i); buf = buf.slice(i + 1)
    try { const m = JSON.parse(line); const w = waiting.get(m.id); if (w) { waiting.delete(m.id); w(m) } } catch {}
  }
})
function call(method, params) { return new Promise(res => { const n = ++id; waiting.set(n, res); p.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: n, method, params }) + '\n') }) }
;(async () => {
  await call('initialize', { protocolVersion: '2025-06-18' })
  const results = []
  for (const t of tests) {
    const t0 = Date.now()
    const r = await call('tools/call', { name: t.tool, arguments: t.args })
    const text = r.result ? r.result.content.map(c => c.text).join('\n') : JSON.stringify(r.error)
    const rec = { id: t.id, tool: t.tool, secs: Math.round((Date.now() - t0) / 1000), isError: !!(r.result && r.result.isError), text }
    results.push(rec)
    fs.writeFileSync(outFile, JSON.stringify(results, null, 2))
    console.log(`${rec.id}: ${rec.secs}s ${rec.isError ? 'ERROR' : 'ok'}`)
  }
  p.kill(); process.exit(0)
})()
