# Roadmap

This file lists the work that is planned after version 0.7.0, in its order. The order can still change. The phases themselves are in the project plan.

| Version | Work |
| --- | --- |
| 0.8.0 | Guides for the setup, and an overhaul of the GitHub page and its security |
| 0.8.x | HTML files as a page in the file viewer of the iPhone and the iPad |
| 0.8.x | Install Haven and Portal with Homebrew |
| 0.9.0 | Codex and Gemini CLI in the tab "AI tools" of Haven |
| 0.9.x | TestFlight |
| 1.0.0 | The App Store |

A security review is part of each big new feature. When Portal for the iPhone and the iPad is in the App Store, the table "Download" in `README.md` gets the link to it on the same day.

## Later: more for a shared session

Since version 0.7.0, a different person can look at a session. See "Share a session with a different person" in `docs/connection-design.md`.

- **Open points**: a person who can also type gets access to the files, the git identity and the logins on that Mac. Haven listens only on private addresses, so the two must be on the same network or VPN.

## Later: start a session from a different service

A different service, such as Jira, cannot start a session by itself. Since version 0.3.0, a program on the Mac can do it with the `haven` tool or the MCP server. See "The commands and the MCP server" in `docs/haven-design.md`.

- **Example**: a new Jira ticket starts "Pick up Jira ticket" with the ticket number, with no program of the user that looks for new tickets.
- **Open points**: Haven listens only on the Mac itself and on private addresses. So a service on the internet cannot reach it.

## 0.8.x: HTML files in the file viewer

The file viewer shows Markdown, CSV and JSON in "Preview". An HTML file shows only its text. It gets a "Preview" too, so a page that Claude Code made can be seen on the iPhone and the iPad.

- **The rule**: it shows a file and is no browser. The scripts in the file run, and the page has no internet. When a file needs something from the internet, such as a chart library, a bar says so and the user can turn the internet on for that page.
- **Open points**: a security check of the preview, and files in the folder next to the HTML file, such as an image or a style sheet.

## 0.9.0: Codex and Gemini CLI

The tab "AI tools" has a switch only for Claude Code. The drawing "Settings · AI tools · More AI tools" shows Codex and Gemini CLI as examples. Each one needs an adapter in the folder `Adapters`. Until then, the user can add `haven mcp` as an MCP server in such a tool.
