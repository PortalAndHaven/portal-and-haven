// Haven added this file, so OpenCode can use Haven for you, for example to start a session and to follow it.
// Haven removes it again when you turn OpenCode off in Haven's settings, under AI tools.

// OpenCode uses each tool without a question, unless a rule says "ask". So these rules let it ask you before
// it uses Haven to start, type, change or remove something. Your own rules come after them and win.
const rules = [
  { action: "{{haven}}_*", resource: "*", effect: "ask" },
  { action: "{{haven}}_list_*", resource: "*", effect: "allow" },
  { action: "{{haven}}_read_session", resource: "*", effect: "allow" },
  { action: "{{haven}}_wait_for_session", resource: "*", effect: "allow" },
]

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
    await ctx.agent.transform((agents) => {
      for (const agent of agents.list()) {
        agents.update(agent.id, (changed) => {
          const afterTheStandardRule = changed.permissions.findIndex((rule) => rule.action === "*") + 1
          changed.permissions.splice(afterTheStandardRule, 0, ...rules)
        })
      }
    })
  },
}
