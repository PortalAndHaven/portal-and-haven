# Roadmap

This file lists work that is planned but not yet part of a phase. The phases themselves are in the project plan.

## Later

### A command-line tool and an MCP server for Haven

Other programs must be able to start and follow sessions, the same way Nexus offers its command-line tool and its MCP server.

- **Example**: a trigger in another program starts a new session from a template, with values for its variables. For example, a new Jira ticket starts "Pick up Jira ticket" with the ticket number.
- **Command-line tool**: extend the existing `haven` tool with commands to start a session from a template, list sessions and read the state of a session.
- **MCP server**: offer the same actions as MCP tools, so that an AI agent can start a session or check its state.
- **Rules**: the security rules of the plan apply. A session only starts in an allowed project folder, Haven listens only on the Mac itself and on private addresses, and Haven never touches AI logins.

### Share a session with a different person

A Portal can be paired with more than one Haven. So a person can pair with the Haven of a colleague and open a session there.

- **Example**: a colleague pairs their Portal with your Haven. You then look at the same session together.
- **Open points**: the plan has one person for each Haven. A second person gets access to the files, the git identity and the logins on that Mac. The notifications go through the iCloud account of the owner.
