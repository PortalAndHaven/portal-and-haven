# Roadmap

This file lists the work that is planned after version 0.6.1, in its order. The order can still change. The phases themselves are in the project plan.

| Version | Work |
| --- | --- |
| 0.7.0 | Share a session with a different person |
| 0.8.0 | Start a session from a different service, such as Jira |
| 0.8.x | Guides for the setup, and an overhaul of the GitHub page and its security |
| 0.9.0 | Codex and Gemini CLI in the tab "AI tools" of Haven |
| 0.9.x | TestFlight |
| 1.0.0 | The App Store |

A security review is part of each big new feature.

## 0.7.0: Share a session with a different person

A Portal can be paired with more than one Haven. So a person can pair with the Haven of a colleague and open a session there.

- **Example**: a colleague pairs their Portal with your Haven. You then look at the same session together.
- **Open points**: the plan has one person for each Haven. A second person gets access to the files, the git identity and the logins on that Mac. The notifications go through the iCloud account of the owner.

## 0.8.0: Start a session from a different service

A different service, such as Jira, cannot start a session by itself. Since version 0.3.0, a program on the Mac can do it with the `haven` tool or the MCP server. See "The commands and the MCP server" in `docs/haven-design.md`.

- **Example**: a new Jira ticket starts "Pick up Jira ticket" with the ticket number, with no program of the user that looks for new tickets.
- **Open points**: Haven listens only on the Mac itself and on private addresses. So a service on the internet cannot reach it.

## 0.9.0: Codex and Gemini CLI

The tab "AI tools" has a switch only for Claude Code. The drawing "Settings · AI tools · More AI tools" shows Codex and Gemini CLI as examples. Each one needs an adapter in the folder `Adapters`. Until then, the user can add `haven mcp` as an MCP server in such a tool.
