// update-models.mjs: refreshes models.json from Hugging Face (file names, sizes, checksums) and lists new popular models that nobody has rated yet.
// Runs every week in GitHub Actions; run it yourself with: node tools/update-models.mjs
import fs from 'node:fs'
const FILE = new URL('../models.json', import.meta.url), cat = JSON.parse(fs.readFileSync(FILE, 'utf8').replace(/^\uFEFF/, ''))
const get = async u => { for (let i = 0; i < 3; i++) { const r = await fetch(u, { headers: { 'user-agent': 'localai-kit' } }); if (r.ok) return r.json(); if (r.status < 500 && r.status !== 429) throw Error(`${r.status} ${u}`); await new Promise(s => setTimeout(s, 4000 * (i + 1))) } throw Error('no answer ' + u) }
const WANT = ['IQ2_M', 'Q2_K_XL', 'IQ3_XXS', 'Q3_K_XL', 'IQ4_XS', 'Q4_0', 'Q4_K_M', 'MXFP4', 'Q4_K_XL', 'Q5_K_XL', 'Q5_K_M', 'Q6_K_XL', 'Q6_K', 'Q8_0']
const SKIP = /mmproj|(^|[-_/])(mtp|draft|dflash|eagle|imatrix)/i
let bad = 0
for (const m of cat.models) try {
  const d = await get(`https://huggingface.co/api/models/${m.repo}?blobs=true`), g = {}
  for (const s of d.siblings) { if (!/\.gguf$/i.test(s.rfilename) || SKIP.test(s.rfilename)) continue
    const q = WANT.filter(w => new RegExp(`[-_.](UD-)?${w}(-\\d{5}-of-\\d{5})?\\.gguf$`, 'i').test(s.rfilename)).sort((a, b) => b.length - a.length)[0]; if (!q) continue
    (g[q] ||= []).push({ f: s.rfilename, size: s.size, sha: s.lfs?.sha256 }) }
  const qs = Object.entries(g).map(([q, fs_]) => { // keep one complete set of files per size: split sets need all their parts
    const sets = {}; for (const x of fs_) (sets[x.f.replace(/-\d{5}-of-\d{5}/, '')] ||= []).push(x)
    const s = Object.values(sets).sort((a, b) => b.reduce((n, x) => n + x.size, 0) - a.reduce((n, x) => n + x.size, 0))[0].sort((a, b) => a.f.localeCompare(b.f))
    return { q, sizeGB: +(s.reduce((n, x) => n + x.size, 0) / 2 ** 30).toFixed(1), files: s.map(x => x.f), sha256: s.map(x => x.sha) } }).filter(x => x.sizeGB > (m.totalB * 0.15)).sort((a, b) => a.sizeGB - b.sizeGB)
  if (!qs.length) throw Error('no usable files')
  m.quants = qs; m.downloads = d.downloads
  if (m.vision) { const p = d.siblings.filter(s => /mmproj/i.test(s.rfilename) && /\.gguf$/.test(s.rfilename)).sort((a, b) => (/BF16/i.test(b.rfilename) - /BF16/i.test(a.rfilename)) || a.size - b.size)[0]; m.mmproj = p ? p.rfilename : null }
  console.log('ok ', m.id, qs.map(x => `${x.q}:${x.sizeGB}`).join(' '))
} catch (e) { bad++; console.log('BAD', m.id, e.message) }
// new and popular, not in the list: offered as extra test candidates (-TryNew), never picked without a local test
const known = new Set(cat.models.map(m => m.repo.toLowerCase())), fresh = []
for (const a of ['unsloth', 'ggml-org']) for (const d of await get(`https://huggingface.co/api/models?author=${a}&filter=gguf&sort=createdAt&direction=-1&limit=60&expand[]=downloads&expand[]=createdAt&expand[]=gguf&expand[]=pipeline_tag`)) {
  if (known.has(d.id.toLowerCase()) || d.downloads < 100000 || Date.now() - new Date(d.createdAt) > 75 * 864e5 || /image|audio|speech|tts|embed|asr|ocr|video|flux|med/i.test(d.id + ' ' + d.pipeline_tag)) continue
  fresh.push({ repo: d.id, totalB: +((d.gguf?.total || 0) / 1e9).toFixed(1), downloads: d.downloads, created: d.createdAt.slice(0, 10) }) }
cat.untested = fresh.sort((a, b) => b.downloads - a.downloads).slice(0, 12); cat.updated = new Date().toISOString().slice(0, 10)
if (bad > cat.models.length / 3) { console.error('too many errors, file not changed'); process.exit(1) }
fs.writeFileSync(FILE, JSON.stringify(cat, null, 1) + '\n'); console.log('models', cat.models.length, 'problems', bad, 'new', fresh.map(x => x.repo).join(', '))
