# Decisions

Each line is one decision with its reason. The newest decision is at the bottom.

| Date | Decision | Reason |
| --- | --- | --- |
| 2026-12-03 | The GitHub account `RoodFruit` owns the organization `PortalAndHaven`. | The same account owns `NexusLocal`. |
| 2026-12-03 | The organization uses the Standard terms of GitHub. | `NexusLocal` uses the same terms. A change to the Corporate terms stays possible. |
| 2026-12-03 | The repository is named `portal-and-haven`. | One repository holds the two apps and the code that they share. |
| 2026-12-03 | The organization and the repository use the same settings as `NexusLocal` and `NexusLocal/nexus`. | One way of work for all projects of Rood Fruit B.V. |
| 2026-12-03 | Each member of the organization must use two-factor login. | Same as `NexusLocal`. |
| 2026-12-03 | The security set "Moat baseline" applies to each new repository. | It turns on secret scanning with push protection, Dependabot alerts and security updates, and private reports of vulnerabilities. |
| 2026-12-03 | Each GitHub action must use a full commit hash. | A tag can move to different code. A commit hash cannot. |
| 2026-12-03 | A workflow on a pull request from an outside contributor waits for approval each time. | A workflow of a stranger must not run without a check. |
| 2026-12-03 | The rule "Protect main" applies to the default branch: no delete, no force push, a linear history and signed commits. | Same as `NexusLocal/nexus`. |
| 2026-12-03 | Releases are immutable. | Nobody can change a release after its publication. |
| 2026-12-03 | CI uses the runner label `xcode-27`, which GitHub hosts. | Nexus uses the same runner. It needs no setup. |
| 2026-12-03 | The license is MIT with copyright Rood Fruit B.V. | Same as Nexus. |
| 2026-12-03 | The design of the session keeper in `docs/keeper-design.md` is approved. | It is the base for phase 0. |
| 2026-12-03 | The keeper tracks the screen with libghostty-vt 1.0.2. | It is the same engine as the Ghostty terminal and as Portal. Its C interface is stable. |
| 2026-12-03 | The keeper is written in Swift and calls the library through its C interface. | Same language as Nexus. |
| 2026-12-03 | The names are `haven` for the command-line tool, `haven-keeper` for the process of one session and `HavenKit` for the shared package. | They follow the layout of Nexus. |
| 2026-12-03 | A connected terminal answers the questions of the program. The keeper answers only when no client is connected. | The program gets one answer, and it is the answer of the real terminal when there is one. |
| 2026-12-03 | The session takes the size of the client that typed last. | One session has one size at a time. |
| 2026-12-03 | The Pencil design files are in the folder `designs` of the project. Git ignores that folder. | The designs stay next to the code, but they are not part of the public repository. |
| 2026-12-03 | The sockets and the logs of the sessions are in `~/.haven`. | A socket path has a maximum of 104 bytes on macOS, so the path must be short. |
| 2026-12-03 | A keeper keeps a maximum of 10 MB of scrollback for each session. | It is the limit that Ghostty uses. A keeper with a full scrollback uses about 19 MB of memory. |
| 2026-12-03 | The tests with the real Claude Code only run on request. | They need a Mac with Claude Code and a login, and CI does not have that. |
| 2026-12-03 | `haven attach` gets no guard process that cleans the window after a kill or a crash. The command `reset` repairs such a window. | Portal replaces this tool in phase 1. |
| 2026-12-03 | Phase 0 is done: each item of the acceptance checklist passes. | The results are in `docs/keeper-test-notes.md`. |
