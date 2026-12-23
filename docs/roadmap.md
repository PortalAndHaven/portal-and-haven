# Roadmap

This file lists work that is planned but not yet part of a phase. The phases themselves are in the project plan.

## Later

### A web address that starts a session

A different service, such as Jira, cannot start a session by itself. Since version 0.3.0, a program on the Mac can do it with the `haven` tool or the MCP server. See "The commands and the MCP server" in `docs/haven-design.md`.

- **Example**: a new Jira ticket starts "Pick up Jira ticket" with the ticket number, with no program of the user that looks for new tickets.
- **Open points**: Haven listens only on the Mac itself and on private addresses. So a service on the internet cannot reach it.

### Switches for more AI tools

The tab "AI tools" has a switch only for Claude Code. The drawing "Settings · AI tools · More AI tools" shows Codex and Gemini CLI as examples. Each one needs an adapter in the folder `Adapters`. Until then, the user can add `haven mcp` as an MCP server in such a tool.

### Share a session with a different person

A Portal can be paired with more than one Haven. So a person can pair with the Haven of a colleague and open a session there.

- **Example**: a colleague pairs their Portal with your Haven. You then look at the same session together.
- **Open points**: the plan has one person for each Haven. A second person gets access to the files, the git identity and the logins on that Mac. The notifications go through the iCloud account of the owner.
