// kit-bench.js <url> <label> <out.json> [--body <json>] [--speed-only] [--short] [--resume] [--time <max minutes>] : the short test the kit runs on every candidate model.
// Speed (reading and writing), then 18 checked questions: logic, planning, code reading, maths, log reading, documents, strict format, tool calls, coding and bug fixing.
// Every answer is calculated or checked by running the code. HB_SET=2 uses other logic, planning and maths questions.
'use strict'
const fs = require('fs'), { ITEMS, same } = require('./hard-bench.js')
const a = process.argv.slice(2), opt = n => { const i = a.indexOf(n); return i < 0 ? null : a[i + 1] }
const [url, label, out] = a, body = JSON.parse(opt('--body') ? fs.readFileSync(opt('--body'), 'utf8').replace(/^\uFEFF/, '') : '{}'), maxMs = (+opt('--time') || 15) * 60000
const QUICK = ['liars1', 'seat1', 'sched2', 'grid', 'trace1', 'trace2', 'count1', 'log1', 'doc1', 'doc4', 'fmt2', 'code:wrapText', 'code:topoOrder', 'code:minCost', 'code:rollingMax', 'code:fmtBytes']
const SHORT = ['liars1', 'sched2', 'trace1', 'count1', 'log1', 'doc1', 'code:wrapText', 'code:rollingMax', 'tool2'] // --short: half the test, used to compare settings
const fn = (name, description, props) => ({ type: 'function', function: { name, description, parameters: { type: 'object', properties: Object.fromEntries(Object.keys(props).map(k => [k, { type: props[k] }])), required: Object.keys(props) } } })
const TOOLS = [fn('read_file', 'Read a text file', { path: 'string' }), fn('run_command', 'Run a shell command', { command: 'string' }), fn('write_file', 'Write a text file', { path: 'string', content: 'string' })]
const post = async (b, ms) => { const r = await fetch(url + '/v1/chat/completions', { method: 'POST', headers: { 'content-type': 'application/json', 'x-lai-raw': '1' }, signal: AbortSignal.timeout(ms), body: JSON.stringify({ model: 'local', stream: false, ...body, ...b }) }); const j = await r.json(); if (!r.ok) throw Error(JSON.stringify(j).slice(0, 200)); return j }
const arg = (c, k) => { try { return String(JSON.parse(c.function.arguments)[k] || '') } catch { return '' } }
;(async () => {
  let res = { label, t: new Date().toISOString(), items: [] }; const t00 = Date.now(), resume = a.includes('--resume') && fs.existsSync(out)
  if (resume) { res = JSON.parse(fs.readFileSync(out, 'utf8')); delete res.crashed }
  const txt = Array.from({ length: 330 }, (_, i) => `${i} worker-${(i * 7) % 13} finished job ${(i * 7919) % 10007} in ${(i * 53) % 977} ms`).join('\n')
  if (!resume) try {
    await post({ messages: [{ role: 'user', content: 'Hi' }], max_tokens: 4 }, 600000)
    let t = Date.now(), j = await post({ messages: [{ role: 'user', content: txt + '\nReply with OK.' }], max_tokens: 1 }, 600000); res.readTps = Math.round(j.timings?.prompt_per_second || j.usage.prompt_tokens / ((Date.now() - t) / 1000))
    t = Date.now(); j = await post({ messages: [{ role: 'user', content: 'Write a JavaScript class for an LRU cache with get, set, delete and a time limit per entry, with comments.' }], max_tokens: 300 }, 600000); res.writeTps = +(j.timings?.predicted_per_second || j.usage.completion_tokens / ((Date.now() - t) / 1000)).toFixed(1)
    console.log(`  speed: reads ${res.readTps} tok/s, writes ${res.writeTps} tok/s`)
  } catch (e) { res.error = String(e.message).slice(0, 200); fs.writeFileSync(out, JSON.stringify(res)); console.log('  failed: ' + res.error); process.exit(1) }
  if (!a.includes('--speed-only')) {
    const cap = Math.max(3000, Math.min(8000, Math.round(res.writeTps * 120)))   // about 2 min per question at most
    const list = [...QUICK.map(id => ITEMS.find(x => x.id === id)).filter(Boolean),
      { id: 'tool1', cat: 'tool use', tool: async () => { const m = (await post({ messages: [{ role: 'user', content: 'Which version is set in C:/app/package.json? Use the tools.' }], tools: TOOLS, max_tokens: cap }, 300000)).choices[0].message, c = m.tool_calls?.[0]; return !!c && /package\.json/.test(arg(c, c.function.name === 'read_file' ? 'path' : 'command')) && c.function.name !== 'write_file' } },
      { id: 'tool2', cat: 'tool use', tool: async () => { const msgs = [{ role: 'user', content: 'Read C:/app/config.json, then write its port number plus 10 into C:/app/port.txt (the number only). Use the tools.' }]
        for (let i = 0; i < 4; i++) { const m = (await post({ messages: msgs, tools: TOOLS, max_tokens: cap }, 300000)).choices[0].message; if (!m.tool_calls?.length) return false; msgs.push(m)
          for (const c of m.tool_calls) { if (c.function.name === 'write_file') return /port\.txt/.test(arg(c, 'path')) && arg(c, 'content').trim() === '8097'; msgs.push({ role: 'tool', tool_call_id: c.id, content: c.function.name === 'read_file' ? '{"name":"demo","port":8087}' : 'ok' }) } } return false } }].filter(x => process.env.KB_ONLY ? process.env.KB_ONLY.split(',').includes(x.id) : !a.includes('--short') || SHORT.includes(x.id))
    for (const it of list) {
      if (res.items.some(x => x.id === it.id)) continue
      if (Date.now() - t00 > maxMs) { res.stoppedEarly = true; console.log('  time limit reached, the rest is skipped'); break }
      const t0 = Date.now(), r = { id: it.id, cat: it.cat, ok: false }
      try {
        if (it.tool) r.ok = await it.tool()
        else { const j = await post({ messages: [{ role: 'user', content: it.p }], max_tokens: cap }, 420000), t = (j.choices[0].message.content || '').replace(/^[\s\S]*<\/think>/, '').trim(); r.tok = j.usage?.completion_tokens
          r.ok = it.ok ? !!it.ok(t) : (() => { const x = [...t.matchAll(/ANSWER:\s*(.+)/gi)].pop(); return !!x && same(x[1], it.want) })(); if (j.choices[0].finish_reason === 'length') r.cut = true }
      } catch (e) { r.err = String(e.message).slice(0, 120); if (/fetch failed|ECONN|socket/i.test(r.err)) res.crashed = true }
      r.s = +((Date.now() - t0) / 1000).toFixed(1); res.items.push(r); console.log(`  ${r.ok ? 'pass' : 'FAIL'}  ${it.cat.padEnd(14)} ${it.id.padEnd(16)} ${r.s} s${r.cut ? ' (ran out of room)' : r.err ? ' (' + r.err + ')' : ''}`)
      if (res.crashed) { console.log('  the model server stopped during this question'); break }
    }
    res.total = list.length; res.passed = res.items.filter(x => x.ok).length; res.avgSec = +(res.items.reduce((n, x) => n + x.s, 0) / Math.max(1, res.items.length)).toFixed(1)
  }
  fs.writeFileSync(out, JSON.stringify(res, null, 1)); console.log(`  result: ${res.passed ?? '-'} of ${res.total ?? '-'} right, ${res.avgSec ?? '-'} s per answer`)
})()
