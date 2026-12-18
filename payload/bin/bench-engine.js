// bench-engine.js <baseUrl> <model> <label> <outFile.jsonl>
// Same requests for any OpenAI-compatible engine: prefill speed (long prompt, 1 token out),
// generation speed (code answer, 512 tokens), and 3 quick correctness checks.
'use strict'
const fs = require('fs')
const [base, model, label, out] = process.argv.slice(2)
async function chat(messages, max_tokens, extra = {}) {
  const t0 = Date.now()
  const r = await fetch(`${base}/v1/chat/completions`, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ model, messages, max_tokens, stream: false, temperature: 0.2, ...extra }), signal: AbortSignal.timeout(900000) })
  const j = await r.json()
  if (!r.ok) throw new Error(JSON.stringify(j).slice(0, 300))
  return { secs: (Date.now() - t0) / 1000, text: (j.choices?.[0]?.message?.content || '').trim(), u: j.usage || {}, timings: j.timings }
}
;(async () => {
  const res = { label, model, t: new Date().toISOString() }
  // warm-up (load, first-call overhead)
  await chat([{ role: 'user', content: 'Say ok.' }], 8)
  // prefill: ~6K-token log, 1 token out
  const log = Array.from({ length: 300 }, (_, i) => `2026-12-01T08:${String(i % 60).padStart(2, '0')}:00 INFO [svc${i % 7}] request ${i} handled in ${(i * 37) % 400} ms by worker ${(i * 13) % 9}`).join('\n')
  const p = await chat([{ role: 'user', content: `${log}\n\nHow many lines are there? Answer with one number.` }], 1)
  res.prefillTokens = p.u.prompt_tokens; res.prefillSecs = +p.secs.toFixed(1); res.prefillTps = Math.round(p.u.prompt_tokens / p.secs)
  // generation: code answer
  const g = await chat([{ role: 'user', content: 'Write a complete Node.js Express REST API for a todo list with GET, POST, PUT, DELETE routes, input validation and error handling. Code only.' }], 512, { ignore_eos: true })
  res.genTokens = g.u.completion_tokens; res.genSecs = +g.secs.toFixed(1); res.genTps = +(g.u.completion_tokens / g.secs).toFixed(1)
  if (g.timings && g.timings.predicted_per_second) res.genTpsServer = +g.timings.predicted_per_second.toFixed(1)
  // correctness
  const q = [
    ['ages', 'Ali is 3 years older than Bora. In 5 years the sum of their ages will be 41. How old is Ali now? End with: ANSWER: <number>', /ANSWER:\s*\**17\b/],
    ['time', 'A train leaves at 09:47. The trip takes 2 h 38 min and it is delayed 17 minutes. When does it arrive? End with: ANSWER: HH:MM', /ANSWER:\s*\**12:42/],
    ['order', 'Five servers A, B, C, D, E restart one at a time. A first, E last. A before C, C before D, D before B. Full order? End with: ANSWER: <five letters>', /ANSWER:\s*\**ACDBE/]
  ]
  res.correct = 0
  for (const [id, prompt, re] of q) { const a = await chat([{ role: 'user', content: prompt }], 1500); if (re.test(a.text)) res.correct++; else res['wrong_' + id] = a.text.slice(-120) }
  fs.appendFileSync(out, JSON.stringify(res) + '\n')
  console.log(JSON.stringify(res))
})().catch(e => { console.log('ERROR ' + e.message); fs.appendFileSync(out, JSON.stringify({ label, model, error: e.message }) + '\n') })
