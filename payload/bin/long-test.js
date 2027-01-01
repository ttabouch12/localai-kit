// long-test.js: long-input check. ~95K tokens of varied log text with 3 facts hidden at 10%, 55% and 92%, one of them corrected later.
const base = process.argv[2] || 'http://127.0.0.1:8089', model = process.argv[3] || 'auto', N = +(process.argv[4] || 3300)
const w = ['cache', 'router', 'billing', 'search', 'mailer', 'auth', 'media', 'queue'], L = Array.from({ length: N }, (_, i) => `${String(i).padStart(5, '0')} ${w[(i * 7) % 8]}-${(i * 31) % 97} handled job ${(i * 7919) % 100003} in ${(i * 53) % 977} ms, retry=${i % 4}`)
L[Math.floor(N * .1)] = 'NOTE: the backup passphrase hint is "violet harbour".'
L[Math.floor(N * .55)] = 'NOTE: the maintenance window is Tuesday 03:30.'
L[Math.floor(N * .92)] = 'NOTE: correction, the maintenance window moved to Thursday 04:15.'
;(async () => {
  const t0 = Date.now(), r = await fetch(base + '/v1/chat/completions', { method: 'POST', headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(600000), body: JSON.stringify({ model, max_tokens: 6000, messages: [{ role: 'user', content: L.join('\n') + '\n\nWhat is the backup passphrase hint, and when is the maintenance window now? One line.' }] }) })
  const j = await r.json(); if (!r.ok) return console.log('ERR', JSON.stringify(j).slice(0, 300))
  const t = j.choices[0].message.content; console.log(`${j.usage.prompt_tokens} tokens in, ${Math.round((Date.now() - t0) / 1000)} s, ok=${/violet harbour/i.test(t) && /thursday/i.test(t) && /0?4:15/.test(t)}: ${t.slice(0, 200)}`)
})().catch(e => console.log('ERR', e.message))
