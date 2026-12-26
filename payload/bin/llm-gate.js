// llm-gate v3: proxy + automatic model switching in front of llama-server or PolyStrata (profile key "engine").
// Clients use http://127.0.0.1:<port> (8089). The model server runs on <serverPort> (8090).
// - Request "model" = a profile alias  -> that model is loaded (the old one is stopped first).
// - Request "model" = "auto" (or unknown) -> stays on the loaded model; switches only when needed (images -> vision model).
// - First real request starts the model automatically; idle stop after <idleMinutes>.
// - /health, /v1/models, /gate/status answered without waking the model.
const http = require("http")
const fs = require("fs")
const path = require("path")
const { spawn, execFile } = require("child_process")

const ROOT = path.resolve(__dirname, "..")
const LLM = path.join(ROOT, "config", "llm.json")
const PROF = path.join(ROOT, "config", "profiles")
const rj = (f) => JSON.parse(fs.readFileSync(f, "utf8").replace(/^\uFEFF/, ""))
const cfg = () => rj(LLM)
let c = cfg()
const PORT = c.port || 8089
const UP = c.serverPort || 8090
const AGENT_DEFAULT = "qwen4-35b-a3b"   // main model; the gate returns to it after an idle stop (fallback: active/first profile)
const idleMs = () => { try { c = cfg() } catch {} ; return (c.idleMinutes ?? 30) * 60000 }
const LOG = path.join(ROOT, "logs", "llm-gate.log")
const log = (m) => { try { fs.appendFileSync(LOG, `${new Date().toISOString()} ${m}\r\n`) } catch {} }

const profiles = () => {
  const out = {}
  try { for (const f of fs.readdirSync(PROF)) if (f.endsWith(".json")) { try { const p = rj(path.join(PROF, f)); if (p.alias && fs.existsSync(p.model)) out[p.alias] = { file: path.join(PROF, f), p } } catch {} } } catch {}
  return out
}

// stop whichever engine is running (llama-server or PolyStrata)
const stopModel = () => new Promise((r) => execFile("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path.join(ROOT, "bin", "stop-llm.ps1")], { windowsHide: true }, () => r()))

let active = 0, last = Date.now(), starting = null, wasUp = false, switching = Promise.resolve()

function isUp() {
  return new Promise((res) => {
    const q = http.get({ host: "127.0.0.1", port: UP, path: "/health", timeout: 1500 }, (s) => { s.resume(); res(s.statusCode === 200) })
    q.on("error", () => res(false))
    q.on("timeout", () => { q.destroy(); res(false) })
  })
}
async function ensureUp() {
  if (await isUp()) return true
  if (!starting) {
    log("starting model " + (cfg().alias || ""))
    starting = new Promise((res) => {
      const p = spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path.join(ROOT, "bin", "start-llm.ps1"), "-Background", "-IfNotRunning", "-Quiet"], { windowsHide: true, stdio: "ignore" })
      p.on("exit", (code) => { starting = null; log(`start exit ${code}`); res(code === 0) })
      p.on("error", (e) => { starting = null; log(`start error ${e}`); res(false) })
    })
  }
  return starting
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
// switch the loaded model to profile alias; serialised, waits for other in-flight requests
function switchTo(alias) {
  switching = switching.then(async () => {
    c = cfg()
    if (c.alias === alias) return
    const pr = profiles()[alias]
    if (!pr) return
    for (let i = 0; i < 240 && active > 1; i++) await sleep(500)   // active includes the caller
    log(`switch ${c.alias} -> ${alias}`)
    await stopModel()
    await sleep(1500)
    fs.copyFileSync(pr.file, LLM)
    c = cfg(); wasUp = false
  }).catch((e) => log("switch error " + e))
  return switching
}
// pick a profile alias for a request body
function route(model, body) {
  const all = profiles()
  const cur = cfg().alias
  const msgs = JSON.stringify((body && body.messages) || "")
  const needsVision = /"type":"(image_url|input_image|image)"/.test(msgs)
  if (model && all[model] && (!needsVision || all[model].p.vision)) return model
  if (needsVision) {
    const cands = Object.values(all).filter((x) => x.p.vision && x.p.mmproj && fs.existsSync(x.p.mmproj))
    if (cands.some((x) => x.p.alias === cur)) return cur
    const pick = cands.find((x) => x.p.alias === "qwen3.6-35b-a3b-max") || cands[0]
    if (pick) return pick.p.alias
  }
  if (all[cur] && model === "auto" && (starting || true) ) { /* sticky: keep what is loaded */ }
  return all[cur] ? cur : (all[AGENT_DEFAULT] ? AGENT_DEFAULT : Object.keys(all)[0])
}
function json(res, code, obj) { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(obj)) }
function readBody(req) { return new Promise((r) => { const b = []; req.on("data", (d) => b.push(d)); req.on("end", () => r(Buffer.concat(b))); req.on("error", () => r(Buffer.alloc(0))) }) }

http.createServer(async (req, res) => {
  const url = req.url || "/"
  if (url === "/health") return json(res, 200, { status: "ok", gate: true })
  if (url === "/gate/status") return json(res, 200, { modelUp: await isUp(), model: cfg().alias, active, idleSeconds: Math.round((Date.now() - last) / 1000), idleMinutes: c.idleMinutes ?? 30, profiles: Object.keys(profiles()) })
  if (req.method === "GET" && (url === "/v1/models" || url === "/models")) {
    const data = [{ id: "auto", object: "model", owned_by: "local" }].concat(Object.keys(profiles()).map((id) => ({ id, object: "model", owned_by: "local" })))
    return json(res, 200, { object: "list", data })
  }
  active++; last = Date.now()
  let finished = false
  const done = () => { if (!finished) { finished = true; active--; last = Date.now() } }
  res.on("close", done)
  let buf = await readBody(req)
  let headers = Object.assign({}, req.headers)
  if (req.method === "POST" && /\/(chat\/completions|completions|responses|messages)$/.test(url.split("?")[0])) {
    try {
      const body = JSON.parse(buf.toString("utf8"))
      const hdr = req.headers["x-lai-model"]
      const want = route(hdr || body.model, body)
      if (want && want !== cfg().alias) await switchTo(want)
      body.model = cfg().alias || body.model
      // per-profile request defaults (thinking off for Qwen4) and answer cap
      const pc = cfg()
      for (const [k, v] of Object.entries(pc.requestDefaults || {})) if (body[k] === undefined) body[k] = v
      if (pc.maxTokens && body.max_tokens > pc.maxTokens) body.max_tokens = pc.maxTokens
      buf = Buffer.from(JSON.stringify(body))
    } catch (e) { log("route error " + e) }
  }
  delete headers["transfer-encoding"]; headers["content-length"] = String(buf.length)
  const ok = await ensureUp()
  if (!ok) { done(); return json(res, 503, { error: { message: "Local model failed to start. Run llm-serve to see why." } }) }
  const up = http.request({ host: "127.0.0.1", port: UP, path: url, method: req.method, headers }, (r) => {
    res.writeHead(r.statusCode || 502, r.headers)
    r.pipe(res)
    r.on("end", done)
  })
  up.on("error", (e) => { if (!res.headersSent) res.writeHead(502); res.end(String(e)); done() })
  up.end(buf)
}).listen(PORT, "127.0.0.1", () => log(`gate v3 listening on ${PORT} -> ${UP}`))

setInterval(async () => {
  const u = await isUp()
  if (u && !wasUp) last = Date.now()
  wasUp = u
  if (u && active === 0 && !starting && Date.now() - last > idleMs()) {
    log("idle: stopping model")
    await stopModel()
    wasUp = false
    // next "auto" request starts on the main model again, not on the last special-purpose one
    const d = profiles()[AGENT_DEFAULT]
    if (d && active === 0 && cfg().alias !== AGENT_DEFAULT) { try { fs.copyFileSync(d.file, LLM); c = cfg() } catch (e) { log("default error " + e) } }
  }
}, 60000)