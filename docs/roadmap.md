# Roadmap

This file lists the work that is planned after version 0.7.0, in its order. The order can still change. The phases themselves are in the project plan.

| Version | Work |
| --- | --- |
| 0.8.0 | Start a session from a different service, such as Jira |
| 0.8.x | Guides for the setup, and an overhaul of the GitHub page and its security |
| 0.9.0 | Codex and Gemini CLI in the tab "AI tools" of Haven |
| 0.9.x | TestFlight |
| 1.0.0 | The App Store |

A security review is part of each big new feature.

## Later: more for a shared session

Since version 0.7.0, a different person can look at a session. See "Share a session with a different person" in `docs/connection-design.md`.

- **Open points**: a person who can also type gets access to the files, the git identity and the logins on that Mac. Haven listens only on private addresses, so the two must be on the same network or VPN.

## 0.8.0: Start a session from a different service

A different service, such as Jira, cannot start a session by itself. Since version 0.3.0, a program on the Mac can do it with the `haven` tool or the MCP server. See "The commands and the MCP server" in `docs/haven-design.md`.

- **Example**: a new Jira ticket starts "Pick up Jira ticket" with the ticket number, with no program of the user that looks for new tickets.
- **Open points**: Haven listens only on the Mac itself and on private addresses. So a service on the internet cannot reach it.

## 0.9.0: Codex and Gemini CLI

The tab "AI tools" has a switch only for Claude Code. The drawing "Settings · AI tools · More AI tools" shows Codex and Gemini CLI as examples. Each one needs an adapter in the folder `Adapters`. Until then, the user can add `haven mcp` as an MCP server in such a tool.
