// Haven added this file, so OpenCode can use Haven for you, for example to start a session and to follow it.
// Haven removes it again when you turn OpenCode off in Haven's settings, under AI tools.
export default {
  id: "{{haven}}",
  async setup(ctx) {
    await ctx.mcp.transform((servers) => {
      servers.set("{{haven}}", {
        type: "local",
        command: ["{{tool}}", "mcp"],
        // One background program of OpenCode works for all sessions, with the variables of the session that
        // started it. Without this, Haven would take each session for that one.
        environment: { HAVEN_SESSION: "" },
      })
    })
  },
}
