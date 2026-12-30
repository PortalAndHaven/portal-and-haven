# Roadmap

This file lists the work that is planned after version 0.9.1, in its order. The order can still change.

| Version | Work |
| --- | --- |
| 0.9.x | TestFlight |
| 1.0.0 | The App Store |

A security review is part of each big new feature.

## Later: more for a shared session

Since version 0.7.0, a different person can look at a session.
- **Open points**: a person who can also type gets access to the files, the git identity and the logins on that Mac. Haven listens only on private addresses, so the two must be on the same network or VPN.

## Later: start a session from a different service

A different service, such as Jira, cannot start a session by itself. Since version 0.3.0, a program on the Mac can do it with the `haven` tool or the MCP server.
- **Example**: a new Jira ticket starts "Pick up Jira ticket" with the ticket number, with no program of the user that looks for new tickets.
- **Open points**: Haven listens only on the Mac itself and on private addresses. So a service on the internet cannot reach it.

## Later: more for an HTML file

Since version 0.8.0, the file viewer shows an HTML file as a page.
- **Open points**: a link to a different HTML file in the same folder, a video or a sound next to the page, and drawings in 3D.

## Later: more for the AI tools

Since version 0.9.0, Haven works with Codex and Antigravity CLI too, and since version 0.9.1 with OpenCode and Grok Build.
- **"Continue session" for Codex, Antigravity CLI, OpenCode and Grok Build**: Haven does not know the conversation of such a session.
- **A different AI tool**: it needs an adapter in the folder `Adapters`. Until then, the user can add `haven mcp` as an MCP server in such a tool. A tool that sends the program status of the terminal (OSC 7501) shows its state with no adapter.
