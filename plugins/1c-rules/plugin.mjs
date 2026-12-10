import { spawn } from "node:child_process"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const pluginRoot = dirname(fileURLToPath(import.meta.url))
const script = join(pluginRoot, "scripts", "invoke-install.ps1")
const guard = join(pluginRoot, "hooks", "agent-guard.mjs")
// OpenCode / Kilo Code tool names → the shared hook tool names of agent-guard.
const GUARDED_TOOLS = { bash: "Bash", shell: "Bash", read: "Read", edit: "Edit", write: "Write", patch: "apply_patch" }

function hostTool() {
  if (process.env.KILO_CLI || process.env.KILOCODE) return "kilocode"
  return "opencode"
}

function runEnsure(projectRoot, tool) {
  return new Promise((resolve) => {
    const win = process.platform === "win32"
    const cmd = win ? "powershell.exe" : "pwsh"
    const args = ["-NoProfile"]
    if (win) args.push("-ExecutionPolicy", "Bypass")
    args.push("-File", script, "-Action", "ensure", "-Tool", tool, "-ProjectRoot", projectRoot)
    const child = spawn(cmd, args, { stdio: "ignore", windowsHide: true })
    child.on("error", () => resolve())
    child.on("exit", () => resolve())
  })
}

// 1C dangerous-command guard through the shared agent-guard (opt-in: .dev.env DANGEROUS_COMMANDS_HOOK=on).
// It acts only in a project with installed ai_rules_1c; resolves to the deny reason or "".
function runGuard(projectRoot, tool, payload) {
  return new Promise((resolve) => {
    const child = spawn("node", [guard, "--host", tool, "--plugin", "--guard-only"], { cwd: projectRoot, windowsHide: true })
    const chunks = []
    child.stdout.on("data", (chunk) => chunks.push(chunk))
    child.on("error", () => resolve(""))
    child.on("close", () => {
      try {
        const out = JSON.parse(Buffer.concat(chunks).toString("utf8").trim() || "{}")
        const decision = out.hookSpecificOutput?.permissionDecision
        resolve(decision === "deny" || decision === "ask" ? String(out.hookSpecificOutput.permissionDecisionReason || "[1c-safety]") : "")
      } catch { resolve("") }
    })
    child.stdin.on("error", () => {})
    child.stdin.end(JSON.stringify(payload))
  })
}

export const OneCRulesPlugin = async ({ directory }) => {
  const root = directory || process.cwd()
  return {
    event: async ({ event }) => {
      if (!event || event.type !== "session.created") return
      await runEnsure(root, hostTool())
    },
    "tool.execute.before": async (input, output) => {
      const toolName = GUARDED_TOOLS[String(input?.tool || "").toLowerCase()]
      if (!toolName) return
      const reason = await runGuard(root, hostTool(), {
        hook_event_name: "PreToolUse",
        session_id: input?.sessionID,
        cwd: root,
        tool_name: toolName,
        tool_input: output?.args || {},
      })
      if (reason) throw new Error(reason)
    },
  }
}

export default OneCRulesPlugin
