// test-proxy.js <listenPort> <upstreamPort> [json body to force] : stands in for the gate while a test model runs, so the bridge and the apps reach that model.
'use strict'
const http = require('http'); const lp = +process.argv[2], up = +process.argv[3], force = JSON.parse(process.argv[4] ? Buffer.from(process.argv[4], 'base64').toString() : '{}')
const ids = ['auto', 'qwen4-35b-a3b']
http.createServer((q, s) => {
  const j = o => { s.writeHead(200, { 'content-type': 'application/json' }); s.end(JSON.stringify(o)) }
  if (q.url === '/gate/status') return j({ modelUp: true, model: 'qwen4-35b-a3b', active: 0, idleSeconds: 0, idleMinutes: 30 })
  if (q.url === '/v1/models') return j({ object: 'list', data: ids.map(id => ({ id, object: 'model', owned_by: 'local' })) })
  const b = []; q.on('data', c => b.push(c)); q.on('end', () => {
    let body = Buffer.concat(b)
    if (/chat\/completions/.test(q.url)) try { const o = JSON.parse(body); Object.assign(o, force, { model: 'local', chat_template_kwargs: { ...(o.chat_template_kwargs || {}), ...(force.chat_template_kwargs || {}) } }); delete o.reasoning_effort; if (!(o.max_tokens <= 24000)) o.max_tokens = 24000; body = Buffer.from(JSON.stringify(o)) } catch {}
    const r = http.request({ host: '127.0.0.1', port: up, path: q.url, method: q.method, headers: { ...q.headers, host: `127.0.0.1:${up}`, 'content-length': body.length } }, u => { s.writeHead(u.statusCode, u.headers); u.pipe(s) })
    r.on('error', e => { s.writeHead(502); s.end(String(e.message)) }); s.on('close', () => r.destroy()); r.end(body)
  })
}).listen(lp, '127.0.0.1')
