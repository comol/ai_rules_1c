import OneCRulesPlugin from "./plugin.mjs"

// OpenCode 1 and Kilo use server. OpenCode 2 uses setup on the same package entry.
export default {
  id: "1c-rules",
  server: OneCRulesPlugin,
  async setup(ctx) {
    const hooks = await OneCRulesPlugin({ directory: ctx.location.directory })
    const guard = await ctx.tool.hook("execute.before", (event) =>
      hooks["tool.execute.before"](event, { args: event.input })
    )

    const controller = new AbortController()
    const { signal } = controller
    async function watchSessions() {
      for await (const event of ctx.event.subscribe({ types: ["session.created"], signal })) {
        if (signal.aborted) break
        await hooks.event({ event })
      }
    }
    // The event stream lives until unload. Setup must return before the first session.
    watchSessions().catch((error) => {
      if (!signal.aborted) console.warn("[1c-rules] Session subscription failed", error)
    })
    return async () => {
      controller.abort()
      await guard.dispose()
    }
  },
}
