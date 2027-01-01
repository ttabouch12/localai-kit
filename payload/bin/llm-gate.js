// llm-gate v4: proxy + automatic model switching in front of llama-server or PolyStrata (profile key "engine").
// Clients use http://127.0.0.1:<port> (8089). The model server runs on <serverPort> (8090).
// - Request "model" = a profile alias  -> that model is loaded (the old one is stopped first).
// - Request "model" = "auto" (or unknown) -> stays on the loaded model; switches only when needed (images -> vision model).
// - First real request starts the model automatically; idle stop after <idleMinutes>.
// - /health, /v1/models, /gate/status answered without waking the model.
// - Also answers on Ollama's address (127.0.0.1:11434): /v1/* plus /api/tags, /api/show, /api/chat, /api/generate,
//   so apps with an "Ollama" setting work without any setup. Skipped when something else uses that port.
// - Profile keys: requestDefaults (used when the client sends nothing), requestForce (always), shortAnswer (used instead
//   of requestForce when the client allows fewer than 1024 tokens: too little room to think).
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

// ---- NPU side lane: model "npu" runs on the Intel AI Boost chip beside the main model; starts on demand, stops after 10 idle minutes
const NPU_PORT = 8100, NPU_IDS = ["npu", "qwen3-4b-npu"], npuReady = () => fs.existsSync(path.join(ROOT, "models", "Qwen3-4B-NPU", "openvino_model.bin"))
let npuLast = 0, npuActive = 0, npuStarting = null
const npuUp = () => new Promise((res) => { const q = http.get({ host: "127.0.0.1", port: NPU_PORT, path: "/v1/config", timeout: 1500 }, (s) => { let b = ""; s.on("data", (d) => { b += d }); s.on("end", () => res(/AVAILABLE/.test(b))) }); q.on("error", () => res(false)); q.on("timeout", () => { q.destroy(); res(false) }) })
const npuScript = (arg) => new Promise((r) => { const p = spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path.join(ROOT, "bin", "npu.ps1"), arg], { windowsHide: true, stdio: "ignore" }); p.on("exit", r); p.on("error", r) })
async function npuEnsure() {
  if (await npuUp()) return true
  if (!npuStarting) npuStarting = (async () => { log("starting npu model"); await npuScript("start"); for (let i = 0; i < 90; i++) { if (await npuUp()) return true; await new Promise((r) => setTimeout(r, 1000)) } return false })().finally(() => { npuStarting = null })
  return npuStarting
}
setInterval(async () => { if (npuLast && !npuActive && Date.now() - npuLast > 600000) { npuLast = 0; log("idle: stopping npu model"); await npuScript("stop") } }, 60000)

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

const handler = async (req, res) => {
  const url = req.url || "/"
  if (url === "/health") return json(res, 200, { status: "ok", gate: true })
  if (url === "/gate/status") return json(res, 200, { modelUp: await isUp(), model: cfg().alias, active, idleSeconds: Math.round((Date.now() - last) / 1000), idleMinutes: c.idleMinutes ?? 30, profiles: Object.keys(profiles()) })
  if (req.method === "GET" && (url === "/v1/models" || url === "/models")) {
    const data = [{ id: "auto", object: "model", owned_by: "local" }].concat(Object.keys(profiles()).map((id) => ({ id, object: "model", owned_by: "local" })))
    return json(res, 200, { object: "list", data })
  }
  let buf = await readBody(req)
  if (req.method === "POST" && buf.length < 400000) {
    let b = null; try { b = JSON.parse(buf.toString("utf8")) } catch {}
    if (b && NPU_IDS.includes(b.model)) {
      npuActive++; npuLast = Date.now(); let over = false; const fin = () => { if (!over) { over = true; npuActive--; npuLast = Date.now() } }; res.on("close", fin)
      if (!npuReady() || !(await npuEnsure())) { fin(); return json(res, 503, { error: { message: "NPU model did not start, see logs\\npu.log" } }) }
      b.model = "qwen3-4b-npu"; delete b.chat_template_kwargs; const d = Buffer.from(JSON.stringify(b))
      const q = http.request({ host: "127.0.0.1", port: NPU_PORT, path: url, method: "POST", headers: { "content-type": "application/json", "content-length": d.length } }, (r) => { res.writeHead(r.statusCode || 502, r.headers); r.pipe(res) })
      q.on("error", (e) => { if (!res.headersSent) json(res, 502, { error: { message: String(e) } }); else res.end() })
      return q.end(d)
    }
  }
  active++; last = Date.now()
  let finished = false
  const done = () => { if (!finished) { finished = true; active--; last = Date.now() } }
  res.on("close", done)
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
      const cap = body.max_completion_tokens || body.max_tokens
      const off = body.reasoning_effort === "none" || (body.chat_template_kwargs || {}).enable_thinking === false || (body.chat_template_kwargs || {}).reasoning_effort === "off"
      if (!req.headers["x-lai-raw"]) {
        const f = (pc.shortAnswer && (off || (cap > 0 && cap < 1024))) ? pc.shortAnswer : (pc.requestForce || {}), mine = body.chat_template_kwargs || {}
        Object.assign(body, f)
        if (f.chat_template_kwargs) body.chat_template_kwargs = { ...mine, ...f.chat_template_kwargs, ...(f === pc.requestForce && mine.reasoning_effort ? { reasoning_effort: mine.reasoning_effort } : {}) }
      }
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
}
http.createServer(handler).listen(PORT, "127.0.0.1", () => log(`gate v4 listening on ${PORT} -> ${UP}`))

// ---- Ollama-compatible address
const OLLAMA = 11434
function toOpenAI(b, gen) {
  const o = b.options || {}, out = { model: b.model, stream: b.stream !== false }
  const msgs = gen ? [...(b.system ? [{ role: "system", content: b.system }] : []), { role: "user", content: b.prompt || "", images: b.images }] : (b.messages || [])
  let n = 0, lastIds = []
  out.messages = msgs.map((m) => {
    if (m.role === "tool") return { role: "tool", content: String(m.content || ""), tool_call_id: m.tool_call_id || lastIds.shift() || "call_0" }
    const x = { role: m.role, content: m.content || "" }
    if (m.images && m.images.length) x.content = [{ type: "text", text: m.content || "" }, ...m.images.map((i) => ({ type: "image_url", image_url: { url: /^data:/.test(i) ? i : "data:image/png;base64," + i } }))]
    if (m.tool_calls) { x.tool_calls = m.tool_calls.map((t) => ({ id: t.id || "call_" + n++, type: "function", function: { name: t.function.name, arguments: typeof t.function.arguments === "string" ? t.function.arguments : JSON.stringify(t.function.arguments || {}) } })); lastIds = x.tool_calls.map((t) => t.id) }
    return x
  })
  if (b.tools) out.tools = b.tools
  if (o.num_predict > 0) out.max_tokens = o.num_predict
  for (const k of ["temperature", "top_p", "top_k", "stop"]) if (o[k] !== undefined) out[k] = o[k]
  if (b.format) out.response_format = b.format === "json" ? { type: "json_object" } : { type: "json_schema", json_schema: { name: "out", schema: b.format } }
  if (b.think === false) out.chat_template_kwargs = { enable_thinking: false }
  return out
}
function ollamaChat(body, gen, res) {
  const o = toOpenAI(body, gen), data = Buffer.from(JSON.stringify({ ...o, ...(o.stream ? { stream_options: { include_usage: true } } : {}) })), name = body.model || "auto"
  const line = (c, done, extra = {}) => JSON.stringify({ model: name, created_at: new Date().toISOString(), ...(gen ? { response: c.content || "" } : { message: { role: "assistant", content: c.content || "", ...(c.thinking ? { thinking: c.thinking } : {}), ...(c.tool_calls ? { tool_calls: c.tool_calls } : {}) } }), done, ...extra }) + "\n"
  const args = (s) => { try { return JSON.parse(s || "{}") } catch { return {} } }
  const end = (u) => ({ done_reason: "stop", prompt_eval_count: (u && u.prompt_tokens) || 0, eval_count: (u && u.completion_tokens) || 0 })
  const q = http.request({ host: "127.0.0.1", port: PORT, path: "/v1/chat/completions", method: "POST", headers: { "content-type": "application/json", "content-length": data.length } }, (r) => {
    r.setEncoding("utf8"); let buf = ""
    if (r.statusCode !== 200 || !o.stream) { r.on("data", (d) => { buf += d }); r.on("end", () => {
      let j; try { j = JSON.parse(buf) } catch { j = {} }
      if (r.statusCode !== 200) return json(res, r.statusCode || 502, { error: (j.error && j.error.message) || buf.slice(0, 300) })
      const m = j.choices[0].message; res.writeHead(200, { "content-type": "application/json" })
      res.end(line({ content: m.content, thinking: m.reasoning_content, tool_calls: m.tool_calls && m.tool_calls.map((t) => ({ id: t.id, function: { name: t.function.name, arguments: args(t.function.arguments) } })) }, true, end(j.usage)))
    }); return }
    res.writeHead(200, { "content-type": "application/x-ndjson" }); const calls = []; let usage
    r.on("data", (d) => { buf += d; let i; while ((i = buf.indexOf("\n")) >= 0) { const l = buf.slice(0, i).trim(); buf = buf.slice(i + 1); if (!l.startsWith("data:") || l.includes("[DONE]")) continue
      let j; try { j = JSON.parse(l.slice(5)) } catch { continue } if (j.usage) usage = j.usage
      const c = j.choices && j.choices[0] && j.choices[0].delta; if (!c) continue
      for (const t of c.tool_calls || []) { const k = calls[t.index || 0] = calls[t.index || 0] || { id: t.id, name: "", a: "" }; if (t.function) { k.name += t.function.name || ""; k.a += t.function.arguments || "" } }
      if (c.content || c.reasoning_content) res.write(line({ content: c.content, thinking: c.reasoning_content }, false)) } })
    r.on("end", () => { if (calls.length) res.write(line({ tool_calls: calls.filter(Boolean).map((k) => ({ id: k.id, function: { name: k.name, arguments: args(k.a) } })) }, false)); res.end(line({}, true, end(usage))) })
  })
  q.on("error", (e) => { if (!res.headersSent) json(res, 502, { error: String(e) }); else res.end() })
  res.on("close", () => q.destroy()); q.end(data)
}
const oServer = http.createServer(async (req, res) => {
  const p = (req.url || "/").split("?")[0], all = profiles()
  const info = (id) => ({ name: id, model: id, modified_at: "2026-12-26T00:00:00Z", size: 32000000000, digest: id, details: { format: "gguf", family: "qwen4", families: ["qwen4"], parameter_size: "35B", quantization_level: "IQ4_XS" } })
  if (p.startsWith("/v1/")) return handler(req, res)
  if (p === "/" ) { res.writeHead(200, { "content-type": "text/plain" }); return res.end("Ollama is running") }
  if (p === "/api/version") return json(res, 200, { version: "0.13.0" })
  if (p === "/api/tags") return json(res, 200, { models: Object.keys(all).map(info) })
  if (p === "/api/ps") return json(res, 200, { models: (await isUp()) ? [info(cfg().alias)] : [] })
  const body = await readBody(req).then((b) => { try { return JSON.parse(b.toString("utf8") || "{}") } catch { return {} } })
  if (p === "/api/show") { const pr = (all[body.model || body.name] || all[cfg().alias] || Object.values(all)[0]).p; return json(res, 200, { details: info(pr.alias).details, model_info: { "general.architecture": "qwen4", "qwen4.context_length": pr.ctx }, capabilities: ["completion", "tools", ...(pr.vision ? ["vision"] : [])] }) }
  if (p === "/api/chat" || p === "/api/generate") return ollamaChat(body, p === "/api/generate", res)
  if (p === "/api/pull") return json(res, 200, { status: "success" })
  json(res, 404, { error: "not supported by the LocalAI gate" })
})
oServer.on("error", (e) => log(`ollama address not used: ${e.code}`))
oServer.listen(OLLAMA, "127.0.0.1", () => log(`ollama address ${OLLAMA} ready`))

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