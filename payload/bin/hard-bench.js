// hard-bench.js <modes.json> <out.jsonl> | --check : hard quality test for local models. Every answer is computed by brute force or checked by code
// against a reference solution with random inputs. Fixed seeds, so every model gets the same problems. Resumes where it stopped.
// HB_SET=2 uses a second set of logic, planning, tracing and counting problems, to check that an improvement is real.
// Mode options: body, system (extra instruction), tools:true (the model may run JavaScript with a run_js tool).
'use strict'
const fs = require('fs'), vm = require('vm')
const rng = s => () => { s |= 0; s = s + 0x6D2B79F5 | 0; let t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296 }
const ri = (r, a, b) => a + Math.floor(r() * (b - a + 1)), pick = (r, a) => a[ri(r, 0, a.length - 1)]
const perms = a => a.length < 2 ? [a] : a.flatMap((x, i) => perms([...a.slice(0, i), ...a.slice(i + 1)]).map(p => [x, ...p]))
const Q = [], C = [], F = [], SET2 = process.env.HB_SET === '2', O = SET2 ? 50000 : 0
const add = (id, cat, prompt, want) => Q.push({ id, cat, prompt, want: String(want) })

// --- scheduling with 2 or 3 workers (exact search)
for (let s = 0, n = 0; n < 4; s++) { const r = rng(1000 + O + s), N = 8 + (n > 1), W = n === 3 ? 3 : 2, J = Array.from({ length: N }, (_, i) => ({ m: ri(r, 2, 9), d: Array.from({ length: i }, (_, k) => k).filter(() => r() < .28).slice(0, 3) }))
  let best = 1e9, greedy = 0
  const go = (t, run, done, left) => { const rem = left.reduce((a, k) => a + J[k].m, 0) + run.reduce((a, x) => a + x[1] - t, 0); if (t + Math.ceil(rem / W) >= best) return; if (!left.length && !run.length) { best = t; return }
    const ready = left.filter(k => J[k].d.every(x => done & 1 << x)); if (run.length < W) for (const k of ready) go(t, [...run, [k, t + J[k].m]], done, left.filter(x => x !== k))
    if (run.length) { const e = Math.min(...run.map(x => x[1])); go(e, run.filter(x => x[1] > e), run.filter(x => x[1] === e).reduce((a, x) => a | 1 << x[0], done), left) } }
  go(0, [], 0, J.map((_, i) => i))
  { let t = 0, run = [], done = 0, left = J.map((_, i) => i); while (left.length || run.length) { for (const k of left.filter(k => J[k].d.every(x => done & 1 << x))) if (run.length < W) { run.push([k, t + J[k].m]); left = left.filter(x => x !== k) } const e = Math.min(...run.map(x => x[1])); t = e; done = run.filter(x => x[1] === e).reduce((a, x) => a | 1 << x[0], done); run = run.filter(x => x[1] > e) } greedy = t }
  if (greedy === best) continue; n++ // keep only cases where the obvious order is wrong
  const nm = i => 'ABCDEFGHI'[i]; add('sched' + n, 'planning', `Jobs with their duration in minutes: ${J.map((j, i) => `${nm(i)}=${j.m}${j.d.length ? ' (after ' + j.d.map(nm).join(', ') + ')' : ''}`).join('; ')}. There are ${W} workers; each works on one job at a time and jobs cannot be interrupted or split. A job can start only when all jobs it comes after are finished. What is the shortest possible total time in minutes?`, best) }

// --- truth tellers and liars, 7 people, unique solution
for (let s = 0, n = 0; n < 4; s++) { const r = rng(5000 + O + s), P = [...'ABCDEFG'], st = P.map((p, i) => { const o = [0, 1, 2, 3, 4, 5, 6].filter(x => x !== i), a = pick(r, o), b = pick(r, o.filter(x => x !== a)), k = ri(r, 2, 5)
    return pick(r, [[`${P[a]} and ${P[b]} are the same type.`, v => v[a] === v[b]], [`Exactly ${k} of us tell the truth.`, v => v.filter(Boolean).length === k], [`${P[a]} is a liar or ${P[b]} tells the truth.`, v => !v[a] || v[b]], [`If ${P[a]} tells the truth, then ${P[b]} is a liar.`, v => !v[a] || !v[b]], [`At least ${k} of us are liars.`, v => v.filter(x => !x).length >= k], [`${P[a]} tells the truth and ${P[b]} is a liar.`, v => v[a] && !v[b]]]) })
  const sol = []; for (let m = 0; m < 128; m++) { const v = P.map((_, i) => !!(m >> i & 1)); if (st.every((x, i) => !!x[1](v) === v[i])) sol.push(v) }
  if (sol.length !== 1 || sol[0].filter(Boolean).length < 2) continue; n++
  add('liars' + n, 'logic', `Seven people, A to G. Each one always tells the truth or always lies.\n${st.map((x, i) => `${P[i]}: "${x[0]}"`).join('\n')}\nWho tells the truth? Give the letters in alphabetical order without spaces.`, P.filter((_, i) => sol[0][i]).join('')) }

// --- seating with 7 people, unique
for (let s = 0, n = 0; n < 3; s++) { const r = rng(9000 + O + s), P = [...'ABCDEFG'], t = perms(P)[ri(r, 0, 5039)], pos = x => t.indexOf(x), cs = []; let left = perms(P)
  for (let g = 0; g < 400 && left.length > 1 && cs.length < 9; g++) { const a = pick(r, P), b = pick(r, P.filter(x => x !== a)), c = pick(r, P.filter(x => x !== a && x !== b)), d = Math.abs(pos(a) - pos(b))
    const o = [[`There are exactly ${d - 1} people between ${a} and ${b}.`, p => Math.abs(p.indexOf(a) - p.indexOf(b)) === d, d > 1], [`${a} is somewhere left of ${b}.`, p => p.indexOf(a) < p.indexOf(b), pos(a) < pos(b)], [`${a} is not next to ${b}.`, p => Math.abs(p.indexOf(a) - p.indexOf(b)) > 1, d > 1], [`${b} is somewhere between ${a} and ${c}.`, p => (p.indexOf(a) - p.indexOf(b)) * (p.indexOf(c) - p.indexOf(b)) < 0, (pos(a) - pos(b)) * (pos(c) - pos(b)) < 0], [`${a} is not at either end.`, p => p.indexOf(a) % 6 !== 0, pos(a) % 6 !== 0]].filter(x => x[2])
    if (!o.length) continue; const k = pick(r, o), nl = left.filter(k[1]); if (nl.length < left.length) { cs.push(k[0]); left = nl } }
  if (left.length !== 1 || cs.length < 7) continue; n++
  add('seat' + n, 'logic', `A to G stand in a row, positions 1 to 7 from left to right.\n${cs.map(x => '- ' + x).join('\n')}\nGive the order from left to right, seven letters without spaces.`, left[0].join('')) }

// --- program tracing
const TR = [
  'const g=[3,1,4,1,5,9,2,6];let a=7;const out=[];\nfor(let i=0;i<20;i++){a=(a*g[i%8]+i)%23;if(a%3===0)out.push(a);else if(out.length&&a%5===0)out.shift();}\nconsole.log(out.join("-"));\nconsole.log(a);',
  'function h(n,d){if(n<=0)return d;return n%2?h(n-3,d+n):h(Math.floor(n/2)-1,d*2-1)}\nconst r=[];for(let k=10;k<=30;k+=5)r.push(h(k,1));\nconsole.log(r.join("-"));',
  'const q=[[0,0]];const seen=new Set(["0,0"]);let steps=0,last="";\nwhile(q.length&&steps<25){const [x,y]=q.shift();steps++;last=x+"/"+y;\nfor(const [dx,dy] of [[1,0],[0,2],[-1,1]]){const a=x+dx,b=y+dy,k=a+","+b;if(a>=0&&a<5&&b<6&&(a*b)%4!==3&&!seen.has(k)){seen.add(k);q.push([a,b])}}}\nconsole.log(last);console.log(seen.size);console.log(q.length);',
  'let s="abcab";for(let i=0;i<6;i++){const c=s.charCodeAt(i%s.length)-97;s=c===0?s.slice(1)+"c":c===1?s[s.length-1]+s:s.replace("c","ba");}\nconsole.log(s);console.log(s.length);']
if (SET2) TR.splice(0, 4,
  'let a=5,b=11,o=[];for(let i=1;i<=14;i++){[a,b]=[(b*3+i)%17,(a+b)%13];if((a^b)&1)o.unshift(a);else if(o.length>2)o.splice(1,1);}\nconsole.log(o.join(""));console.log(a*b);',
  'const f=(n,k)=>n<2?k:n%3===0?f(n/3,k+2):n%3===1?f(n-1,k*2):f(n+1,k-3);\nfor(const n of [14,25,47,80])console.log(f(n,4));',
  'const m=new Map();for(const c of "mississippi river"){m.set(c,(m.get(c)||0)+1);if(m.get(c)===3)m.delete(c);}\nconsole.log([...m.keys()].join(""));console.log([...m.values()].reduce((a,b)=>a*10+b,0));',
  'const s=[];for(const t of "7 3 - 4 * 9 2 / 1 + - 5 %".split(" ")){if(/\\d/.test(t))s.push(+t);else{const b=s.pop(),a=s.pop();s.push(t==="+"?a+b:t==="-"?a-b:t==="*"?a*b:t==="/"?Math.floor(a/b):a%b)}}\nconsole.log(s.length);console.log(s[0]);')
TR.forEach((code, i) => { const o = []; vm.runInNewContext(code, { console: { log: (...a) => o.push(a.join(' ')) } }, { timeout: 2000 }); add('trace' + (i + 1), 'code reading', 'What does this JavaScript print? Give the printed lines joined by commas, no spaces; keep every printed line exactly as it is printed.\n```js\n' + code + '\n```', o.join(',')) })

// --- counting
{ let n = 0; for (let i = 10000; i < 100000; i++) { const d = [...String(i)].map(Number); if (i % (SET2 ? 7 : 11) === 0 && d.reduce((a, b) => a + b) === (SET2 ? 23 : 20) && d[0] === d[4]) n++ } add('count1', 'maths', `How many five-digit numbers are divisible by ${SET2 ? 7 : 11}, have a digit sum of ${SET2 ? 23 : 20}, and have the same first and last digit?`, n) }
{ let n = 0; const S = new Set(perms([...(SET2 ? 'AABBBCD' : 'AABBCDE')]).map(p => p.join('')).filter(w => !/AA|BB/.test(w) && w.indexOf('C') < w.indexOf('D'))); add('count2', 'maths', `How many different 7-letter arrangements of the letters ${SET2 ? 'A, A, B, B, B, C, D' : 'A, A, B, B, C, D, E'} have no two equal letters next to each other and have C somewhere before D?`, S.size) }
{ const G = ['S..#....', '.#.#.##.', '.#...#..', '.####.#.', '......#.', '.##.#...', '...#..#.', '.#...#.G']; if (SET2) G.splice(0, 8, 'S#......', '.#.####.', '...#....', '##.#.##.', '...#.#..', '.###.#.#', '.....#..', '.##.##.G'); const q = [[0, 0, 0]], v = new Set(['0,0']); let d = -1; while (q.length) { const [x, y, k] = q.shift(); if (G[y][x] === 'G') { d = k; break } for (const [a, b] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) { const X = x + a, Y = y + b; if (G[Y]?.[X] && G[Y][X] !== '#' && !v.has(X + ',' + Y)) { v.add(X + ',' + Y); q.push([X, Y, k + 1]) } } }
  add('grid', 'planning', `Grid, '#' is a wall. Moves: up, down, left, right, one cell each.\n${G.join('\n')}\nWhat is the smallest number of moves from S to G?`, d) }

// --- logs
{ const r = rng(77), sv = ['api', 'auth', 'pay', 'mail'], L = Array.from({ length: 110 }, (_, i) => ({ t: 36000 + i * 7 + ri(r, 0, 5), s: pick(r, sv), c: pick(r, [200, 200, 200, 404, 500, 503]), ms: ri(r, 5, 990), u: 'u' + ri(r, 1, 9) })), hh = t => [t / 3600 | 0, (t / 60 | 0) % 60, t % 60].map(x => String(x).padStart(2, '0')).join(':'), txt = L.map(x => `${hh(x.t)} ${x.s} user=${x.u} status=${x.c} ms=${x.ms}`).join('\n')
  add('log1', 'reading', txt + '\n\nWhat is the sum of the ms values of all "pay" requests with status 500 or 503?', L.filter(x => x.s === 'pay' && x.c >= 500).reduce((a, x) => a + x.ms, 0))
  const by = {}; L.forEach(x => { if (x.c >= 400) by[x.u] = (by[x.u] || 0) + 1 }); const o = Object.entries(by).sort((a, b) => b[1] - a[1]); if (o[0][1] > o[1][1]) add('log2', 'reading', txt + '\n\nWhich user has the most requests with a status of 400 or higher, and how many? Answer as user:count, for example u5:12.', `${o[0][0]}:${o[0][1]}`)
  let run = 0, mx = 0; L.forEach(x => { run = x.c === 200 ? run + 1 : 0; mx = Math.max(mx, run) }); add('log3', 'reading', txt + '\n\nWhat is the length of the longest run of consecutive lines with status=200?', mx) }
const DOC = `RELAY X2 SERVICE MANUAL, rev. C
1. Power: 24 V DC, max 3.5 A. Fuse F1: 5 A slow.
2. The unit enters standby after 10 minutes without traffic. In standby the web page stays reachable.
3. Firmware 4.x: default address 192.168.10.1, user "service". From 4.6 on, the address is taken from DHCP; if no DHCP server answers within 60 s, the unit uses 192.168.10.1.
4. Factory reset: hold S2 for 8 s while powered. Units with serial numbers from 7000 on: hold S2 for 15 s. A reset does not delete the event log.
5. Channel limits: 8 channels; each EXT-4 board adds 4; at most two EXT-4 boards can be fitted.
6. Errata to rev. C: section 1, the fuse value is 4 A slow. Section 2, the standby time is 15 minutes from firmware 4.5 on.`
const d = (id, q, w) => add(id, 'documents', `${DOC}\n\nUse only this manual. If it does not say, answer NOTFOUND.\n${q}`, w)
d('doc1', 'A unit has serial number 7120 and firmware 4.7. How many seconds must S2 be held for a factory reset, and after how many minutes without traffic does it enter standby? Answer as seconds/minutes.', '15/15')
d('doc2', 'What is the password of the user "service"?', 'NOTFOUND')
d('doc3', 'How many channels does a unit with two EXT-4 boards have, and which fuse value in ampere is correct for F1? Answer as channels/ampere.', '16/4')
d('doc4', 'A unit with firmware 4.6 is connected to a network without a DHCP server. Which address does it have 30 seconds after power-on?', 'NOTFOUND')

// --- strict format
const words = t => t.trim().split(/\s+/)
F.push(['fmt1', 'Write one sentence about the sea with exactly 11 words. The letter "e" must not appear anywhere. Output only the sentence.', t => words(t).length === 11 && !/e/i.test(t) && /sea|ocean|wav|tid|salt|ship|sail|coast|water|fish|surf|shor/i.test(t)])
F.push(['fmt2', 'Output a JSON object and nothing else: key "primes" with all primes between 60 and 100 in descending order, key "sum" with their sum, key "label" with the word "primes" reversed in capital letters. No code fence.', t => { try { const j = JSON.parse(t); return JSON.stringify(Object.keys(j).sort()) === '["label","primes","sum"]' && j.primes.join() === '97,89,83,79,73,71,67,61' && j.sum === 620 && j.label === 'SEMIRP' } catch { return false } }])
F.push(['fmt3', 'Write exactly 5 lines. Line n must have exactly n words. Each line must start with a capital letter, all lines must start with different letters, and no punctuation is allowed. Topic: a storm. Output only the lines.', t => { const l = t.trim().split(/\r?\n/); return l.length === 5 && l.every((x, i) => words(x).length === i + 1 && /^[A-Z]/.test(x)) && new Set(l.map(x => x[0])).size === 5 && !/[.,;:!?"'\-–—*]/.test(t) }])

// --- code against a reference with random inputs
const eq = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const code = (name, spec, ref, gen, n = 300) => C.push({ id: 'code:' + name, name, spec, ref, test: f => { const r = rng(4242); for (let i = 0; i < n; i++) { const a = gen(r, i); const c = JSON.parse(JSON.stringify(a)); let x, y; try { x = ref(...a) } catch { x = 'THROW' } try { y = f(...c) } catch { y = 'THROW' } if (!eq(x, y)) return false } return true } })
code('globMatch', 'globMatch(pattern, path): true if the whole path matches. "?" matches one character except "/". "*" matches any number (also zero) of characters except "/". "**" matches any number of characters including "/". "[abc]" matches one of the listed characters, "[!abc]" one character that is not listed and is not "/". Any other character matches itself. Do not use external packages.',
  (p, s) => { const m = (i, j) => { if (i === p.length) return j === s.length; if (p[i] === '*') { const dd = p[i + 1] === '*', n = i + (dd ? 2 : 1); for (let k = j; ; k++) { if (m(n, k)) return true; if (k >= s.length || (!dd && s[k] === '/')) return false } } if (j >= s.length) return false; if (p[i] === '?') return s[j] !== '/' && m(i + 1, j + 1); if (p[i] === '[') { const e = p.indexOf(']', i), neg = p[i + 1] === '!', set = p.slice(i + 1 + neg, e), h = set.includes(s[j]); return (neg ? !h && s[j] !== '/' : h) && m(e + 1, j + 1) } return p[i] === s[j] && m(i + 1, j + 1) }; return m(0, 0) },
  r => [Array.from({ length: ri(r, 1, 5) }, () => pick(r, ['a', 'b', '/', '*', '**', '?', '[ab]', '[!a]', 'c', '.'])).join(''), Array.from({ length: ri(r, 0, 7) }, () => pick(r, ['a', 'b', 'c', '/', '.'])).join('')], 1500)
code('wrapText', 'wrapText(text, width): splits text into words at whitespace and returns an array of lines, each at most width characters, filling each line greedily with words separated by single spaces. A word longer than width is broken: if the current line is not empty, it is finished first, then the word is cut into pieces of exactly width characters; the last (shorter or equal) piece starts the next line and further words may follow it. Empty or blank text returns []. ',
  (t, w) => { const o = []; let c = ''; for (let x of t.split(/\s+/).filter(Boolean)) { if (x.length > w) { if (c) { o.push(c); c = '' } while (x.length > w) { o.push(x.slice(0, w)); x = x.slice(w) } c = x } else if (!c) c = x; else if (c.length + 1 + x.length <= w) c += ' ' + x; else { o.push(c); c = x } } if (c) o.push(c); return o },
  r => [Array.from({ length: ri(r, 0, 9) }, () => 'x'.repeat(ri(r, 1, 14)) + pick(r, [' ', '  ', '\n', '\t'])).join(''), ri(r, 3, 12)], 600)
code('topoOrder', 'topoOrder(edges): edges is an array of [before, after] string pairs, possibly with duplicates. Return all names in an order where "before" always comes earlier than "after"; whenever several names are possible, take the alphabetically smallest. If there is a cycle (also a self-loop), return null.',
  e => { const N = new Set(e.flat()), S = new Map([...N].map(n => [n, new Set()])); for (const [a, b] of e) S.get(b).add(a); const o = []; while (N.size) { const k = [...N].filter(n => [...S.get(n)].every(x => !N.has(x))).sort()[0]; if (k === undefined) return null; N.delete(k); o.push(k) } return o },
  r => { const L = [...'abcdefg'], cyc = r() < .3; return [Array.from({ length: ri(r, 0, 9) }, () => { const a = ri(r, 0, 6), b = ri(r, 0, 6); return cyc ? [L[a], L[b]] : a === b ? [L[0], L[6]] : [L[Math.min(a, b)], L[Math.max(a, b)]] })] }, 600)
code('nextRun', 'nextRun(cron, now): cron is "minute hour weekday". Each field is "*", a number, a list "1,5", a range "2-4", or "*/n" (every value divisible by n). Minutes 0-59, hours 0-23, weekdays 0-6 with 0 = Sunday. now is {w, h, m} (weekday, hour, minute). Return the first matching time strictly after now as {w, h, m} within the next 7 days (the same weekday and time one week later counts).',
  (c, now) => { const P = (f, n) => x => f.split(',').some(p => p === '*' || (p.startsWith('*/') ? x % +p.slice(2) === 0 : p.includes('-') ? x >= +p.split('-')[0] && x <= +p.split('-')[1] : x === +p)), [a, b, d2] = c.split(' ').map(f => P(f)); let t = now.w * 1440 + now.h * 60 + now.m; for (let i = 0; i < 10080; i++) { t = (t + 1) % 10080; const w = t / 1440 | 0, h = (t / 60 | 0) % 24, m = t % 60; if (a(m) && b(h) && d2(w)) return { w, h, m } } return null },
  r => { const f = (n) => pick(r, ['*', String(ri(r, 0, n)), [ri(r, 0, n), ri(r, 0, n)].join(','), (() => { const a = ri(r, 0, n - 1); return a + '-' + ri(r, a, n) })(), '*/' + ri(r, 2, 6)]); return [`${f(59)} ${f(23)} ${f(6)}`, { w: ri(r, 0, 6), h: ri(r, 0, 23), m: ri(r, 0, 59) }] }, 400)
code('applyPatch', 'applyPatch(doc, ops): returns a changed deep copy of the JSON value doc; doc must not be modified. ops is an array of {op, path, value}. path is like "/a/0/b"; in a path part "~1" means "/" and "~0" means "~". op "add": in an object sets the key; in an array inserts before that index, "-" appends, an index greater than the length is an error. op "remove": the target must exist. op "replace": the target must exist. Any error, including a missing parent, throws an Error. The path is never empty.',
  (doc0, ops) => { const doc = JSON.parse(JSON.stringify(doc0)); for (const { op, path, value } of ops) { const k = path.split('/').slice(1).map(x => x.replace(/~1/g, '/').replace(/~0/g, '~')), l = k.pop(); let t = doc; for (const x of k) { if (t === null || typeof t !== 'object' || !Object.prototype.hasOwnProperty.call(t, x) || (Array.isArray(t) && !/^\d+$/.test(x))) throw Error('p'); t = t[x] } if (t === null || typeof t !== 'object') throw Error('p'); const v = value === undefined ? undefined : JSON.parse(JSON.stringify(value)); if (Array.isArray(t)) { if (op === 'add' && l === '-') { t.push(v); continue } if (!/^(0|[1-9]\d*)$/.test(l)) throw Error('i'); const i = +l; if (op === 'add') { if (i > t.length) throw Error('i'); t.splice(i, 0, v) } else { if (i >= t.length) throw Error('i'); op === 'remove' ? t.splice(i, 1) : t[i] = v } } else if (op === 'add') t[l] = v; else { if (!Object.prototype.hasOwnProperty.call(t, l)) throw Error('k'); if (op === 'remove') delete t[l]; else t[l] = v } } return doc },
  r => [{ a: [1, { b: 2 }, 3], 'x/y': { '~k': 5 }, n: null }, Array.from({ length: ri(r, 1, 3) }, () => ({ op: pick(r, ['add', 'remove', 'replace']), path: pick(r, ['/a/0', '/a/1/b', '/a/-', '/a/3', '/a/4', '/x~1y/~0k', '/x~1y/q', '/n', '/n/z', '/c', '/a/1', '/a/1/c']), value: pick(r, [7, 'v', { z: [1] }, null]) }))], 1200)
code('minCost', 'minCost(jobs, days): jobs is an array of positive integers that must be done in the given order, at least one job per day, using exactly days days. The cost of a day is its largest job. Return the smallest possible total cost, or -1 if there are fewer jobs than days.',
  (J, D) => { if (J.length < D) return -1; const f = (i, d2) => { if (d2 === 1) return Math.max(...J.slice(i)); let b = 1e9, m = 0; for (let k = i; k <= J.length - d2; k++) { m = Math.max(m, J[k]); b = Math.min(b, m + f(k + 1, d2 - 1)) } return b }; return f(0, D) },
  r => [Array.from({ length: ri(r, 1, 9) }, () => ri(r, 1, 30)), ri(r, 1, 5)])

// --- find and fix
const fix = (name, bad, spec, ref, gen) => { code(name, `\u0000${spec}\n\`\`\`js\n${bad}\n\`\`\``, ref, gen, 600); C[C.length - 1].fix = true }
fix('rollingMax', 'function rollingMax(a, k) {\n  const q = [], out = []\n  for (let i = 0; i < a.length; i++) {\n    while (q.length && a[q[q.length - 1]] < a[i]) q.pop()\n    q.push(i)\n    if (q[0] < i - k) q.shift()\n    if (i >= k) out.push(a[q[0]])\n  }\n  return out\n}', 'rollingMax(a, k) should return the maximum of every window of k consecutive elements (k >= 1; fewer than k elements returns []). It gives wrong results.', (a, k) => { const o = []; for (let i = k; i <= a.length; i++) o.push(Math.max(...a.slice(i - k, i))); return o }, r => [Array.from({ length: ri(r, 0, 9) }, () => ri(r, -5, 9)), ri(r, 1, 4)])
fix('fmtBytes', 'function fmtBytes(n) {\n  const u = ["B", "KB", "MB", "GB"]\n  let i = 0\n  while (n > 1024 && i < u.length) { n /= 1024; i++ }\n  return n.toFixed(1) + " " + u[i]\n}', 'fmtBytes(n) should format a byte count with the largest unit (B, KB, MB, GB; factor 1024) that gives a value of at least 1, staying at GB for bigger values. B values have no decimals ("512 B"), all others exactly one decimal. If rounding gives 1024.0 and a bigger unit exists, use the bigger unit ("1.0 MB", not "1024.0 KB"). It gives wrong results.', n => { const u = ['B', 'KB', 'MB', 'GB']; let i = 0; while (i < 3 && (i ? +n.toFixed(1) : n) >= 1024) { n /= 1024; i++ } return (i ? n.toFixed(1) : String(n)) + ' ' + u[i] }, (r, i) => [[0, 1, 1023, 1024, 1025, 1048575, 1048576, 1073741823, 1099511627776, 1047552][i] ?? Math.floor(2 ** (r() * 42))])

const runCode = (name, text, test) => { const b = [...text.matchAll(/```(?:js|javascript)?\s*\n([\s\S]*?)```/g)].map(m => m[1]), c = b.length ? b.sort((a, z) => z.length - a.length)[0] : text
  try { const m = { exports: {} }, ctx = { module: m, exports: m.exports, console: { log() {} }, require: () => ({}), structuredClone }, f = vm.runInNewContext(c.replace(/^export (default )?/gm, '') + `\n;typeof ${name}==='function'?${name}:(module.exports.${name}||module.exports)`, ctx, { timeout: 3000 }); ctx.__f = f; ctx.__t = () => test(f); return !!vm.runInNewContext('__t()', ctx, { timeout: 20000 }) } catch { return false } }
const ITEMS = [...Q.map(q => ({ ...q, p: q.prompt + '\n\nEnd with exactly one line: ANSWER: <answer>' })), ...F.map(([id, p, ok]) => ({ id, cat: 'strict format', p, ok })), ...C.map(c => ({ id: c.id, cat: c.fix ? 'bug fixing' : 'coding', p: (c.fix ? 'Find and fix all bugs in this function. ' + c.spec.slice(1) + '\nReply with one js code block containing the complete corrected function.' : `Write this JavaScript function. ${c.spec}\nReply with one js code block containing only the function (plus helpers).`), ok: t => runCode(c.name, t, c.test) }))]
if (require.main === module && process.argv.includes('--check')) { for (const q of Q) console.log(q.id, q.cat, '=>', q.want); for (const c of C) { const bad = c.fix && runCode(c.name, '```js\n' + c.spec.split('```js\n')[1], c.test); console.log(c.id, 'reference ok:', c.test(c.ref), c.fix ? 'buggy version passes: ' + bad : '') } console.log('items', ITEMS.length); process.exit() }
const { spawnSync } = require('child_process'), PERM = process.allowedNodeEnvironmentFlags.has('--permission') ? ['--permission'] : []
const runJs = c => { const r = spawnSync(process.execPath, [...PERM, '-'], { input: String(c), timeout: 20000, encoding: 'utf8', windowsHide: true }); return ((r.stdout || '') + (r.stderr ? '\n[stderr] ' + r.stderr.slice(0, 600) : '') + (r.error ? '\n[stopped: ' + r.error.code + ']' : '')).trim().slice(0, 3000) || '(no output, use console.log)' }
const TOOL = [{ type: 'function', function: { name: 'run_js', description: 'Runs a JavaScript program with Node and returns what it prints with console.log. No files, no network. Use it to calculate, to search all possibilities, to run given code, and to test code you wrote.', parameters: { type: 'object', properties: { code: { type: 'string' } }, required: ['code'] } } }]
const norm = s => s.replace(/[*`'"\s$\\]/g, '').replace(/\.$/, '').toLowerCase(), same = (a, w) => norm(a) === norm(w) || (/^\d+$/.test(w) && (/^(\d+)(ms|minutes?|mins?|moves?|steps?|lines?)$/.exec(norm(a)) || [])[1] === w)
if (require.main !== module) module.exports = { ITEMS, same, runJs, TOOL }
else (async () => {
  const [, , mf, out] = process.argv, skip = (process.env.QB_SKIP || '').split(','), only = process.env.QB_ONLY ? process.env.QB_ONLY.split(',') : null
  const seen = new Set(fs.existsSync(out) ? fs.readFileSync(out, 'utf8').split('\n').filter(Boolean).map(l => { const j = JSON.parse(l); return j.label + '|' + j.id }) : [])
  for (const mode of JSON.parse(fs.readFileSync(mf, 'utf8').replace(/^\uFEFF/, ''))) for (const it of ITEMS) {
    if (seen.has(mode.label + '|' + it.id) || skip.includes(it.id) || (only && !only.includes(it.cat))) continue
    const t0 = Date.now(), rec = { label: mode.label, id: it.id, cat: it.cat }
    try {
      const messages = [...(mode.system ? [{ role: 'system', content: mode.system }] : []), { role: 'user', content: it.p }]; let m, j; rec.tok = 0; rec.calls = 0
      for (let turn = 0; turn < 10; turn++) {
        const r = await fetch((mode.url || 'http://127.0.0.1:8098') + '/v1/chat/completions', { method: 'POST', headers: { 'content-type': 'application/json', 'x-lai-raw': '1' }, signal: AbortSignal.timeout(900000), body: JSON.stringify({ model: mode.model || 'local', messages, stream: false, max_tokens: 16000, ...(mode.tools && turn < 9 ? { tools: TOOL } : {}), ...mode.body }) })
        j = await r.json(); if (!r.ok) throw new Error(JSON.stringify(j).slice(0, 200))
        m = j.choices[0].message; rec.tok += j.usage?.completion_tokens || 0
        if (!m.tool_calls?.length) break
        messages.push(m); for (const c of m.tool_calls) { rec.calls++; let code = ''; try { code = JSON.parse(c.function.arguments).code } catch {} messages.push({ role: 'tool', tool_call_id: c.id, content: runJs(code) }) }
      }
      const t = (m.content || '').replace(/^[\s\S]*<\/think>/, '').trim(); rec.fin = j.choices[0].finish_reason
      rec.ok = it.ok ? !!it.ok(t) : (() => { const a = [...t.matchAll(/ANSWER:\s*(.+)/gi)].pop(); return !!a && same(a[1], it.want) })(); if (!rec.ok) rec.got = t.slice(-140)
    } catch (e) { rec.ok = false; rec.err = String(e.message).slice(0, 160) }
    rec.s = Math.round((Date.now() - t0) / 1000); fs.appendFileSync(out, JSON.stringify(rec) + '\n'); console.log(rec.label, rec.id, rec.ok, rec.tok, rec.s + 's')
  }
  console.log('QB DONE')
})()
