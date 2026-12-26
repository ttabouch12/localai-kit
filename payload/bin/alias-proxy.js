// alias-proxy.js <listenPort> <upstreamPort> : test helper. Forwards OpenAI requests to another engine with thinking switched off,
// and answers the gate's status/model endpoints so the agent bridge can be tested against that engine.
'use strict'
const http = require('http'); const [lp, up] = process.argv.slice(2).map(Number)
const ids = ['auto', 'qwen3.6-35b-a3b-max', 'nemotron-3.5-lightning', 'qwen4-35b-a3b']
http.createServer((q, s) => {
  const j = o => { s.writeHead(200, { 'content-type': 'application/json' }); s.end(JSON.stringify(o)) }
  if (q.url === '/gate/status') return j({ modelUp: true, model: 'qwen3.6-35b-a3b-max', active: 0, idleSeconds: 0, idleMinutes: 30 })
  if (q.url === '/v1/models') return j({ object: 'list', data: ids.map(id => ({ id, object: 'model', owned_by: 'local' })) })
  const b = []; q.on('data', c => b.push(c)); q.on('end', () => {
    let body = Buffer.concat(b)
    if (/chat\/completions/.test(q.url)) try { const o = JSON.parse(body); o.chat_template_kwargs = { ...(o.chat_template_kwargs || {}), enable_thinking: false }; delete o.reasoning_effort; o.model = 'local'; if (!(o.max_tokens <= 12000)) o.max_tokens = 12000; body = Buffer.from(JSON.stringify(o)) } catch {}
    const r = http.request({ host: '127.0.0.1', port: up, path: q.url, method: q.method, headers: { ...q.headers, host: `127.0.0.1:${up}`, 'content-length': body.length } }, u => { s.writeHead(u.statusCode, u.headers); u.pipe(s) })
    r.on('error', e => { s.writeHead(502); s.end(String(e.message)) }); s.on('close', () => r.destroy()); r.end(body)
  })
}).listen(lp, '127.0.0.1')
