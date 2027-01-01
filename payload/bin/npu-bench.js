// NB_MODE=think (thinking on) or steps (step-by-step instruction) changes the run.
// npu-bench.js <label> <model> <out.jsonl> [url] | --check : side-job test for small models (summary, classify, extract, translate, rewrite, light logic) with checked answers, plus speed.
'use strict'
const fs = require('fs')
const has = (...w) => t => w.every(x => x instanceof RegExp ? x.test(t) : t.toLowerCase().includes(x.toLowerCase())), only = re => t => re.test(t.trim().replace(/[*`"]/g, '').replace(/\.$/, ''))
const js = f => t => { try { return f(JSON.parse(t.replace(/^```(json)?|```$/gm, '').trim())) } catch { return false } }
const MAIL = `Hi all, short update on the Ankara site. The new pump (type KX-40) arrived on Tuesday, but the flange is 2 mm too wide, so Murat sends it back to the supplier. The replacement comes on 14 March. Until then we run on the old pump at 60% load. Costs: the return is free, the express shipping of the new one is 185 euro and we pay it. Selin, please tell the customer that the start moves from 10 March to 17 March. Regards, Deniz`
const LOG = Array.from({ length: 60 }, (_, i) => `10:${String(i).padStart(2, '0')}:04 ${i === 41 ? 'ERROR db: connection refused (10.0.0.7:5432)' : i === 23 ? 'WARN cache: slow response 812 ms' : i === 42 ? 'ERROR api: order 8841 failed, database not available' : `INFO worker-${i % 4}: job ${1200 + i} finished`}`).join('\n')
const T = [
  ['cls1', 'classify', 'Classify the message as exactly one of: bug, feature, question, billing. Reply with the word only.\n"Since yesterday the export button does nothing when I click it, no file appears."', only(/^bug$/i)],
  ['cls2', 'classify', 'Classify the message as exactly one of: bug, feature, question, billing. Reply with the word only.\n"You charged my card twice in May."', only(/^billing$/i)],
  ['cls3', 'classify', 'Classify the message as exactly one of: bug, feature, question, billing. Reply with the word only.\n"It would be great if reports could be sent every Monday automatically."', only(/^feature$/i)],
  ['cls4', 'classify', 'Is the review positive, negative or mixed? Reply with the word only.\n"Great screen and battery, but the keyboard broke after two weeks and support never answered."', only(/^(mixed|negative)$/i)],
  ['ext1', 'extract', MAIL + '\n\nReturn only JSON with the keys: pump_type, return_reason, replacement_date, new_start_date, cost_eur (number).', js(j => j.pump_type === 'KX-40' && /wide|flange/i.test(j.return_reason) && /14/.test(j.replacement_date) && /17/.test(j.new_start_date) && j.cost_eur === 185)],
  ['ext2', 'extract', 'Return only a JSON array with all e-mail addresses in this text, in order, without duplicates:\n"Write to info@nord.example or to Ayse (ayse.k@nord.example). For invoices: billing@nord.example, copy to info@nord.example."', js(j => JSON.stringify(j) === '["info@nord.example","ayse.k@nord.example","billing@nord.example"]')],
  ['ext3', 'extract', LOG + '\n\nWhat is the cause of the failed order? Answer in one short sentence and name the address.', has('10.0.0.7')],
  ['ext4', 'extract', LOG + '\n\nHow many ERROR lines are there? Reply with the number only.', only(/^(2|two)$/i)],
  ['sum1', 'summarize', MAIL + '\n\nSummarize this in at most 2 sentences.', t => has(/17/, /pump/i)(t) && (t.match(/[.!?](\s|$)/g) || []).length <= 3 && t.length < 420],
  ['sum2', 'summarize', MAIL + '\n\nWho has to do what? One line per person, format "Name: task".', t => has(/Murat:.*(return|back|supplier)/i, /Selin:.*(customer|client)/i)(t)],
  ['sum3', 'summarize', 'Write a git commit title (max 60 characters, no quotes, title only) for this change:\n- if (age > 18) allow()\n+ if (age >= 18) allow()\n', t => t.trim().length <= 66 && /18|age/i.test(t) && !/\n/.test(t.trim())],
  ['rew1', 'rewrite', 'Make this polite and short (one sentence), keep the facts:\n"your invoice 4471 is wrong AGAIN. 320 not 230!!! fix it today"', t => has('4471', '320')(t) && !/!!/.test(t) && t.length < 320],
  ['rew2', 'rewrite', 'Correct the spelling and grammar. Output only the corrected sentence:\n"She dont has recieved the packages who was send yesterday."', has(/has(n't| not) received|did(n't| not) receive/i, /(that|which) were sent|sent yesterday/i)],
  ['tr1', 'translate', 'Translate to Turkish. Output only the translation:\n"The meeting is moved to Thursday at 3 pm. Please bring the signed contract."', has(/toplant/i, /perşembe/i, /(15|üç|saat 3|3['’]|3:00)/i, /imzal/i, /sözleşme|kontrat/i)],
  ['tr2', 'translate', 'Translate to English. Output only the translation:\n"Yarın elektrik kesintisi olacağı için sunucuları bu akşam kapatmamız gerekiyor."', has(/tomorrow/i, /power|electric/i, /server/i, /tonight|this evening/i, /shut|turn|power(ed)? (off|down)|close/i)],
  ['tr3', 'translate', 'Translate to Turkish. Output only the translation:\n"Do not open the cover while the machine is running."', has(/makine/i, /çalış/i, /kapa[ğk]/i, /açmayın|açma\b|açmayınız/i)],
  ['tr4', 'translate', 'Translate to German. Output only the translation:\n"The invoice must be paid within 14 days."', has(/Rechnung/, /14 Tage|14-tägig|vierzehn/i, /bezahl|beglichen|zahl/i)],
  ['log1', 'light logic', 'A train leaves at 14:50 and the trip takes 1 hour 25 minutes. When does it arrive? End with the time as HH:MM.', has('16:15')],
  ['log2', 'light logic', 'Shirts cost 20 euro. You get 25% off and then pay 2 euro shipping once. What do 3 shirts cost in total? End with the amount.', has(/47/)],
  ['log3', 'light logic', 'Tom is older than Ada. Ada is older than Kim. Leo is older than Tom. Who is the second oldest? End with the name.', t => /Tom\W*$/i.test(t.trim())],
  ['log4', 'light logic', 'What is 17 * 23? End with the number.', has('391')],
  ['log5', 'light logic', 'Which of these numbers is the largest: 9.11, 9.9, 9.101? Reply with the number only.', only(/^9\.9$/)]]
if (process.argv.includes('--check')) { console.log(T.length, 'items'); process.exit() }
;(async () => {
  const [, , label, model, out, url = 'http://127.0.0.1:8100'] = process.argv
  const ask = async (p, max, think) => { const t0 = Date.now(); const r = await fetch(url + '/v1/chat/completions', { method: 'POST', headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(300000), body: JSON.stringify({ model, messages: [...(process.env.NB_MODE === 'steps' ? [{ role: 'system', content: 'For calculations and logic: work in short numbered steps, check the result once, then give the final answer on the last line. For all other tasks: output only what is asked.' }] : []), { role: 'user', content: p }], max_tokens: process.env.NB_MODE ? 2000 : max, temperature: 0, chat_template_kwargs: { enable_thinking: process.env.NB_MODE === 'think' } }) }); const j = await r.json(); if (!r.ok) throw Error(JSON.stringify(j).slice(0, 160)); return { t: (j.choices[0].message.content || '').replace(/^[\s\S]*<\/think>/, '').trim(), n: j.usage.completion_tokens, pn: j.usage.prompt_tokens, s: (Date.now() - t0) / 1000 } }
  const save = o => { fs.appendFileSync(out, JSON.stringify({ label, ...o }) + '\n'); console.log(label, JSON.stringify(o).slice(0, 230)) }
  try { await ask('Hi', 5); const a = await ask('Write about the sea, 250 words.', 200), b = await ask(LOG.repeat(1) + '\nReply with OK.', 3); save({ id: 'speed', tokS: +(a.n / a.s).toFixed(1), readTokS: Math.round(b.pn / b.s) }) } catch (e) { save({ id: 'speed', err: String(e.message) }); return }
  for (const [id, cat, p, ok] of T) try { const r = await ask(p, 500); const g = !!ok(r.t); save({ id, cat, ok: g, s: +r.s.toFixed(1), n: r.n, ...(g ? {} : { got: r.t.slice(-150) }) }) } catch (e) { save({ id, cat, ok: false, err: String(e.message).slice(0, 120) }) }
  console.log('NPU DONE')
})()
