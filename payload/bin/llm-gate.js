// llm-gate: always-on tiny proxy in front of llama-server.
// Clients use http://127.0.0.1:<port> (8089). The model server runs on <serverPort> (8090).
// - First real request starts the model automatically (bin\start-llm.ps1).
// - After <idleMinutes> (default 30) with no requests, the model is stopped to free RAM/VRAM.
// - /health and /v1/models are answered here without waking the model.
// - GET /gate/status shows state. Started hidden at logon by the "LocalAI Gate" scheduled task.
const http = require("http")
const fs = require("fs")
const path = require("path")
const { spawn, execFile } = require("child_process")

const ROOT = path.resolve(__dirname, "..")
const cfg = () => JSON.parse(fs.readFileSync(path.join(ROOT, "config", "llm.json"), "utf8").replace(/^\uFEFF/, ""))
let c = cfg()
const PORT = c.port || 8089
const UP = c.serverPort || 8090
const idleMs = () => { try { c = cfg() } catch {} ; return (c.idleMinutes ?? 30) * 60000 }
const LOG = path.join(ROOT, "logs", "llm-gate.log")
const log = (m) => { try { fs.appendFileSync(LOG, `${new Date().toISOString()} ${m}\r\n`) } catch {} }

let active = 0, last = Date.now(), starting = null, wasUp = false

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
    log("starting model")
    starting = new Promise((res) => {
      const p = spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path.join(ROOT, "bin", "start-llm.ps1"), "-Background", "-IfNotRunning", "-Quiet"], { windowsHide: true, stdio: "ignore" })
      p.on("exit", (code) => { starting = null; log(`start exit ${code}`); res(code === 0) })
      p.on("error", (e) => { starting = null; log(`start error ${e}`); res(false) })
    })
  }
  return starting
}
function json(res, code, obj) { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(obj)) }

http.createServer(async (req, res) => {
  const url = req.url || "/"
  if (url === "/health") return json(res, 200, { status: "ok", gate: true })
  if (url === "/gate/status") return json(res, 200, { modelUp: await isUp(), active, idleSeconds: Math.round((Date.now() - last) / 1000), idleMinutes: c.idleMinutes ?? 30 })
  if (req.method === "GET" && (url === "/v1/models" || url === "/models")) {
    const id = c.alias || "local-model"
    return json(res, 200, { object: "list", data: [{ id, object: "model", owned_by: "local" }] })
  }
  active++; last = Date.now()
  let finished = false
  const done = () => { if (!finished) { finished = true; active--; last = Date.now() } }
  res.on("close", done)
  const ok = await ensureUp()
  if (!ok) { done(); return json(res, 503, { error: { message: "Local model failed to start. Run llm-serve to see why." } }) }
  const up = http.request({ host: "127.0.0.1", port: UP, path: url, method: req.method, headers: req.headers }, (r) => {
    res.writeHead(r.statusCode || 502, r.headers)
    r.pipe(res)
    r.on("end", done)
  })
  up.on("error", (e) => { if (!res.headersSent) res.writeHead(502); res.end(String(e)); done() })
  req.pipe(up)
}).listen(PORT, "127.0.0.1", () => log(`gate listening on ${PORT} -> ${UP}`))

setInterval(async () => {
  const u = await isUp()
  if (u && !wasUp) last = Date.now()          // model was just started (by anyone): count as activity
  wasUp = u
  if (u && active === 0 && !starting && Date.now() - last > idleMs()) {
    log("idle: stopping model")
    execFile("taskkill", ["/IM", "llama-server.exe", "/F"], { windowsHide: true }, () => {})
    wasUp = false
  }
}, 60000)
