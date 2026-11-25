// LocalAI context plugin (experimental): gives OpenWork/OpenCode the same automatic context as the
// Claude Code hooks: memory + devices in the system prompt, router hints for IPs, and an action log.
import { Plugin } from "@opencode/plugin"
import { readFileSync, existsSync, appendFileSync } from "node:fs"
import net from "node:net"

const ROOT = "__ROOTF__"
const read = (p: string) => { try { return existsSync(p) ? readFileSync(p, "utf8") : "" } catch { return "" } }

function memoryBlock(): string {
  const lines = read(`${ROOT}/claude-home/memory.md`).split(/\r?\n/).filter(l => l.startsWith("- ") || l.startsWith("## "))
  if (!lines.some(l => l.startsWith("- "))) return "[memory] empty. Save lasting facts with: mem add <section> \"<text>\""
  return "[memory] (update: mem add <section> \"<text>\", mem forget <word>)\n" + lines.slice(0, 150).join("\n")
}
type Dev = { name: string; type: string; host?: string; serial?: string; user?: string }
function devices(): Dev[] {
  try { return (JSON.parse(read(`${ROOT}/config/devices.json`) || "{}").devices || []).filter((d: Dev) => !d.name.startsWith("_example")) } catch { return [] }
}
function devicesBlock(): string {
  const d = devices()
  if (!d.length) return "[devices] none registered. Use: dev connect <ip> [user]"
  return "[devices] (dev run <name> \"<cmd>\")\n" + d.map(x => `- ${x.name}: ${x.type} ${x.serial ?? x.host ?? ""}${x.user ? " user=" + x.user : ""}`).join("\n")
}
function probe(host: string, port: number, ms = 300): Promise<boolean> {
  return new Promise(res => {
    const s = net.connect({ host, port })
    const done = (ok: boolean) => { s.destroy(); res(ok) }
    s.setTimeout(ms, () => done(false)); s.once("connect", () => done(true)); s.once("error", () => done(false))
  })
}
async function hintsFor(text: string): Promise<string[]> {
  const hints: string[] = []
  const devs = devices()
  const ips = [...new Set(text.match(/\b\d{1,3}(?:\.\d{1,3}){3}\b/g) ?? [])].slice(0, 3)
  for (const ip of ips) {
    const d = devs.find(x => x.host === ip || (x.serial ?? "").startsWith(ip + ":"))
    if (d) { hints.push(`${ip} is registered device '${d.name}' (${d.type}${d.user ? ", user " + d.user : ""}). Use: dev run ${d.name} "<command>"`); continue }
    const [ssh, adb, tel] = await Promise.all([probe(ip, 22), probe(ip, 5555), probe(ip, 23)])
    const open = [ssh && "ssh:22", adb && "adb:5555", tel && "telnet:23"].filter(Boolean).join(", ") || "none of ssh/adb/telnet"
    hints.push(`${ip} is not registered (open: ${open}). First run: dev connect ${ip} [user]. NEED_USER -> ask the user for the username. NEED_KEY -> ask the user to run: dev keysetup <name>.`)
  }
  for (const d of devs) if (new RegExp(`\\b${d.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i").test(text) && !ips.includes(d.host ?? "")) hints.push(`'${d.name}' is a registered ${d.type} device. Use: dev run ${d.name} "<command>"`)
  const map: [RegExp, string][] = [
    [/\b(ssh|telnet|adb|android|phone|tablet|tv|raspberry|router|server|devices?)\b/i, "Device task: follow skill device-control; use the dev helper."],
    [/\b(docker|containers?|compose|images?)\b/i, "Docker task: follow skill docker-ops."],
    [/(https?:\/\/|www\.|\bwebsite\b|\bbrowse\b|\bsearch\b|\bonline\b|\blatest\b|\bnews\b)/i, "Web task: search with searxng tools, browse with playwright tools (skill web-browse)."],
    [/\b(word|docx|excel|xlsx|spreadsheet|powerpoint|pptx|slides?|deck|pdf)\b/i, "Document task: follow the matching skill (docx, xlsx, pptx, pdf)."],
    [/\b(every (day|hour|morning|night)|daily|hourly|remind|schedule|at \d{1,2}[:.]\d{2})\b/i, "Recurring/later task: follow skill schedule (lai-schedule)."],
    [/\b(remember|from now on|always use|never use)\b/i, "Lasting fact or preference? Save it: mem add <section> \"<text>\""],
  ]
  for (const [re, h] of map) if (re.test(text)) hints.push(h)
  return hints
}

export default Plugin.define({
  id: "localai-context",
  async setup(ctx: any) {
    const regs: any[] = []
    regs.push(await ctx.session.hook("context", (event: any) => {
      const now = new Date().toLocaleString()
      event.system.push({ type: "text", text: `[local context ${now}]\n${memoryBlock()}\n${devicesBlock()}` })
    }))
    regs.push(await ctx.session.hook("prompt", async (event: any) => {
      const t: string = event?.prompt?.text ?? ""
      if (!t) return
      const h = await hintsFor(t)
      if (h.length) event.prompt.text = `${t}\n\n[router hints]\n- ${h.join("\n- ")}`
    }))
    regs.push(await ctx.tool.hook("execute.after", (event: any) => {
      try {
        const what = JSON.stringify(event?.input ?? event?.tool ?? "").slice(0, 300)
        appendFileSync(`${ROOT}/logs/actions.log`, `${new Date().toISOString()} | openwork:${event?.tool ?? "tool"} | ${event?.status ?? ""} | ${what}\r\n`)
      } catch {}
    }))
    return () => regs.forEach(r => { try { r.dispose() } catch {} })
  },
})
