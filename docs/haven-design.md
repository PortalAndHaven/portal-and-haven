# Design of Haven for phase 1

Status: approved on 5 December 2026.
Scope: phase 1 only. Haven and Portal run on one Mac. No network, no pairing and no iPhone.

## The job

In phase 1 Haven does four things:

1. It keeps the list of projects and the list of sessions.
2. It starts a session, follows it and ends it.
3. It gives Portal on the same Mac the lists, the live changes and the terminal of each session.
4. It shows the sessions and their memory use in the menu bar.

The session keeper of phase 0 does not change its job. One keeper holds one session. Haven is the
part around the keepers.

## The parts

| Part | What it is |
| --- | --- |
| `Haven.app` | The menu bar app. It has the first-run setup, the menu bar panel and the settings. It holds no state of its own. |
| `havend` | The daemon. One background process for each macOS user. It owns the state, it starts the keepers and it serves the clients. |
| `haven-keeper` | One background process for each session, as in phase 0. |
| `haven` | The command-line tool of phase 0, with the MCP server since version 0.3.0. The commands of phase 0 also work when `havend` does not run. |
| `Portal.app` | The terminal app. For the Mac it is a signed download, as Haven is. It does not run in the App Sandbox. |
| `HavenKit` | The shared Swift package. Phase 1 adds the state, the logic of the daemon and the messages between a client and the daemon. |

The layout follows Nexus: one Xcode project with the apps and the tools as targets, on top of one
Swift package. The daemon and the tools are inside `Haven.app`. Portal is an app of its own.

A debug build is a different app, as in Nexus. The debug builds have the names "Haven Dev" and
"Portal Dev". They can be on the same Mac as the installed Haven and Portal.

- Haven Dev has its own daemon, its own sessions and its own folders: `~/.haven-dev` and
  `Haven Dev` in Application Support.
- Portal Dev connects only to Haven Dev. Portal connects only to Haven.
- Each app has its own settings and its own link form.
- A program without a bundle id, such as a build with `swift build`, uses the folders of the dev
  apps.

So work on the code never touches a session of the installed apps.

## The daemon

`Haven.app` registers `havend` as a background service of the user, in the same way as Nexus
registers its daemon. macOS starts `havend` at login and starts it again when it stops.

At its start, `havend` does this:

1. It reads the state file.
2. It looks for the keepers that are alive. Each keeper has a file in `~/.haven/run` and offers its session.
3. It connects to each keeper and reads the data of its session.
4. It marks a session as ended when the state says that it runs and no keeper is there.
5. It answers its clients.

A restart or an update of `havend` must never end a session. A keeper is the leader of a session
of its own, so it is not a part of the process group of the daemon. The launchd job also tells
macOS to leave other processes alone when the daemon stops. A test must prove this (see "Points to
verify").

The launchd job has the process type `Interactive`. Without a process type, macOS gives `havend` a
low priority. Each keeper and each program in a session gets the priority of `havend`. On a Mac
where other programs used each core, the answer to a key then took 44 ms in the middle and 256 ms at
most. With `Interactive` it took 0.5 ms in the middle and 1.1 ms at most (measured on 2026-12-22). The
programs in a session now have the priority that they have in a terminal app. A session keeps the
priority of its start.

A new version of `havend` must work with a keeper that an older version started. So the messages
of the keeper only get additions. They never change in a way that an older keeper does not
understand.

## Where things are

| What | Where | Why there |
| --- | --- | --- |
| The state file | `~/Library/Application Support/Haven/state.json` | The usual place on a Mac, as in Nexus. |
| The log of the daemon | `~/Library/Application Support/Haven/logs` | As in Nexus. The log never holds bytes from a session. |
| One file for each session, with the process id of its keeper | `~/.haven/run` | As in phase 0. A new daemon finds the sessions there. |
| Only for a build without a team: the sockets of the daemon, of Portal and of each keeper | `~/.haven/havend.sock`, `~/.haven/portal.sock` and `~/.haven/run` | The path of a socket must be short. |
| The images and files that Portal sends | `~/.haven/files/<session id>` | One folder for each session is easy to find. A restart of the Mac does not empty it. |

## What Haven stores

One JSON file holds the state. One part of the daemon owns each read and each write. A write goes
to a new file first and then replaces the old file, so a crash cannot leave half a file. A file
that the daemon cannot read is kept under a different name, and the daemon starts with an empty
state. The file has a version number.

| Item | Fields in phase 1 |
| --- | --- |
| The Haven | An id, a name and the setting "Keep this Mac awake". |
| A project | An id, a name, a folder and a position in the list. |
| A session | The id of its keeper, the project, the program, the folder, the name, the earlier names, the switch "Allow the session to change its name", the start time, and for an ended session the end time, the exit code and the time when the user closed it. |

At the first start, the daemon makes the project "Home folder" for the home folder of the user.

The state holds no text from a terminal. Live facts are not in the file: the size, the number of
windows and the memory use come from the keeper and from macOS.

The ended sessions are in a file of their own, with one line for each session. So the state file
stays small when the history gets long.

Groups, templates of the user and the six session states are not in phase 1. The version number of
the file makes a later change possible.

## How a session starts

**From Portal.** Portal sends the project, the program (Terminal or Claude Code) and the size of
its terminal view. The daemon starts a keeper in the folder of the project. The program gets the
size of Portal at once, so it does not draw first for a wrong size.

**The key for a new terminal.** Cmd+L of Portal for the Mac starts a Terminal session at once, with
no sheet, as the key for a new tab of a terminal app does. Tim decided this on 2026-12-20. The menu
item is "New Terminal Session". Cmd+N is for "New session".

- The session starts next to the session that the window shows: in its project and its group, on
  its Haven.
- Without such a session, or when its Haven has no connection, it starts in "Home folder" of the
  Haven on the same Mac. When that Haven has no connection, it is the first Haven that has one.
- The new session becomes the session of the window.
- The key does nothing while Portal is locked and while a sheet or a question is open.
- `NewTerminalPlace` has the rule, and `NewTerminalPlaceTests` checks it.

**The setting "New session".** The tab "General" of the settings of Portal for the Mac has the menu
"New session", as in the drawings "Settings · Mac" and "Settings · Mac · New session starts at
once". Tim decided this on 2026-12-21. The setting applies to this Mac only.

- With "Ask every time", each "New session" opens the sheet. This is the standard.
- With a template, each "New session" starts a session at once: the round "+", the button in an
  empty window, the right-click menus and Cmd+N. Cmd+L still starts a Terminal session.
- A right-click menu gives the project and the group of its row. In each other case the fixed
  project of the template counts. Without one, the place is the place of Cmd+L.
- The key Option opens the sheet, with the template already chosen. In a menu, Option changes "New
  session" to "New session…". The key is Option+Cmd+N.
- The menu shows "Terminal", "Claude Code" and each template with no variable. A template with a
  variable needs a value from the user, so it cannot start at once.
- The chosen template can get a variable later. The setting then shows "Ask every time", and the
  sheet opens with that template chosen. The setting also shows "Ask every time" for a template
  that is gone.
- Each Haven has its own templates. On a different Haven, the template with the same name counts.
  Without one, the sheet opens.
- `NewSessionChoice` has these rules, and `NewSessionChoiceTests` checks them.

**From the `haven` tool.** The tool starts the keeper by itself, as in phase 0. The daemon sees the
new keeper and adds the session to its list. The session goes to the project with the deepest
folder that contains the folder of the session. When no project fits, it goes to "Home folder".
The session goes to the end of that project.

**Next to a session.** `haven start --next-to <session>` puts the new session next to a session
that runs. Tim asked for this on 2026-12-20: a skill of him starts one Claude Code session for each
pull request from inside a session of Portal, and he wants those sessions in the project and the
group of that session.

- The option takes the id or the name of a session, as `haven attach` does.
- The new session goes to the project and the group of that session. With no group, it goes
  directly into the project. It keeps its own folder, as a session that the user moves does.
- The new session goes directly after that session. Sessions that start next to the same session
  keep the order of their start: after A, the starts X, Y and Z show as A, X, Y, Z. So a new
  session goes after the sessions that follow A directly and that started next to A. A session
  that started next to one of those sessions counts too. With P next to X the list shows A, X,
  P, Y, Z. The next start next to A still goes after Z. A session that the user moved away from A
  does not count anymore. With the one order of a project, a group can follow A or those
  sessions. The new session then goes before that group.
- A plain `haven start` inside a session does the same for that session. The tool reads the
  session from `HAVEN_SESSION`. The option comes first when the user gives the two. Outside a
  session and with no option, the rule of the folder above stays.
- The option works with `--detached` and without it. Inside a session a start without
  `--detached` is still refused, because a session cannot show a session.
- The tool checks the session of the option before it starts something. For a session that does
  not run, it stops with "No session with the id or the name … is running, so nothing was
  started." An ended session does not run, so it gets the same answer.
- The tool does not check the session of `HAVEN_SESSION`. That session can be a session of a
  different Haven, such as the daily Haven around a tool of a dev build. The daemon then uses the
  rule of the folder. It does the same when the session of the option ends before the daemon sees
  the new session.
- `haven help start` shows the option. A script can look for the text `--next-to` there.

How it works: the tool gives the keeper the id with its option `--next-to`. The keeper tells it in
the data of the session, in the optional field `nextTo`. The daemon reads it when it adds the
session. It keeps the id with the session for the order of the start. `HavenState.place` has the
rule, in one function. A daemon of before this part ignores the field and uses the rule of the
folder. The state file keeps its version, because the new field of a session is optional.
`ToolSessionPlaceTests` and `HavenToolTests` check each point.

**The environment.** A daemon has almost no environment: no `PATH` of the user and no language.
So the daemon starts each program through the login shell of the user, as a terminal app does for a
new window. The program then finds the same tools as in a terminal. For Terminal, the program is
the login shell itself. For Claude Code, the login shell runs `claude`. It is the unmodified
program. Haven adds only the prompt of the user, when the session starts with one.

**The terminal after Claude Code.** A session of Claude Code keeps a terminal after Claude Code
leaves it. Tim decided this on 2026-12-20. He expected the terminal that a terminal session shows
after `claude`, and he can then start Claude Code again in the same session.

- When Claude Code ends with no error (exit code 0), the keeper starts the login shell of the user
  in its place, in the folder of the session. The screen keeps the output of Claude Code above
  the prompt of the shell.
- From that moment the session is a terminal session, as a terminal session in which the user
  started `claude` and left it. Each client shows it as a terminal, and it ends as a terminal
  session ends.
- The keeper sees the end of the program that it started. So this works with the plugin and
  without it.
- A tool that starts in the terminal again reports its start. The session is then a session of
  that tool again, as each terminal session.
- Claude Code that ends with an error, or that a signal stops, ends the session as before. The
  session stays in the sidebar with the red cross, and "Continue session" opens its conversation.
- A session that the user ends while Claude Code runs gets no shell. It ends.
- A session that "Continue session" started keeps a terminal in the same way.
- The daemon asks the keeper for this with the option `--shell-after-command`, see "The shell
  after the program" in `docs/keeper-design.md`. A session from the `haven` tool with a command
  does not get it: that session ends with its program.
- A session in a keeper of release 0.0.4 or older keeps its behavior: it ends with Claude Code.

The daemon sets the variables that name the terminal: `TERM`, `TERM_PROGRAM`,
`TERM_PROGRAM_VERSION`, `COLORTERM` and `TERMINFO`. They name Ghostty, because Portal draws with
the engine of Ghostty. Haven brings the terminfo file of Ghostty, because Ghostty is not installed
on each Mac. A session from the `haven` tool keeps the environment of its terminal, as in phase 0.

## How Haven follows a session

The daemon keeps one connection to each keeper. It is a new kind of client: a watcher. A watcher
gets no terminal output. The keeper sends it the data of the session when the title, the size or
the number of windows changes, and when the program ends.

- **The name.** The name of a session is the title that the program sets. A program with no window title can
  give one with its status (OSC 7501, since 0.9.0), as Antigravity CLI does. A name that the user gave wins. The switch "Allow the session to change its name" gives the title back. The daemon
  stores the name each time it changes. It also keeps the earlier names, with a maximum of 20. So
  a search finds a session by each name that it had, also after its end.
- **The rename in the row.** In Portal for the Mac, a double click on the row of a session makes
  the name a field in the row, with the name selected, as in the drawing "Session · Mac · Rename in
  the sidebar". Tim approved it on 2026-12-20. The first click of the double click chooses the
  session at once. Return saves the name, and so does a click outside the field. Esc stops with no
  change. An empty name and the name that the row showed change nothing. A name from this field
  stays: the switch goes off, as after a rename in the sheet. "Rename…" of the menu still opens the
  sheet with the switch. An ended session gets no field, as its "Rename…" is off. After the rename
  the terminal has the keyboard again. `TypedRowName` has the rule for the typed name.
- **The rename in the row of a group and of a project.** A double click on the row of a group or
  of a project makes its name a field in the row too, as in the drawings "Group · Mac · Rename in
  the sidebar" and "Project · Mac · Rename in the sidebar". Tim decided this on 2026-12-20. The
  field is the field of a session row, with the same keys. Its text keeps the weight of the name in
  the row, so the name does not change when the field opens. The home folder gets the field too,
  as its menu has "Rename…". "Rename…" of the menu still opens the sheet. A row of a Haven with no
  connection gets no field: that Haven can take no name. `RowWithAName` has the three kinds of row
  and the rule for a row that can get a name.
- **The arrow of a group row and a project row.** Only the arrow at the right of the row collapses
  and expands the row. One click on the other parts of the row does nothing. Before, one click on
  the row collapsed it, so a double click collapsed and expanded it. The click area of the arrow
  has the height of the row and is 28 points wide. For VoiceOver the arrow is a button with the
  name "Collapse" or "Expand" and the name of the row.
- **The row of a Haven.** In a sidebar with more Havens, the row of a Haven has the rule of a
  project row: only its arrow collapses and expands it. Tim decided this on 2026-12-21. Before,
  one click on the row collapsed it. The row has no field, because the name of a Haven comes from
  Haven. So a double click on the row does nothing. The right-click menu still opens on each part
  of the row. For VoiceOver the row is a text and the arrow is a button, as in a project row.
- **The end.** When the program ends, the daemon stores the end time and the exit code. What
  happens next depends on the kind of session and on the kind of end (see "A session that ended").
- **The memory.** The memory of a session is the sum for the keeper, the program and each process
  that the program started. The daemon measures it only while a client asks for it.
- **The title changes often.** Some programs change the title many times in a second. The daemon
  sends a maximum of four changes for one session in a second. Portal and the Haven app show a new
  title a maximum of two times in a second for all sessions of a Haven together (`SnapshotPace`).
  Each other change, such as a new state, shows at once. Each new snapshot makes the views look for
  their changes, and the keys of the user wait for that.
- **The mark of a session that works.** Core Animation turns the mark and the wait sign
  (`TurningMark`), and the app does no work for a step. Do not use a `TimelineView` for a mark that
  always moves. Each step of it made SwiftUI lay out the whole window again, for each mark, also in a
  closed panel. With eight sessions that worked, that took a third of the time of the main thread.

## A session that ended

A CLAUDE session runs Claude Code. A TERMINAL session runs a shell, or a program that the user gave
to the `haven` tool. In phase 1, Haven knows a CLAUDE session from the choice in "New session" or
from the command `claude`. From phase 3, the hook of Claude Code also marks a TERMINAL session in
which the user started `claude` by hand.

Since 2026-12-20 a CLAUDE session that Haven started becomes a TERMINAL session when Claude Code
leaves it with no error, see "The terminal after Claude Code". So Ctrl+D and `/exit` in Claude Code
end Claude Code and not the session. The table is about the end of the session itself.

| The end | TERMINAL session | CLAUDE session |
| --- | --- | --- |
| The user ends it: Cmd+W or "End session…", and in a TERMINAL session also Ctrl+D or `exit` | It leaves the sidebar and the right side. Haven deletes it. | It leaves the sidebar and the right side. Haven keeps it, so a search finds it. |
| The program crashes | It stays in the sidebar with the red cross until the user clicks "Close". Then Haven deletes it. | It stays in the sidebar with the red cross until the user clicks "Close". Then Haven keeps it for search. |
| Haven loses it, for example after a restart of the Mac | Haven deletes it. | It stays in the sidebar with the red cross until the user clicks "Close". Then Haven keeps it for search. |

**A crash.** An end on request is never a crash. Without a request, a signal or an exit code other
than 0 is a crash. The exit code of the shell of a TERMINAL session does not count, because a shell
exits with the code of its last command, also after Ctrl+D. Ctrl+C is not a crash, because only the
user sends it from the keyboard. Claude Code exits with code 0 after a normal quit: Ctrl+C twice,
Ctrl+D twice and `/exit`.

**Cmd+W** works on the chosen session, as on a tab in a terminal app. A TERMINAL session with only
its shell ends at once. A CLAUDE session, and a TERMINAL session in which a program runs in the
foreground, in the background or after Ctrl+Z, ask "End session?" first. Portal asks the daemon
with `program check`. The daemon looks for a process that the shell started, as the Terminal app of
macOS does. When it cannot see the processes, the answer is yes. A crashed or lost session closes.
Without a chosen session, Cmd+W closes the window.

A session that the user ends leaves that Portal at once, and the next session shows. The program then
still runs for a moment: Haven asks it to stop and stops it by force after 3 seconds. Claude Code
needs 0.4 to 3 seconds. `PortalModel` keeps such a session out of its lists until Haven reports the
end. When Haven did not get the request, the session comes back with the reason. It also comes back when
it still runs after 10 seconds. The other Portals show the session until its end.

**The next session.** When the chosen session leaves the sidebar, Portal shows the next session
below it. Without one, it shows the nearest session above it. Without any session, it shows
"Choose a session, or start a new one."

Haven and the program each keep a different thing.

| | Haven | Claude Code |
| --- | --- | --- |
| What it keeps | The line in the list: the names, the project, the folder, the times and the exit code. From phase 3 also the id of the conversation. | The conversation: each message and each action. |
| The text of the screen | Only in memory, while the session runs. | Not the screen, but the conversation that made it. |
| How long | 30 days after the end. From phase 3: after that, as long as Claude Code has the conversation. | 30 days after the last use, unless the user changed that in the settings of Claude Code. |

**How long Haven keeps an ended session.** A session without its conversation cannot be
continued. So Haven follows Claude Code:

1. An ended session stays for 30 days after its end.
2. After that, it stays as long as Claude Code still has its conversation.
3. When the conversation is gone, Haven removes the session.

Phase 1 has rule 1 only, because Haven does not know the conversation yet. Rules 2 and 3 come in
phase 3. Haven has no setting for this time. The user changes it in the settings of Claude Code.
A session without a conversation, such as a crashed TERMINAL session that the user did not close,
leaves after the 30 days.

Haven deletes a TERMINAL session at its end, so these rules apply to a CLAUDE session and to a
crashed TERMINAL session that the user did not close yet.

**The id of the conversation.** Haven does not set the id. Claude Code has an option for that,
`--session-id`, and a test showed that it works. It is not used, for three reasons:

- Haven then changes the start command of Claude Code. A later change to that option breaks each
  start from Portal.
- The id is only correct until the first `/clear` or `/resume` in the session.
- It does nothing for a session from the `haven` tool.

In phase 3, a hook of Claude Code tells Haven the id and the place of the file of the
conversation. The hook runs at the start and after each `/clear` and `/resume`.

**How Haven knows that a conversation is gone.** Claude Code keeps each conversation as one file.
From phase 3, the daemon looks one time each day if that file still exists. It never reads what is
in it. Claude Code gives no signal when it deletes a conversation. A session without a message
has no file at all, so it leaves after the 30 days.

**Continue.** Claude Code can continue a conversation by its id or by its name. A "Continue"
action for an ended session comes in phase 3, when Haven knows the conversation for sure. In
phase 1, the user starts a new session and uses `/resume` of Claude Code, as in a terminal.

## The connection between a client and the daemon

**One kind of connection for each client.** Portal, `Haven.app` and the `haven` tool use the same
messages. On one Mac they go through a pair of connected sockets that XPC hands out. In phase 2, the
same messages go through an encrypted connection to a paired device.

**Who can connect.** Nothing leaves the Mac. macOS lets only a program of the same macOS user and the
same developer team talk to the daemon. There is no pairing and no encryption in phase 1. Phase 2 adds
the two for each connection that goes over a network.

**Portal on the same Mac needs no pairing.** It finds the daemon by itself. Haven shows it in its
list of devices as the Portal on this Mac. "Remove" blocks it. Portal on a different Mac pairs with
the 6-digit code, in phase 2.

**How a program on the Mac connects (since 0.7.1).** The launchd job of `havend` has an XPC service with
the name of the job. macOS checks the signature of the two sides for each XPC message.

1. The program asks `havend` over XPC for a connection to a door: the daemon, a session or Portal.
2. `havend` makes a pair of connected sockets. It gives one end back in the answer.
3. For the daemon, `havend` keeps the other end. For a session or Portal, the other end goes to the
   program that offers that door. That program always has some messages at `havend` that wait for the next
   connection, and the answer to such a message carries the end.
4. The messages then go over the sockets. No other program can reach the two ends.

| Door | Who offers it | Who can open it |
| --- | --- | --- |
| `daemon` | `havend` | `Haven.app`, Portal and the `haven` tool |
| `session <id>` | the keeper of that session | the `haven` tool. Portal opens a session through the daemon. |
| `portal` | Portal for the Mac | the `haven` tool |

- `havend` sends an end only in the answer to a message that macOS checked. Only the sender gets the answer.
- A keeper and Portal offer their door again when `havend` starts again. `havend` waits at most 3 seconds
  for the keepers of the files in `~/.haven/run` before its first client gets an answer. A keeper without
  its file counts too, and `havend` restores the file.
- The check looks at the program that runs. So a keeper still counts after an update replaced its file.
- `havend` knows the program of each client by its signature. The app in the `hello` must fit it.
- A session that ran at the update to 0.7.1 has a socket of its own. At its first start, 0.7.1 stores the
  ids of these sessions in the keychain. `havend` connects only to those sockets, until the session ends.
- When the service does not answer, a program tells that Haven does not run. It does not use a socket then.
- macOS reads the file of the job only at the registration. After an update that changes the job, the Haven
  app registers it again. It looks at its start and each 10 seconds. When Haven is closed, the new `havend`
  opens it in the background, because only the app can register the job. It tries this three times at most.
- Since 0.7.1, the items with the keys of Haven and of Portal for the Mac have new names in the keychain.
  Haven and Portal move the keys at their first start.

The code is in `LocalService.swift`, `LocalServiceServer.swift`, `KeeperMark.swift` and
`HavenAppStart.swift`.

**Why XPC and a pair of sockets.** These ways were compared:

| Way | Good | Not good |
| --- | --- | --- |
| XPC hands out a pair of connected sockets (chosen for 0.7.1) | macOS checks the two sides. No key exists that can leak. The messages have one form for each device. The user does nothing. | It only works on one Mac. Each connection needs `havend`. |
| A local socket in `~/.haven` (before 0.7.1) | The same messages for each device. It works without `havend`. | Each program has a socket and a check of its own. |
| A network connection inside the Mac (127.0.0.1) | One way for each device. | Each app on the Mac can try to connect. So it needs the pairing and the encryption of phase 2 at once. The user must type a code from one window in a different window on the same screen. |
| XPC for each message | macOS checks who connects. | Only on a Mac. The iPhone needs a different way, so the messages get two forms. |

A debug build without a developer team has no signature that macOS can check. Such a build uses the
sockets in `~/.haven-dev` and checks only the user. A debug build with a home folder of its own
(`HAVEN_HOME`), such as a test, uses the sockets too. A release build has no such way: it ignores the
variables for tests, and it needs a signature.

Portal for the Mac does not run in the App Sandbox, so it can reach the service. If Portal for the Mac
goes to the Mac App Store later, it must run in the sandbox. The name of the service must then start
with the name of an app group.

**The messages.** They use the frame of phase 0: one byte for the type, four bytes for the length
and then the content. The content of a control message is JSON. The keeper messages use the types
below 128 and the messages of the daemon use the types from 128. So a message on the wrong socket
is a message of an unknown type. The connection then closes.

A client opens one control connection:

| From | Message | Content |
| --- | --- | --- |
| client | `hello` | The version of the messages, the kind of client and its name. |
| daemon | `welcome` or `refused` | The version, the id and the name of the Haven, or the reason. |
| client | `watch` | The client wants the state and each change. |
| daemon | `state` | Each project and each session. It comes one time after `watch`. |
| daemon | `project changed`, `session changed`, `removed` | One item with all its fields, or the id of an item that is gone. |
| client | `add project`, `rename project`, `remove project` | The daemon answers `done` or `failed` with a reason. |
| client | `order projects` | The ids of the projects in the new order. A project that is not in the list comes after the others. Only for a Haven whose `welcome` has `ordersProjects`. Same answer. |
| daemon | `project order changed` | The ids of all projects in their new order. Only for a client whose `hello` has `followsProjectOrder`. |
| client | `start session`, `end session`, `rename session` | Same. |
| client | `allow name change` | The switch "Allow the session to change its name". Same answer. |
| client | `appearance request` | The daemon answers `appearance` with the lines of the Ghostty config (see below). |
| client | `memory request` | The daemon answers `memory` with the memory of each session that runs. |
| client | `folder request` | The daemon answers `folders` with the folders inside one folder on the Mac with Haven. "Add project" shows them. |
| client | `close session` | "Close" for a session that crashed or that Haven lost. The daemon answers `done` or `failed`. |
| client | `program check` | The daemon answers `program checked`: true when a program other than the shell runs in the foreground of a TERMINAL session. |
| client | `rename haven` | The new name of the Haven. The daemon answers `done` or `failed`. |
| daemon | `haven changed` | The id and the new name of the Haven. Each client that watches gets it. |
| client | `settings request` | The daemon answers `settings` with the settings of the Haven. |
| client | `change settings` | The new settings of the Haven. The daemon keeps its own value for a setting that the message does not have. The daemon answers `done` or `failed`. |
| daemon | `settings changed` | The settings after a different client changed them. Only for a client whose `hello` has `followsSettings`, such as the Haven app. |
| daemon | `pairing started` | The `haven` tool started a pairing. Only for a Haven app whose `hello` has `showsPairings`. |
| daemon | `awake changed` | How the Mac stays awake: if it has a lid, if macOS keeps it awake with the lid closed, the reason why it goes to sleep, and if it goes to sleep now. `state` has the same part. Only for a client whose `hello` has `followsAwake`. |
| client | `access request` | The daemon answers `access`: true when a session of this Haven can open each file on the Mac. |

Each request has a number that the client chooses. The answer has the same number. So the client
knows which request it answers. Changes can arrive between a request and its answer. A change that
comes from a request arrives before the answer. `done` gives the id of a new project or a new
session.

The sessions in `state` are the sessions that run and the ended sessions that Haven keeps. The
sidebar shows an ended session only while it waits for "Close". An ended session that Haven keeps
comes as `session changed` with its end time. `removed` is for a TERMINAL session that Haven
deletes at its end or at its close, for a removed project and its sessions, and for an ended
session that Haven deletes after 30 days.

`remove project` ends the sessions of that project. Portal asks the user first, and a second time
when a session is active.

A client opens one more connection for each session that it shows:

1. The client sends `open session` with the id.
2. The daemon connects to the keeper of that session and answers `session opened`, or `refused`
   with the reason.
3. From then on, the daemon passes each byte on in the two directions. It does not read them.

The client sends the `hello` of the keeper only after `session opened`. A client that closes with
bytes that the other side did not read can make the other side lose its last message.

When one side is slower, the daemon stops to read from the other side until the slow side has
taken its bytes. So the memory of the daemon does not grow. The keeper then sends a fresh screen to a window that
missed output, as in phase 0.

So Portal talks to the keeper with the messages of phase 0: `hello`, `input`, `reply`, `focus`,
`resize` and `detach`. Nothing changes in how a keeper draws the screen for a new window.

When `havend` starts again, each connection of Portal closes. Portal connects again by itself. A
session that Portal shows then draws its screen again. The session itself continues.

## The colors and the font

The Ghostty config of the user is on the Mac with Haven. Portal can run on a different device. So
the daemon reads the config and sends Portal the lines about the look: the font, the theme, the
colors and the cursor. This is the same for Portal on the same Mac. Portal gives these lines to its
engine and keeps the last lines for a start without Haven.

The daemon also sends three settings that change how the keyboard and the mouse work in the
terminal: `macos-option-as-alt`, `copy-on-select` and `mouse-hide-while-typing`. Without the first
one, an Alt key in Portal does not work as in the terminal of the user. The window settings and the
key bindings of the user stay out.

The theme is a file of Ghostty or of another app with the engine of Ghostty, such as Macterm. The
daemon sends the lines of that file in place of the name. So Portal needs no list of themes. The
lines of the theme come first, because a line of the user wins over a line of the theme. A pair of
themes for light and dark gives the dark theme, because the terminal of Portal is dark in each
design.

Portal sets the key bindings of its engine itself. The engine otherwise takes keys such as Cmd+Q
and Cmd+W for actions of the Ghostty app.

**A key of a menu item of Portal goes to that item.** The terminal view of Portal for the Mac asks
the menu bar before the engine gets a key with Command (`MenuKeys`, `MainMenuKeys`). When an item
of the menu bar has the key, the terminal does not take it, and macOS gives the key to the menu.
This also applies to an item that is off: macOS takes the key of such an item and does nothing
with it, so the engine does not get that key. The editing commands of the Edit menu are the
exception. Undo, redo, cut, copy, paste and select all stay keys of the engine, which does them
itself. Each key with no menu item stays a key of the engine too, such as the text size and the
scroll keys.

This rule is of 2026-12-20, after a report of Tim: Cmd+comma opened the settings only while the
screen Overview or Havens was open. The cause was one line of the engine config. Portal removed
the binding for `super+comma`. That name means the key at that place of the keyboard. Ghostty
binds its config file to the character `,`, and that is a different binding for the engine. So
the engine kept the key and did the action "open the config file" of the Ghostty app. That
action does nothing in Portal, and the menu never got the key. The line now names the character.
The rule above makes the menu independent of such a line.

A check in Portal Dev on 2026-12-20 gave Cmd+comma to the terminal view while a session showed.
With the old line and without the rule, the terminal took the key. With only the new line, or
with only the rule, the terminal did not take it. Apart from the editing commands, Cmd+comma was
the only key of a menu item of Portal that the engine took.

Portal for the iPhone and the iPad has no menu item with a key. Its terminal view takes the clear
key Cmd+K of a hardware keyboard before the engine gets it. So it does not have this fault.

**Portal removes each key of the Ghostty app from the engine.** Ghostty binds keys to actions that
only its own app has: its config file, its windows, tabs and splits, its search, its command
palette, its inspector and a file with the text of the screen. The engine took such a key. The
program in the terminal did not get it. Most of these actions did nothing in Portal. The three
keys for a file with the text of the screen wrote that file. Since 2026-12-20 the config file of
the engine removes each of these bindings (`EngineKeys`), also Cmd+1 to Cmd+9. The engine now
handles such a key as each other key with no binding. A program that asks for each key with the
keyboard protocol of kitty can get it. For each other program a letter or a number with Command
sends nothing. Tim decided this on that day. The sessions get no keys Cmd+1 to Cmd+9, because he
runs up to 25 sessions.

These keys of the engine stay, because they work on the terminal itself:

- Cmd+C, Cmd+V, Cmd+A and Shift+Cmd+V for the clipboard and the selection. Shift with an arrow
  key, Page Up, Page Down, Home or End changes the selection.
- Cmd+Plus, Cmd+Minus and Cmd+0 for the text size. Cmd+K for the clear.
- Cmd+Home, Cmd+End, Cmd+Page Up and Cmd+Page Down for the scroll. Cmd+J scrolls to the selection.
  Shift+Cmd+Up and Shift+Cmd+Down jump to a prompt.
- Cmd+Left, Cmd+Right, Cmd+Backspace, Opt+Left and Opt+Right. They type the keys of a shell for
  the start and the end of the line, for the removal of the line and for one word back or forward.
- Cmd+Z and Shift+Cmd+Z. The engine does nothing with them. Without their bindings the Edit menu
  gets these keys for the undo of the window. That undo is not for a terminal.
- Esc. Its binding ends a search of the engine. Without a search, the key goes to the program in
  the terminal.

A binding has the character of its key or the name of the place of its key on the keyboard. The
two are different bindings for the engine: `super+,` is the character and `super+comma` is the
place. Ghostty binds a number in the two ways, as `super+1` and as `super+digit_1`. A line with the
wrong one of the two removes nothing. `EngineKeysTests` has the default bindings of the engine for
an Apple system, from `Keybinds.init` of the Ghostty source that the engine package builds. It
checks that each removed key is one of them and that each key of an action of the Ghostty app is
removed. Read that function again when the engine gets a new version.

A check in Portal Dev on 2026-12-20 gave 74 keys to the terminal view, with the config of before
and with the new one. The engine had a binding for each of the 38 keys that this change removes.
It has none of them now. The 22 keys that stay still have their binding.

**The search with Cmd+F.** Portal for the Mac searches the text of the shown session, as in the
drawings "Session · Mac · Find", "· Nothing typed" and "· No results". Tim approved them on
2026-12-21. The terminal engine does the search and marks each match. Portal has the box, the count
and the keys.

- The menu Edit has "Find" with three items: "Find in Session…" (Cmd+F), "Find Older Match" (Cmd+G)
  and "Find Newer Match" (Shift+Cmd+G). In the field of the box, Return goes to the older match and
  Shift+Return to the newer one.
- The search starts at the newest match, which has number 1. After the oldest match comes the newest
  one again. Upper case and lower case are the same.
- Cmd+F with an open box selects the text of the field. Esc closes the box, in the field and in the
  terminal. The terminal then has the keyboard again.
- The engine searches the text that it keeps: the screen and the output above it. For a program on
  the alternate screen, this is only the text on the screen.
- New output changes the count at the next step to a match, and not at once.
- The engine puts a match that is out of view on the top line, and the box can cover the end of
  that line. So Portal scrolls some lines more (`ScrollBelowTheFindBox`). The first lines of all
  the output cannot move down. The box can cover a match at the right end of these lines.
- A search belongs to one session. It closes when the window shows something else. It continues
  after a lost connection, when the session gets a new terminal view.
- `FindInSession` has the rules of the count, and `FindInSessionTests` checks them.

Portal for the iPhone has no search in a session.

**Keys of Portal with no menu item of their own** (`ExtraKeys`, `ExtraKeyMonitor`). Portal for the
Mac takes these keys before a window gets them. So they work in each window of Portal, as the key
of a menu item does. The terminal does not get them.

- Shift+Cmd+] and Ctrl+Tab show the next session. Shift+Cmd+[ and Ctrl+Shift+Tab show the previous
  session. A terminal app has these keys for its next and its previous tab. They do what Cmd+Down
  and Cmd+Up do. Portal does not take them while a sheet or a question covers a window, in the
  window "Templates" and while a row of the sidebar shows its name as a field. They keep their
  work in a text field then. A locked Portal does not take them.
- Ctrl+Cmd+F puts the main window in the full screen and brings it back, as the green window
  button does. Portal takes the key only for a window that can fill the screen and that no sheet
  covers.

Portal for the iPhone and the iPad writes the same config file for its engine. So the engine
there handles each removed key of a hardware keyboard in the same way. Those apps have no keys
for the next and the previous session. So Ctrl+Tab goes to the program in the terminal there.

Cmd+Down and Cmd+Up show the next and the previous session of the sidebar. After the last session
comes the first one. The engine does not get these two keys. While a sheet or a question covers the
window, the two keys go to the end and the start of the text in a text field.

Cmd+Plus, Cmd+Minus and Cmd+0 change the text size, as in Ghostty. Portal keeps the size on the
device and gives it to each terminal. After Cmd+0, the size of the config applies again.

A click with Cmd on a link opens it. A web link and a mail link open at once. For each other kind
of link, Portal asks first. The question shows the full link and the app that opens it. The user
can permit that kind of link for the next time. The program in the session chooses the text and the
target of a link. The text can hide the target. A path and a link to a file open in the app of the
file: see "A file in the text of a session" below.

A web link always opens in the browser with the profile of the user. A tool that tests web pages can
start a second copy of Chrome with an empty profile, and macOS can give a link to that copy. While such
a copy runs, Portal and Haven start the browser with the link. Chrome then gives the link to the copy
of the user. This works for each browser that is made with Chromium and that `WebLinkRoute` names.

On the iPhone, a tap on a web link or a mail link opens it in the default app of iOS. A row of the
terminal is about 13 points high, so Portal also looks one row above and one row below the tap. A
long press on a link gives "Open Link" and "Copy Link", and on a path or a link to a file "Open File"
and "Copy Path". The tap and the long press also work while the program in the session takes the
mouse, as Claude Code does in its full screen mode. The program then gets no click for that tap. A
double tap still selects a word, and a tap still ends a selection. The code is
`PortalPhone/TerminalLinks.swift`.

Cmd+V pastes the text of the clipboard. When the clipboard has an image and no text, Portal sends
the image to the Haven of the session. Haven keeps it as a file in the folder of the session, and
Portal pastes the path of that file. A program such as Claude Code then reads the file. The same
occurs with an image that the user drops on the terminal. A text that is only a web link does not
count as text here, because a browser can add the address of an image that it copies. A Haven on the
same Mac that is older than 0.0.9 takes no files. Portal then writes the image to the temporary
folder of the engine, which removes it after 24 hours.

A session of a Haven on a different Mac cannot open a file of this Mac. So Portal for the Mac also
sends the files that the user copied in Finder or drops on the terminal. For a session on the same
Mac, Portal pastes the path of such a file. The rules:

- More than one file gives one paste, with a space between the paths. Portal pastes when each file
  arrived.
- A text and a web link go as text.
- The paste goes to the terminal that the user used. When that terminal is gone, for example because
  the user chose a different session, Portal stops the send and pastes nothing.
- A second paste during a send waits for the first one. A key that the user holds down sends the
  files one time.
- After 0.4 seconds a note shows at the bottom of the terminal: "Sending image…", "Sending 3
  images…", "Sending file…" or "Sending 2 files…". It names images only when each file is an image.
  A click on it goes to the terminal. The drawing is "Session · Mac · Sending an image".
- A problem shows in the question "That didn't work". A Haven of before this message cannot take a
  file. A folder and a file of more than 50 MB cannot go. Portal looks at each file first and sends
  nothing when one of them has a problem.

The files of a session stay while it runs. The setting "Remove files" of Haven, in the tab "General",
says when they go after its end. The standard is 7 days. The drawings are "Settings · General" and
"Settings · General · Remove files menu". The menu of a session on this Mac that has files has the
item "Show files in Finder". The drawing is "Session · Mac · Menu · Files".

The message, the folder on the Mac with Haven and its rules are in the section "A file for a
session" of `docs/connection-design.md`.

Portal for the iPhone sends each file this way, because its sessions always run on a Mac. The menu "…"
of a session has a row of three icons at its top: "Photos", "Camera" and "File". So the title bar has
more room for the name of the session. On the iPad, the title bar has the button "Add image", left of
the button "…". Its menu has "Photo library", "Take photo" and "Choose file". The key "Add image" in
the setting "Keys above the keyboard" opens the same menu, on the iPhone too. It helps on an iPhone on its side, where the title bar hides while the keyboard is
open. A paste and a drop of an image or a file go the same way. The rules:

- The button and the row are off for an ended session and without a connection.
- The user can choose 10 photos at one time. Their paths come in the order of the choice.
- A HEIC photo becomes a JPEG, because Claude Code reads only PNG, JPEG, GIF and WebP.
- An image wins from a web link next to it on the clipboard. Each other text goes as text.
- The keyboard comes back after a picker, when it was open before.
- The drawings are "Session · iPhone · Menu", "Session · iPad · Image menu" and "Session · iPhone ·
  Sending an image".

A window of a session waits 10 seconds for the first answer of the keeper. When there is no answer, or
when the connection fails, it tries 2 more times. Only then Portal shows "The connection to this
session was lost" with "Open again". Before 2026-12-22 it waited 2 seconds and tried one time, so a Mac
with much work showed that text for a session that had no problem.

A terminal reads the config of the engine at its start. When Haven sends lines that differ from
the last ones, each open terminal opens its session again.

### A file in the text of a session

This is released in 0.0.9. A program such as Claude Code shows the path of each
file that it reads or changes. Portal opens such a file. The message, the way to the file and the
limits are in "A file of a session" in `docs/connection-design.md`.

**What counts as a file.** `FileLink` reads a link and `PathInTerminal` reads the text of the terminal:

- "/...", "~/...", "./...", "../..." and a path from the folder of the session, such as
  "app/Services/PaymentService.php". A name with no folder counts only for a known kind, such as
  "README.md" and ".env".
- "file://..." with its percent codes, and the link of an editor with a file in it, such as
  "txmt://open?url=file:///...&line=12".
- A line at the end: ":12", ":12:3", ":12-20", "(12,3)" and "#L12". Brackets, quotes, "@" and the
  punctuation of a sentence are no part of the path.
- A path with spaces counts inside a step of Claude Code ("Read(docs/My notes.md)"), in quotes, with a
  "\" before each space, and when it is the only text on its line. In each other text nobody can tell
  where it ends. On the iPhone the user can then select the complete path with the handles.
- A path that takes two rows. The terminal engine follows only a row that the terminal itself broke.
  Claude Code breaks its rows itself, so Portal puts the two parts together.
- "…" in a path means that the program left out a part. Such a path does not count.

**The iPhone.** The drawings are "Session · iPhone · File menu", "Opening a file", "File · Image",
"File · Text", "File · Markdown", "File · Table" and "File · JSON".

- A tap never opens a file, because Claude Code shows many paths. A long press gives "Open File" and
  "Copy Path" before the other items. "Copy Path" gives the path without the line. A web link keeps
  "Open Link" and "Copy Link". A press beside a file, such as on the empty row above it, selects no
  word. The menu is then for the closest file, at most one row away. A press on a different word is for
  that word.
- After 0.4 seconds the note "Opening file…" shows. A second file takes the place of a first one that
  is still on its way.
- The viewer covers the screen. It has the name, the size, a close button and the share sheet of iOS.
  The keyboard comes back after it, when it was open before.
- The bytes decide what kind of file it is, and not the extension (`FileContent`). An image fits the
  screen, and two fingers or a double tap make it larger. An SVG shows as a drawing and not as a text. Quick Look of
  iOS shows each other file that it knows, such as a PDF, a video, a GIF that moves and an Office
  document. For the rest, the viewer says "Portal can't show this kind of file, but you can still share
  it."
- An image with more than 48 million pixels is read at a smaller size, because it does not fit in the
  memory.
- A line of more than 4000 characters, as in a file that a tool made small, breaks on the screen at each
  4000 characters. A copy of the text has no such break. VoiceOver does not read a text of more than
  500,000 characters, because iOS then needs minutes and Portal stands still.
- The file is a copy in the temporary folder of Portal. It goes away when the viewer closes. Portal
  removes older ones at its start. The lock screen of Portal also covers the viewer.

A text shows with a monospaced font and with the numbers of its lines (`FileTextView`):

- A path with a line opens with that line at the top. That line has a soft background color, also when
  it takes more rows.
- The name of the file gives the colors for code (`CodeLanguage` and `CodeTokens`). A text of more than
  1,000,000 characters has no colors, because they take too long.
- The button "…" has "Find", "Wrap lines", "Text size" and "Copy all". Portal remembers "Wrap lines"
  and the text size for the next file. The text size is not the one of the terminal.
- With "Wrap lines" off, the text moves to the side and the numbers stay in their place.
- A turn of the iPhone and a change in the menu keep the first line on the screen.

A Markdown, CSV, JSON or HTML file opens in "Preview", with "Text" next to it (`FilePreview`). A path with a
line opens in "Text", because a preview has no lines. "Find" goes to "Text" first. A file that is too
large for a preview, or that has a fault in its form, shows only its text.

| The file | The preview | The limit |
| --- | --- | --- |
| Markdown | A page. Only a link to the web or to mail works. An image shows its description, and nothing loads from the web. HTML shows only its words. | 1 MB |
| CSV and TSV | A table. The names of the columns stay at the top. | 10 MB |
| JSON | Rows that open and close with a tap. A file with more than 200 rows opens with only its first level. | 5 MB |
| HTML | The page, with its scripts and with no internet. | 10 MB |

**An HTML file** (since 0.8.0). The drawings are "Session · iPhone · File · HTML" and "· HTML · Internet
off". The viewer shows a file and is no browser (`HTMLPageView`):

- The scripts in the file run, and the page has no internet. The content rules of WebKit stop each request
  (`HTMLPageRules`). When WebKit cannot read the rules, the viewer shows only the text. Each other
  connection goes to a proxy where nothing answers.
- Lockdown Mode of WebKit takes away what goes past the rules, such as a connection for a video call. It
  also takes away WebGL and WebAssembly. So a drawing in 3D stays empty, also with the internet on.
- The bar "Internet is off for this page" shows only for a page that loads something from the internet
  (`HTMLPage.needsTheInternet`). It looks at the text of the file. So it misses an address that a script
  puts together.
- "Turn on" loads the page again with the internet. It counts until the viewer closes. The page still gets
  no address of the network at home, because Portal may reach that network and a page has no reason for it.
  The rules stop such an address, and the proxy stops it after a redirect of a server. What Portal cannot
  see is a name on the internet that points to such an address.
- A page never goes to a different page. A link to the web or to mail asks "Open this link?" with its
  address first, and it then opens outside Portal. A script can press a link too, again and again. So one
  touch gives one question at most. Without a touch, as with the Return key or VoiceOver, a link asks only
  when there was no question for 10 seconds. An address with the name of a user in it does not open, because
  that name hides where the link goes.
- The page gets no file of the iPhone, no camera and no microphone, and it keeps nothing on the iPhone. After a
  tap it can put a text on the clipboard, as each page in Safari can. A button "Copy" needs that.

**The files next to an HTML file.** A page can load the images, the style sheets, the scripts and the fonts in the
folder of its HTML file and in the folders below it (`PageFile`, `PageFolder` and `PageLoader`). Tim asked for
this on 2026-12-29.

- The page has an address of its own, such as `portal-page://page/report.html`. So "css/style.css" and
  "/css/style.css" in the page both lead to that folder. WebKit asks Portal for each file, and Portal asks
  Haven with the same message as for a file that the user opens. So this also works with an older Haven.
- Portal gives only these kinds of files, by the end of the name. It gives no hidden file, no file in a
  hidden folder and nothing outside the folder. Haven resolves each link and tells where a file really is,
  and the same rules count for that place. So a link with the name "logo.png" gives no other file.
- The page has no origin (`Content-Security-Policy: sandbox`), as a file that a browser opens. It shows an
  image, and its scripts cannot read the bytes of that image. `fetch` reads no file. A script in the folder
  runs in the page, so the page can use what that script gives it. The page can also read the rules of a
  style sheet. With the internet on, the page can send all of that away.
- An HTML file directly in the home folder, or in a folder above it, gets no files. Its page could otherwise reach
  the scripts of all projects. The same counts for a second path of such a folder, such as
  "/System/Volumes/Data/Users/tim". When the home folder of the Mac gets a new name, Haven uses it from its next
  start (`followHomeFolder`).
- Portal asks for the real place of a file first, so Haven reads no file outside the folder.
- A frame in the page gets no file, because it can be of a different website.
- At most two files load at the same time, because Haven reads four files at the same time for one device. A page
  gets 1000 files and 200 MB at most (`PageAllowance`). A page that loads itself again may load as much again after
  a minute. Nothing of these files stays on the iPhone.
- Three things do not work: a video or a sound next to the page, a file that the page reads with `fetch`, such as
  "data.json", and a link to a different HTML file. Such a link does nothing.

**The Mac.** Portal for the Mac has no viewer. Tim decided this on 2026-12-22. A click with Cmd on a
path or on a link to a file opens the file as a double click in Finder does (`FileInItsApp`). The
engine underlines only a path with a "/" and no space. A click with Cmd also opens the other paths of
the list above, such as "README.md" in a step of Claude Code. A program that takes the mouse gets such a
click itself.

- A session on this Mac opens the file itself and never a copy. Portal asks Haven for the complete path
  of a relative path. Each other path also opens with a Haven that is too old for that request. A
  folder opens in Finder.
- A session on a different Mac opens a copy with the same name. The copy is read-only, because a change
  in it would be lost. The note "Opening file…" shows after 0.4 seconds. A copy goes away after 24 hours:
  Portal looks at its start and at each new file. The link of an editor points to a file of the other
  Mac, so it counts as a link to that file. In a session on this Mac it stays a link to the editor.
- For TextMate, a path with a line opens at that line, with a `txmt://` link. Each other app only gets
  the file.
- **Nothing runs.** The program in the session chooses the link, and the text can hide the target. A
  double click in Finder can start an app, run a script and open an installer. `FileOnAMac` has the
  rule:

| The file | What Portal does |
| --- | --- |
| A text | It opens in its default app. |
| A text that would run: a script with the permission to run, a `.command` file, a file with a place in it such as `.webloc`, a file whose default app is a terminal app | It opens in the default app for plain text. |
| An app, an installer, a disk image, a program and an alias | Finder shows it. Nothing opens. |
| Each other file | It opens in its default app. Without a default app, Finder shows it. |

**Tests.** `FileLinkTests` and `PathInTerminalTests` have the forms of a path and of a link.
`FileContentTests` and `FileImageTests` have the kinds of files, the encodings and the place of a line.
`CodeTokensTests` has the colors, and `FilePreviewTests` has the previews. `HTMLPageTests` has the pages
that need the internet, and it gives the two lists of rules to WebKit. `PageFileTests` has the addresses that
give a file, and `GivenFileTests` gets the files of a folder with links through the daemon.
`FileOnAMacTests` has the rule for a file that would run.

### The themes of Portal (phase 4)

The setting "Colors and font" has three choices: "From Haven", "Portal Dark" and "Portal Light".
"From Haven" is the Ghostty config of the user, as above. A theme of Portal changes only the
colors: the background, the text, the cursor, the selection and the 16 colors. The font and each
other line of the Ghostty config stay. The colors are in the drawing "Terminal themes · Portal Dark
and Portal Light". The engine has no selection color with transparency. So the selection color is
the color of the drawing mixed with the background.

**Where Haven keeps it.** The state file has the field `colorsAndFont`: `from_haven`,
`portal_dark` or `portal_light`. A state file with no such field has `from_haven`. Each Haven has
its own choice, and each device that uses the Haven shows the same choice.

**The messages.**

| From | Message | Content |
| --- | --- | --- |
| daemon | `welcome` | The new optional field `colorsAndFont`: the choice of now. |
| client | `change colors and font` | The new choice. The daemon answers `done`. Each client may send it, also a device. |
| daemon | `colors and font changed` | The new choice, to each client whose `hello` has `followsColorsAndFont`. |

Portal writes the lines of Haven to the config file of the engine, and after them the lines of the
theme: `background`, `foreground`, `cursor-color`, `selection-background` and `palette`. In
Ghostty a later line wins. So the theme wins over the colors of the user and of the theme of the
user. When the choice changes, Portal writes the file again, and each open terminal opens its
session again.

**An older Portal and an older Haven.** An older Portal does not read the new field of `welcome`
and does not say `followsColorsAndFont`. So it gets no new message type, and it shows the Ghostty
config as before. An older Haven sends no `colorsAndFont`. Portal then shows only "From Haven" and
sends no `change colors and font`, because an older Haven closes the connection at a message type
that it does not know. An older Haven reads a state file with the new field and drops the field.
The version of the messages stays the same.

Portal connects a session only when its engine has the real size of the view. A screen that the
keeper drew for a different size shows as empty or broken.

## The calls of the terminal engine to Portal

Added on 2026-12-20, after a report of Tim: Portal 0.0.5 for the Mac did not answer anymore after
a click with Cmd on a link that Portal asks about first. He had to force quit it.

The terminal engine calls Portal on the main thread. For some calls it holds the lock of its
terminal during the call, and a click with Cmd on a link is such a call. Portal showed the
question "Open this link?" inside that call. The question takes the keyboard from the window. The
terminal view then tells the engine that it lost the keyboard, and that call waits for the same
lock. So the main thread waited for ever.

**The rule.** Inside a call of the engine, Portal does nothing that changes the keyboard focus,
the key window, the size of the terminal or its text size. It shows no question and no window
there. Portal does such work in the next turn of the main queue, when the engine has returned.

- **A link.** `terminalShouldHandleOpenURL` answers `true` at once and opens the link in the next
  turn, on the Mac and on the iPhone. A link that opens with no question goes the same way.
- **A new grid.** The engine reports a new grid in the middle of its own change of the text size,
  for example after Cmd+= of the user. `TerminalFitter` only stores the grid inside that report.
  It changes the text size or the width of the view for a wider session in the next turn
  (`onReport`, `continueAfterTheReport`). Before, it set a text size inside the report. The
  engine then finished its own change after the change of the fitter. A check showed a terminal
  with the text size 7 in a grid for the text size 4.
- **The focus and the text size.** `terminalDidChangeFocus` and `terminalDidChangeFontSize` only
  tell the stream of the session and the settings. They change nothing in the window.
- **The previews of the settings.** They tell their new height in the next turn already.

A check of the source of the engine on 2026-12-20 found the lock around four actions: a link
that opens, the link below the mouse, the shape of the mouse and a change of the selection.
Portal takes only the first one. A new delegate function of Portal for one of these actions must
follow the rule above.

The check in Portal Dev: a click on a `txmt://` link with the old code made the main thread wait
for ever, with the same call stack as in the report. With the new code the question came, and
"Open", "Cancel" and "Always open" worked. No package test covers the link, because it needs the
engine and a window. The tests of `TerminalFitter` cover the rule for a new grid.

## The keys above the keyboard of the iPhone

The setting "Keys above the keyboard" has two kinds of keys. A ready key comes with Portal
(`ReadyKey`). The user makes an own key (`OwnKey`). Released in 0.0.9. The
drawings are "Settings · iPhone · Key row", "· New key" and "· Edit key" with their variants.

The ready key "Shift and Enter" (`shift_enter`) sends the same bytes as a hardware keyboard: `CSI 27
; 2 ; 13 ~`, or `CSI 13 ; 2 u` for a program that asked for the kitty protocol. In Claude Code it
gives a new line in the prompt.

**What an own key presses** (`KeyCombination`). The user holds ctrl, alt and shift in each
combination, or none of them. The user presses one character or one key of the list: Enter, Tab,
Escape, Space, Backspace, Delete, the arrows, Home, End, Page up, Page down and F1 to F12.

- A character without a held key goes as text, as the keyboard of iOS types it.
- A character with a held key goes as a key of an American keyboard. A letter has no shift of its
  own: "A" with ctrl is Control and A. A symbol such as "$" brings the shift that it needs.
- The engine has no key for a character that is not on an American keyboard, such as "é". Such a
  character works only without a held key. The sheet says so, and "Add" is off.
- The keyboard of iOS makes a curly quote of a straight one. The key gets the straight one.
- The arrows, Backspace and Delete repeat while the user holds the key.
- Ctrl and alt of the row apply to an own key too, for one key. The engine does this.
- Control and \ goes to the program, as each other key does. This also applies to a hardware
  keyboard and to Portal for the Mac. Only `haven attach` takes this key, to leave the session. Before
  2026-12-22 it closed the view of Portal with a text that named a wrong cause.

**What an own key shows.** Its combination ("⌃A"), a word of 1 to 6 characters or an icon of the
grid (`KeyIcon`). A text that is too wide for its key gets smaller. A key is at least 35 points wide.
The first icon of the grid is the choice until the user takes a different one. VoiceOver says the word
and the combination, for example "stop, Control and C".

**The two sheets.** `OwnKeyDraft` has the state of "New key" and "Edit key". "Add" puts the key at the
end of the row. "Done" keeps its place. The red minus moves an own key to "More keys", with its
pencil. Only "Delete key" removes it, without a question.

**Where the iPhone keeps them** (`RowKeys`). No Haven stores these keys. The settings of the app have
two lists of texts:

- `phoneRowKeys` is the row. An entry is the raw value of a ready key, or `own:` with the id of an own
  key. A Portal of before the own keys reads the same list and passes over the entries that it does
  not know. When the user changes the row there, the own keys go to "More keys".
- `phoneOwnKeys` has one JSON text for each own key, also for a key that is not in the row.

A damaged text loses only its own key. An own key with an unknown icon shows its combination. An own
key that would press something different from what the user chose is not there at all. A row with
entries but without one key that Portal can read gives the standard keys. An empty list stays empty,
because the user can take each key out of the row.

The package has the rules and their tests. It does not know the engine, so `PhoneTerminal.swift` maps
each key to a key of the engine.

## The Haven app

`Haven.app` is a client of the daemon, as Portal is. It shows what the daemon reports. It lives in
the menu bar and has no Dock icon.

- **The menu bar panel** lists each session with its memory, in the order of the sidebar of
  Portal. It asks for the memory only while a person sees the panel. A click on a session opens it
  in Portal through a link of the form `portal://session/<id>`. Without Portal on the Mac, a row
  has no arrow and a click does nothing. The debug apps use `portal-dev://`. So a link of Haven
  Dev never opens the installed Portal.
- **When the app has no answer of the daemon**, the panel shows a red box in place of the
  sessions. When the user turned Haven off in Login Items, the box has the button "Open Login
  Items". For each other reason, the box says that Haven tries again every 2 seconds.
- **When the daemon refuses the app**, the daemon that runs does not fit the app. That happens
  after an update, when the old daemon still runs with a different version of the messages. The
  app then starts the daemon again one time. Each session continues.
- **The first-run setup** has the steps Permissions and Ready in phase 1. The steps Connection
  and Devices come in phase 2. It shows at each start of the app until the user clicks "Done". Since
  version 0.5.0, the step Ready has the switch "Always awake" of the menu bar panel. It works at
  once, because macOS possibly asks for the approval of the lid helper. The step then shows that.
  Since version 0.6.2, the step also has the switch "Send crash reports", which is on.
- **The settings** have the tab General in phase 1. It has the name of the Haven, "Start Haven at
  login" and "Keep this Mac awake". The tab Devices and the other settings of
  the approved design come with the phase that needs them.

**The permissions.** The step Permissions asks for two things in phase 1. "Show notifications"
comes with the notifications of phase 2.

- *Run in the background.* The app registers `havend` in Login Items of macOS.
- *Open all files on this Mac.* macOS calls this Full Disk Access. The user turns it on for Haven
  in System Settings. A session gets the access of the daemon. So the daemon gives the answer. It
  starts a new process that reads one byte of a file that macOS protects. A daemon that already
  runs gets the access at once when the user turns it on. macOS still asks the user to quit and
  reopen the app. The setup then opens again at this step, with the two rows on "Allowed". A test
  on 2026-12-06 showed that a shell in a session of the daemon can then read such a file. Another
  program on the Mac can start a session with the `haven` tool, so it can use this access too. The text
  of the step says that.

**Start Haven at login.** The daemon starts at login when "Run in the background" is on. This
setting only decides if the app opens too. The menu bar icon is then there.

**Keep this Mac awake.** The daemon asks macOS to keep the Mac awake. So the request also holds when
the app does not run. The display can still go off. The menu has three choices (version 0.4.0):

- "Always".
- "While a session is busy". This is the choice of a new Haven.
- "Never".

A session is busy in these cases. A TERMINAL session that shows only its prompt is not busy.

- each CLAUDE session that runs,
- each session with a program that the user gave to the `haven` tool,
- a TERMINAL session whose shell holds a program, for example a long build.

**Also when the lid is closed.** A MacBook has this switch below the menu. It is off for a new Haven.
The switch "Always awake" in the menu bar panel sets "Always" and this switch with one click. Off
gives back the choice of before. The Haven app keeps that choice in its own settings.

`AwakeDesk` has the rules and does not talk to macOS. `MacPower` is what Haven knows of the Mac: the
lid, the charger, the battery, the heat and an external display. `MacAwake` reads the Mac each second
while the lid matters, and each 5 seconds in the other cases. A change of the charger gives a look at
once. The rules for a closed lid:

- On battery, the Mac goes to sleep below 20%, and when macOS reports the heat "serious".
- On a charger, it goes to sleep only at the heat "critical", the highest one. macOS makes a hot Mac
  slower before that.
- A Mac that was too hot must cool down to "fair" before the limit goes away.
- Before such a sleep, the devices of the user get a warning (see "The warning before the Mac sleeps" in
  `docs/states-and-notifications-design.md`). The Mac waits for iCloud: 2 seconds at least and 20
  seconds at most.

How it works with macOS:

- The documented request of macOS (`AwakeHold`) stops only the sleep of a Mac that nobody uses.
- For the lid, macOS has a setting that only an administrator can change: `pmset disablesleep`. A first
  design used `kPMSetClamshellSleepState`, which needs no administrator. It failed in a test of Tim on
  2026-12-24: when the charger and the display come out, macOS changes that setting itself, and the closed
  Mac slept 5 seconds later. With `pmset disablesleep`, the Mac stayed awake (test of 2026-12-26).
- So Haven has a helper with administrator rights: the program `haven-helper` in the app
  (`HavenKit/Sources/HavenHelper`, the job `LaunchServices/helper.plist`). The Haven app registers it
  with macOS when the user first wants the lid switch. The user then turns on Haven in Login Items one
  time. Without that approval, the panel and the settings ask for it (`lidProblem` in `HavenModel`).
- `LidHold` in `havend` asks the helper each 5 seconds. Only `havend` with the signature of the same
  developer team can connect. The helper knows two requests: keep the Mac awake, and let it go.
- The setting is strong: it also stops the sleep at a low battery and "Sleep" in the Apple menu, and it
  stays after a restart of the Mac. So each request counts for 15 seconds only. When `havend` is gone, the
  helper turns the setting off. It also does that before its own end, for example after the user removed
  Haven. After a crash or a restart of the Mac, macOS starts the helper again, and it cleans up.
- A file in `/var/db/nl.roodfruit.haven.keeps-awake` tells that Haven turned the setting on. Haven and Haven
  Dev each have their own file there, and the last one turns the setting off. A setting that a different
  program turned on has no file, and Haven never turns that one off.
- macOS looks at the lid only when it closes. So when the hold ends with a closed lid, the helper puts the
  Mac to sleep itself. It does not do that with a charger and an external display.
- With "While a session is busy", the Mac stays awake for 5 more minutes after the last work
  (`PauseAfterWork`). Without this, a closed Mac slept as soon as a command ended.
- `havend` has no run loop. So it reads the heat from the notification of macOS itself and not from
  `ProcessInfo`.
- A daemon of a test (`HAVEN_HOME`) or with a sample Mac (`HAVEN_SAMPLE_POWER`, a JSON file with a
  `MacPower`) never asks the helper.

**The screen of the iPhone stays on.** While a session that runs shows on the screen of Portal for
the iPhone, iOS does not dim the screen and does not lock the iPhone. Tim decided this on
2026-12-21. The iPhone goes to sleep as always in each other case: in a list, with an ended session,
behind the lock screen of Portal and with Portal in the background. A pairing also keeps the screen
on. `ScreenAwake` has the reasons.

## Groups (phase 4)

A group sorts the sessions of one project, for example the sessions of one ticket. It has no
folder of its own: a session in a group starts in the folder of its project. A group only sorts
sessions (decision of 2026-12-05), so a group with no session stays until the user removes it.

**Where Haven keeps them.** Each project in the state file gets three lists:

| Field | Content |
| --- | --- |
| `groups` | The groups of the project, each with an id and a name, in the order in which the user made them. |
| `sessionOrder` | The ids of the sessions of the project in the order of the lists, for each place of the project together. |
| `listOrder` | The one order, since 2026-12-21: the groups and the sessions of the project together in the order of the lists. An item is `{"group": id}` or `{"session": id}`. |

A session gets the field `group`: the id of its group, or nothing for a session directly in its
project. An ended session keeps its project and its group, so a search shows the same path as
before its end.

**The order.** The groups and the sessions with no group of a project share one order: the top
level of the project. Tim decided this on 2026-12-20, after his report that a group cannot move and
that a session cannot go above a group. Before, a project showed its groups first and then its
sessions with no group.

- `listOrder` has the order. The groups and the sessions directly in the project show in the
  order of that list. The sessions of a group show below their group, also in the order of that
  list. So one list gives the order of each place.
- A group that is not in the list comes before the items of the list, in the order of `groups`. A
  session that is not in the list comes after them: first in the order of `sessionOrder` and
  then in the order of its start. `ProjectOrder` has this rule for Haven and for Portal.
- `sessionOrder` is `listOrder` without the groups. Haven writes the two lists together.
  `groups` stays in the order in which the user made the groups.
- Haven adds a new session at the end of the list. A session that the `haven` tool starts next to
  a session goes directly after that session, see "Next to a session". A session that continues
  an ended session takes the place of that session.
- A new group goes directly after the last group of the list. It goes first when the project has
  no group. So a project with its groups at the top gets a new group where it got one before.
  A request can also name the item before which the new group goes.
- A drag puts a session before a different session of the new place, or at its end. Directly in
  a project, a session can also go before a group. The end of a project is after its last item,
  also when that item is a group.
- A group moves before a group or a session with no group of its project, or to the end of the
  project. Its sessions go with it, because a list shows them below their group. A group stays
  in its project.
- Each time Haven writes the list after a move, it removes the ids of the sessions that the
  sidebar no longer shows.
- A state file of before the one order has no `listOrder`. Haven then makes the list when it
  reads the file: the groups in the order of `groups` and then the sessions in the order of
  `sessionOrder`. So nothing moves for the user at the update.

**Portal for the Mac shows the one order.** The sidebar shows the top level of each project in the
one order, with the sessions of a group below their group. `HavenSnapshot.rows` gives these rows.
Each place that walks the sessions in the order of the sidebar follows the same order: the keys
for the next and the previous session, the Overview, the results of a search and the menu bar
panels of Portal and of Haven (`inListOrder`, `sidebarSessions`). For a Haven with no `listOrder`
the groups come first, as before.

**The drag of a session in Portal for the Mac.** The three rules of before the one order stay, as
in the drawings "Session · Mac · Drag to project", "· Drag to group" and "· Drag to position":

- The row of a project takes the session into the project, at its end. The row gets a frame.
- The row of a group takes the session into the group, at its end. The row gets a frame.
- The row of a session takes the session above that session, in the same place. A line with a
  dot shows above the row.

With the one order a session can also go above or below a group, directly in the project:

- The top third of the row of a group puts the session above the group.
- The bottom half of the last session row of an open group puts the session below the group. So a
  drop directly below the last session of an open group takes the session out of the group. The
  end of a group is still a drop on the row of the group.
- A group that shows no session row is a collapsed group or a group with no session. The bottom
  third of its row puts the session below the group.

The line of these three places starts at the left place of the top level. So the user sees if
the session goes into the group or below it. A Haven with no `listOrder` keeps only the three
old rules, because it ignores `beforeGroup`.

**The drag of a group in Portal for the Mac.** A drag moves a group with its sessions, as in the
drawing "Group · Mac · Drag to position". Tim decided this on 2026-12-20.

- The group goes between two items of the top level of its own project, or to an end of that
  project. An item is a session with no group, or a group with the rows of its sessions.
- The top half of an item puts the group above that item. The bottom half puts it below. The
  line with its dot shows between the two items.
- The rows of the dragged group, the row of a project and each row of a different project or a
  different Haven take no group.
- The drop sends `move group`. A Haven with no `listOrder` gets no drag of a group.

**The order of the projects.** Haven keeps it, so each device shows the same order. The state file
has the projects in that order. The user changes it in two ways:

- A drag of a project in the sidebar of Portal for the Mac, as in the drawing "Project · Mac · Drag to
  position". The row of a project and the rows below it are one block. The top half of a block puts
  the dragged project above it, and the bottom half below it. The project "Home folder" moves too.
- "Sort by name" in the sort menu of the Mac and in the menu "More" of the iPhone. It sorts the
  projects of each connected Haven one time. A later drag still changes the order.

**The order of the Havens.** One Haven does not know the others, so each device keeps this order
itself. In Portal for the Mac, the user drags the row of a Haven, as in the drawing "Haven · Mac · Drag
to position". "This Mac" moves too, and also a Haven that is offline. Each list of Havens in Portal
for the Mac follows this order. A new Haven goes to the end. The iPhone shows its Havens in the
order of their pairing.

A search shows only a part of the list. So the user cannot drag a project or a Haven during a search.

During a drag the dragged row is half as clear, with each row below it. The image at the pointer is
the icon and the name of the dragged row. `SidebarDrop` has the rules for a session, a group and a
project, with a test for each rule. `MacModel` has the rule for a Haven.

Portal keeps the dragged row in its model from the start of the drag to its end (`MacModel.drag`).
The drag session of SwiftUI tells the start and the end of each drag (`onDragSessionUpdated`). The
function that gives the data (`onDrag`) does not tell the start, because SwiftUI can use the same
data again for a later drag of the same row.

**"New group…" in the menu "Move to".** The menu "Move to" of a session has the item "New group…"
below a line, as in the drawing "Session · Mac · Move menu". Tim decided this on 2026-12-20. It
opens the sheet "New group" with the project of the session. After "Add", Portal sends
`add group` and then `move session` into the new group. The new group takes the place of the
session when that session is directly in the project of the new group (`placeOfANewGroup`, the
field `before` of `add group`). In each other case it goes where each new group goes. The hint of
the sheet then says that the session moves to the new group.

**More selected sessions in Portal for the Mac.** The user can select more sessions in the sidebar
and move or end them at one time, as in the four drawings "Session · Mac · More sessions selected".
Tim asked for this on 2026-12-22 and approved the drawings on that day. The clicks are those of a
list of macOS. `SessionSelection` has the rule, with a test for each part:

- A click with Command adds or removes one session. The first one starts from the session of the
  window. When the window shows the Overview or the Havens, it starts with the clicked session only.
- A click with Shift selects each session from the last clicked session to this one, over groups
  and projects, in the order of the sidebar. A second click with Shift keeps the start and changes
  the end. The sessions that the user selected before with Command stay selected.
- The modifier keys count at the press of the mouse button, as in a list of macOS.
- A plain click opens the session and ends the selection. The window keeps its session while the
  user selects, so the terminal stays open. That session can leave the selection too. It then keeps
  its bold name and has no fill.
- A session runs on one Mac, so a selection stays in one Haven. A click with Command or with Shift
  in a different Haven starts a new selection.
- Only a session that the sidebar shows is selected. A session that left the list, that is in a
  collapsed place or that the search does not find does not count. So nothing moves or ends that the
  user does not see. After an expand or at the end of the search it counts again, unless the user
  clicked in the meantime.
- The selection also goes away after a move, an end or a close of its sessions, and with each key
  that shows a different session. The same applies to a session that opens from the menu bar panel or
  a notification, and to a sidebar that goes away: hidden, locked or with a closed window.

A click with Command or with Shift gives the keyboard to the sidebar, as in each list of macOS. So
Return does not answer a question of Claude Code in the terminal by accident. Esc ends the
selection. At each end of the selection the terminal gets the keyboard back. A click in the terminal
gives it the keyboard too, and the selection stays.

A right-click on one of more selected sessions opens the menu for all of them. A right-click on a
different row opens the menu of that row and leaves the selection, as in Finder.

- "Move 4 sessions to" has the places of the menu "Move to". It has a check mark only when all
  sessions are in one place. "New group…" opens the sheet with the project of the clicked row. The
  new group takes the place of the first selected session that is directly in its project.
- "End 4 sessions…" shows the question with the list. A session that ends by itself during the
  question leaves the list and the count.
- "End" is only for the sessions that run. An ended session has "Close 1 ended session", with no
  question, as in its own menu. When each selected session ended, the item is "Close 4 sessions".
  `SelectedSessionsMenu` has these words.
- The items are off for a Haven with no connection. Its rows take no drop. Since 2026-12-22 the menu
  of one session has the same rule: before, "Move to" and "End session…" only gave a message there.

A drag of a selected row moves all selected sessions. The image has the row at the pointer and the
number. The drop has the rules of one session. A dragged session is no row to go before, so the next
row that stays takes its place in the request. A drag of a row that is not selected moves only that
row.

Haven needs no new message. Portal sends one `move session` after the other in one task, each with
the same row to go before. So the sessions keep the order of the sidebar. A second move waits until the
first one is done, also when the user makes it at once. After a move that fails,
the rest stays where it is, and the user gets one message. The requests for an end go on after one
that fails, because an open session must not depend on a different one. All the sessions leave the
sidebar at once, as one session does. Only a session that Haven could not end comes back. When the
session of the window ends with the others, the window goes to the next session that stays
(`HavenSnapshot.neighbor`).

For VoiceOver each selected row is "selected", and each row has the action "Add to selection" or
"Remove from selection".

**Portal for the iPhone shows the one order.** The list of a project is one card. It has a row
for each item of the top level, in the one order (`HavenSnapshot.topLevel`). So a session can show
above a group. A group is one row. A tap opens its sessions on a screen of their own, in the same
order. For a Haven with no `listOrder` the groups come first, as before.

- The results of a search, the block "Needs you" and the session that shows after the end of a
  session follow the same order. They use the shared functions of the Mac.
- A menu or a field that lists only the groups of a project shows them in the order of the lists
  (`HavenSnapshot.groups(of:)`). These are the menu "Move to", the field "Group" of "New session"
  and the field "Group" of a template. Portal for the Mac does the same in its menu "Move to", in
  its sheet "New session" and in its window "Templates".
- The iPhone has no drag, because its drawings have none. The user changes the order on the Mac.
- The iPhone has no key of a hardware keyboard for the next or the previous session.

**"New group…" in the menu "Move to" of the iPhone.** The menu "Move to" on the screen of a
session has the item "New group…" below a line, as in the drawing "Session · iPhone · Move menu".
It opens the sheet of the drawing "Project · iPhone · New group" with the project of the session.
The hint of the sheet then says that the session moves to the new group. It is the text of the
Mac (`GroupQuestion.newGroupHint`). After "Add", Portal sends the two requests of the Mac
(`PortalModel.addGroup(to:name:taking:)`). So the new group takes the place of a session that is
directly in its project. The screen of the session stays. Its title then shows the new group.

In this menu the icon of a project is purple. The icon of a group and the plus icon have the
secondary label color, as in the drawing. A menu of iOS draws a template image in the color of
its text. So the image has its color itself, for the light and for the dark look
(`Image.icon(_:size:color:)` for iOS).

**Portal for the iPad.** The target PortalPhone is the app for the iPhone and for the iPad. The
views that only the iPad has are in `PortalPhone/Pad`.

- A wide window shows `PadRoot`: the sidebar, and next to it Overview, a session, the Havens or the
  settings. A narrow window shows the tabs of the iPhone. Both use the same `PhoneNavigation` and
  `ListQuestions`. So a window that gets narrow or wide shows the same session after the change.
- A session has the sidebar next to it in a window of 1100 points or more. In a smaller window the
  sidebar opens over the session. The user can also hide the sidebar next to a session: with "Hide
  sidebar" in the menu "…", with a swipe to the left, or with Ctrl+Cmd+S. In a smaller window,
  Ctrl+Cmd+S opens and closes the sidebar over the session.
- The sidebar shows a row for a new session and for the session of a tapped notification. A collapsed
  Haven, project or group opens for that. Portal for the Mac has the same rule.
- The sidebar shows `HavenSnapshot.rows` and uses the rules of `SidebarDrop`. So the iPad and the Mac
  have the same rule for each drop, with the same tests. A Haven with no `listOrder` gets no drag of a
  group. `PadDrag` keeps the dragged row and the place below the finger.
- A Haven moves with a drag too. Portal keeps that order on the iPad.
- A row of 11 keys is above the keyboard for a new install (`ReadyKey.standardOnTheIPad`).
- An app cannot turn a window of iPadOS. It can ask iPadOS to keep a window that fills the screen as it
  is (`prefersInterfaceOrientationLocked`). So with "Portrait" or "Landscape" in "Screen orientation",
  Portal stays that way from the moment that the user holds the iPad that way. After a visit to the
  home screen in the other orientation, the user turns the iPad one time again. iPadOS asks the sheet,
  the alert or the menu in the front too, so each view controller gives the same answer
  (`PadOrientationLock`). iPadOS keeps no window that is smaller than the screen.
- The user can open the sidebar over a session on an upright iPad and then turn the iPad. The sidebar
  then moves next to the session, also when it was hidden there before.
- iPadOS can tell a frame of the closed keyboard, below the screen, and then nothing after a turn.
  `PadKeyboard` takes no such frame. The terminal would else end above a keyboard that is gone. Each
  window has its own row of keys, so `PadKeyboard` keeps one row for each terminal.
- A window that gets narrow or wide shows the same session on a new screen. `SessionParts` keeps what the
  new screen takes over: the files on their way, an open file and the state of the keyboard.
- "Open in new window" in the menu of a session opens a second window with that session. Each window
  has its own place in the app, its own sheets and its own menu commands. Two windows can show the
  same session. For Haven these are two views of it, as on two devices.
- A window in the background shows no session. Its terminal leaves Haven, a notification of its session
  gets a banner, and it does not keep the screen on. The terminal opens again when the window comes back.
- iPadOS puts three buttons at the top left of a window that is not full screen. The first row of the
  window starts after them (`widthOfTheWindowButtons`).

A check on 2026-12-21 ran Portal Dev in the simulator of an iPhone, with taps of a test and no
real finger. With the sample sessions it showed the list with a session above a group and the list
of a Haven with no `listOrder`. It also showed the menu and the sheet. Each of these had a capture
in the light and in the dark look.

A second check used the real Haven Dev. It used "New group…" for a session directly in a project
and for a session of a group. The first group took the place of its session. The second group went
after the last group. After the removal of the two groups, the sessions had their old places. The
state file of Haven Dev was the same as before the check. No check used a real iPhone.

A check on 2026-12-21 gave Portal Dev the calls that AppKit makes during a drag, with no mouse. It
covered each rule above with the real Haven Dev. A second check gave Portal Dev a mouse down and
moves with the button down, as events of the app. The drag started on a session row and on a
group row, and the model had no drag anymore after it. A click and a long press started no drag.
No check used a real mouse. So a real drag must still show the image at the pointer, the line
below a real pointer and a drop from it.

**The messages.** Five requests. Each one answers `done` or `failed` with a reason.

| From | Message | Content |
| --- | --- | --- |
| client | `add group` | The project and the name. `done` gives the id of the new group in the new field `group`. Since the one order: the optional field `before`, the item before which the new group goes. |
| client | `rename group` | The group and the new name. |
| client | `remove group` | The group, and if Haven ends the sessions of the group. Without that, the sessions stay in the project. |
| client | `move session` | The session, the new project, the new group or nothing, and the session before which it goes, or nothing for the end. Since the one order: the optional field `beforeGroup`, for a session that goes directly into the project before a group. |
| client | `move group` | Since the one order, type 164: the group and the optional field `before`, the group or the session with no group before which it goes. Nothing means the end of the project. |

`start session` gets the optional field `group`. A template gets the optional field `group`: a
template with a fixed project can also have a fixed group of that project. Each change of a group
or of the order comes to each client as `project changed`. A change of the group of a session
comes as `session changed`.

**The rules.**

- A group needs a name. Two groups can have the same name.
- A session moves only inside its own Haven, because it runs on one Mac. A move to a different
  project keeps the folder of the session: the program already runs there.
- An ended session can move too. Haven writes its new project and group into the history. An
  ended session that the lists still show also gets its place in the order of the new project. An
  ended session that only the search finds has no place in an order.
- `remove group` with the end of the sessions ends each session of the group as "End session"
  does, so Haven keeps a session of an AI tool for the search. Portal asks the user first, and a
  second time when a session of the group is active. Without the end, the sessions stay in their
  project. They take the place of the group in the one order, in their own order.
- An item of `before` that is not at the top level of the project counts as no item. Examples
  are a session of a group and an item that is gone. A group that moves before itself stays.
- The removal of a group takes the group away from each template that has it. The removal of a
  project takes its groups away.
- An ended session whose group is gone shows the path of its project only.

**The icons in a menu of Portal for the Mac.** The menus "Move to", "Project" and "Group" show an
icon before each project and each group. The icon of a project is purple and the icon of a group
is gray, as in the drawing "Session · Mac · Move menu". The image has its color itself
(`Image.icon(_:size:color:)`). The windows of Portal have an accent tint. A menu in such a window
gives the tint to a symbol of the system only, and it draws each other template image black. That
was the report of Tim of 2026-12-20: the icons were almost black in the dark look. A check opened
the menu in Portal Dev with the old images and with the new ones. No other menu of Portal or
Haven for the Mac has an icon in its items. The plus icon before "New group…" is gray, as the icon
of a group.

**The icon on the highlighted row of a menu.** On the highlighted row the icon is white, as the
text of that row. On each other row it keeps the color of the drawing. Tim decided this on
2026-12-20, for the light look and the dark look. macOS makes only a template image white on that
row. The image of Portal has its color itself. So the image reads the color of its row while it
draws (`colorOfTheMenuRow` in `AppShared/Icon.swift`).

**How the image reads the color of its row.** A menu draws the icon of a row in an image view.
`NSView.focusView` is that view during the draw. On the highlighted row macOS gives that view the
color of the text of the row (`contentTintColor`). On a row that is off, the view gets the gray of
that text. The image takes the color of the view. When the view has no color, the image has its
own color.

**The ways that gave no white icon.** A sample menu showed four other ways that keep a real menu
of macOS. None of them gives the colors of the drawing and a white icon on the highlighted row:

- A symbol image in the asset catalog, made from the Lucide icon. It gets the tint of the window
  and keeps that tint on the highlighted row.
- An `NSImage` of a symbol with a symbol configuration for its color. It keeps its color on the
  highlighted row. In a window with a tint it gets the tint.
- A tint on the label of one row. The symbol gets that color and keeps it on the highlighted row.
- A menu with no tint. A template image is then white on the highlighted row. On each other row it
  has the color of the text, not the color of the drawing.

If a later macOS draws a menu in a different way, the image gets no color from a view. Each icon
then keeps its own color on each row. A check opened the three menus in Portal Dev in the two
looks, with the old image and with the new one.

**An older Portal and an older Haven.** No new message goes from Haven to a client, so the version
of the messages stays the same. An older Portal does not read the new fields: it shows each session
of a group directly in its project, in the order of its start. An older Haven sends projects with no
field `groups`. Portal then shows no group and sends none of the four new requests, because an
older Haven closes the connection at a message type that it does not know. An older Haven ignores
the field `group` of `start session` and of a template. The state file keeps its version: an older
Haven reads it and loses only the groups and the order.

**The one order with an older Portal and an older Haven.** The version of the messages stays the
same, and the state file keeps its version. This follows "The rule for versions" in
`docs/connection-design.md`.

- An older Portal does not read `listOrder`. It shows the groups first, in the order of `groups`.
  It shows the sessions of each place in the order of `sessionOrder`, which is the one order
  without the groups. So its sessions have the same order as in a newer Portal. Only the place of
  a group between the sessions is different. Its move of a session has no `beforeGroup`, and
  Haven reads it as before.
- An older Haven sends projects with no `listOrder`. Portal then shows the groups first and then
  the sessions, as that Haven means it (`HavenSnapshot.topLevel` gives this order). Portal sends
  no `move group` to such a Haven, because an older Haven closes the connection at a message
  type that it does not know. `HavenSnapshot.keepsOneOrder` tells it. An older Haven ignores
  `beforeGroup` of `move session` and `before` of `add group`: the session goes to the end of the
  project and the group goes after the other groups.
- An older Haven that reads a state file with `listOrder` uses `sessionOrder` and loses only the
  place of the groups between the sessions.
- An item is a group or a session. This choice gets no third kind, because an older program
  cannot read a kind that it does not know (point 3 of the rule).

## The demo of Portal

Portal for the iPhone and the iPad has a demo with sample sessions. It is for a person who has no Mac with Haven, such as a reviewer of Apple. Portal has no button for it. The link `portal://demo` opens it, and the scanner of Portal and the camera app take a QR code with that text.

### What the user sees

- The link first shows the question "Open the Portal demo?". Nothing starts before "Open demo".
- Portal then shows one Haven, "Demo Mac", with the projects and the sessions of the drawings. A banner says "This is a demo. Real sessions run on your Mac." and has "Close demo".
- A session shows sample text. "TT-412 payment retry" and "NW-88 checkout tax" ask a question that the user can answer. Each other text of the user shows in the session, and the answer is "This is a demo. Real commands run on your Mac."
- The user can also rename, move and end a session, start a new one, and change projects, groups, templates and "Colors and font".
- The tab Settings starts with the settings of the user, and each switch works. A change counts only for the demo.
- After "Close demo", the Havens and the settings of the user are there again. The demo also ends when Portal quits.

### How it works

`DemoHaven` in `HavenClient` is a sample Haven inside the app. It answers the same messages as a real Haven, through a pair of sockets in the same process (`HavenRoute.demo`). So each screen works as it does with a real Haven, and no screen needs a rule for the demo.

| Part | What it does |
| --- | --- |
| `SampleProjects` | The projects, the sessions and the templates of the drawings. A debug build uses them for `--sample-sessions` too. |
| `DemoState` | The projects and the sessions in memory. It changes them with the rules of a real Haven. |
| `DemoSession` | The text of one session, and the keys of the user. It starts no program. |
| `PhoneDemo` | The demo in `PhoneModel`: one Haven, its `PortalModel` and its own `PhoneSettings`, which store nothing. |

A request that the demo does not know gets the answer "This isn't part of the demo. It works with Haven on your own Mac." An image that the user adds stays on the device: the demo gives the session a path and drops the bytes. "Open File" works for the files that the sample texts name.

### Safety

- **A link can come from a web page.** It can only show the question. It gives Portal no name, no address and no text, so a web page cannot change what the question or the demo shows. A pairing that runs at that moment stops, as with each other link.
- **The demo and a real Haven never show together.** While the demo is open, Portal has no connection to a paired Haven. A new pairing and a tap on a notification close the demo first.
- **The demo keeps nothing.** It is not in the list of paired Havens and has no key in the Keychain. The chosen session, the collapsed projects and the names of the demo are in no setting and in no crash report. The config file of its terminal goes away with "Close demo", or at the next start of Portal.
- **No setting of the demo stays.** The notification switches of the demo do not reach iCloud, because a change there counts for each device of the user.
- A locked Portal shows the question only after the unlock. The user can turn the lock off in the demo, for the demo only. If Portal was then in the background, it locks itself at the end of the demo, before the Havens of the user show.
- The question stays on the screen until its sheet is gone. Without this, the sheet shows the scanner for a moment, and iOS asks for the camera. (Found in the test on the simulator.)
- The text that a user types has no control characters when it goes to the terminal, so a pasted text cannot give the terminal a command.
## Updates (phase 6)

Status: built for step 4 of the plan of phase 6. The key of the updates exists since 2026-12-19.
Release 0.0.2 has the update check. Release 0.0.3 has the automatic install with the question
"Update ready". The first real update was from 0.0.2 to 0.0.3 on 2026-12-20, and it worked.
Release 0.0.4 has the mark and the box for an update that waits, see "An update that waits". The
update from 0.0.3 to 0.0.4 on the same day was the first automatic install, and it worked.

Haven and Portal for the Mac each have an update check. Portal for the iPhone gets its updates
from TestFlight or the App Store, and has none of this.

### The parts

- The two Mac apps use [Sparkle](https://github.com/sparkle-project/Sparkle) 2.10, as Nexus does.
  The project takes each fix of that version line: the rule is "up to the next minor version".
- `AppShared/AppUpdater.swift` is the one class that the two apps share. It starts Sparkle at the
  start of the app, also when the settings never open.
- `HavenKit/Sources/HavenCore/AppUpdates.swift` has the decisions that need no screen: when an app
  has an update check, the first value of each switch, the text with the version, the texts and
  the rules of the question "Update ready", and the texts and the rules of an update that waits.
- The tab "Updates" of each settings window has the switches "Check for updates automatically"
  and "Install updates automatically", a hint, the button "Check now" and the name of the app with
  its version. The drawings are "Settings · Updates" (page Haven) and "Settings · Mac · Updates"
  (page Portal).
- The app menu of each app has "Check for Updates…" below "About". It does the same as "Check now".
  Haven has no Dock icon, so its app menu shows only while a window of Haven is in front.
- `AppShared/UpdateReadyQuestion.swift` is the question after a download, see "The automatic
  install".
- The menu bar icon of Haven gets a mark and its menu bar panel gets a box while an update waits
  for the user, see "An update that waits".
- The update window is the standard window of Sparkle. It shows the texts of
  `Config/Sparkle.strings`, which are the texts that Nexus uses.
- The settings window of Haven has the six tabs of the drawing. The tab "Advanced" has the crash
  reports, see "Crash reports (phase 6)".

### An app with no update check

Sparkle does not start in three cases. The tab then shows its switches and its button off, with
no extra text. The item "Check for Updates…" is off too.

| Case | Reason |
| --- | --- |
| A debug build | A release must not replace a build of the source. So Haven Dev and Portal Dev never update. |
| The app has no public key of the updates | Without the key, the app cannot know that an update is from the developer. |
| The app has no `https` address of its update list | The app does not know where the updates are. |

The debug argument `--sample-updates` shows the tab as a release shows it, for a check of the look.
The debug argument `--update-ready <version>` shows the question "Update ready" with that version.
The debug argument `--update-available <version>` shows the mark and the box of an update that
waits, with that version.

### The settings in the Info.plist

`Config/Haven-Info.plist` and `Config/PortalMac-Info.plist` have the same eight keys of Sparkle.

| Key | Value | Why |
| --- | --- | --- |
| `SUFeedURL` | The address of the update list of the app | See "The address of the update list". |
| `SUPublicEDKey` | The build setting `UPDATE_PUBLIC_KEY` | See "The key of the updates". |
| `SUEnableAutomaticChecks` | Yes | The switch is on for a new user, as in the drawings. Sparkle then does not ask the user about it at the second start. |
| `SUScheduledCheckInterval` | 3600 | One check each hour while the app runs, as Nexus. |
| `SUAllowsAutomaticUpdates` | Yes | The app permits the automatic install. Without this, the switch "Install updates automatically" can do nothing. |
| `SUAutomaticallyUpdate` | No | The switch "Install updates automatically" is off for a new user, as in Nexus (Tim, 2026-12-19). |
| `SURequireSignedFeed` | Yes, since 0.6.1 | The app takes only a list with a signature of the update key. The signature is a comment at the end of the list, so an older version reads the same list. Before it publishes, the release script checks each list with the public key of its app (`Config/check-update-list.swift`). |
| `SUVerifyUpdateBeforeExtraction` | Yes, since 0.6.1 | The app checks the signature of an update before it opens the disk image. Sparkle needs it for the key above. |

### The automatic install

Tim decided on 2026-12-19 that Haven and Portal for the Mac install updates as Nexus does. The
drawings are the changed tabs "Updates", "Update ready" (page Haven) and "Update ready · Mac"
(page Portal).

- With "Install updates automatically" on, Sparkle downloads an update in the background, with no
  window. Sparkle installs such an update only when the app quits. Haven lives in the menu bar and
  Portal stays there without its window, so a user seldom quits them.
- So the app asks the question "Update ready" as soon as the update is ready. "Restart and
  install" installs the update and starts the app again. "Not now" closes the question, and the
  question comes again after one hour. Sparkle also installs the update when the user quits the
  app in that time.
- The question of Haven says that the sessions keep running. That is true because each session
  lives in its keeper, and the new Haven app starts the background program again by itself, see
  "The rule for versions" in `docs/connection-design.md`.
- The question of Portal says that Portal closes for a moment and that the sessions keep running
  in Haven.
- "What's new in <version>" opens the page of that release on GitHub.
- The question is a window of the app with no title bar, as in the drawings. It floats above the
  windows of other apps and does not hide when a different app is in front, because macOS does
  not always bring an app to the front.
- The question comes only for a user who turned on the switch. When the user turns the switch off
  while a downloaded update waits, no question comes, and the update installs when the app quits.
- The switch does nothing while "Check for updates automatically" is off: Sparkle downloads an
  update only after a check of its own. The user then cannot change the switch.
- The update window of Sparkle has a checkbox for the same setting: "Download and install updates
  automatically from now on". Sparkle has no way to hide it. So the switch of the tab follows that
  checkbox.
- While a question waits, Sparkle does no new update check. A newer release then comes after the
  restart.
- Nothing in the quit of Haven or of Portal asks a question, so nothing stops the install.

This replaces the first build of step 4, which did not permit the automatic install because the
drawings of that day had no switch for it.

### An update that waits

Tim approved the drawing "Menu bar panel · Update available" (page Haven) on 2026-12-20. The
reason is the first real update. Haven 0.0.2 opened its update window behind the windows of the
other apps, and the window stayed there for a night with nobody who saw it.

- Haven has no Dock icon. After a check that the user did not ask for, Sparkle opens the update
  window of such an app behind the other windows. Sparkle does no new check while that window
  waits.
- So Haven keeps that window closed and shows the update in two places of its own: a round mark
  on its menu bar icon, and a purple box at the top of its menu bar panel. The box has the title
  "Haven <version> is available", the sentence about the sessions of the question "Update ready"
  and the button "Update…".
- "Update…" closes the panel and asks Sparkle for a check. While an update waits, a check brings
  the update window to the front, with the notes of the release and the buttons of Sparkle.
- The mark and the box stay for as long as the update waits, also while the update window is
  open. That window can go behind other windows again, and no Dock icon leads back to it.
- The mark and the box go away when the user installs the update, skips it or chooses "Remind me
  later", and when the update fails. After "Remind me later" they come again with the next check.
- Sparkle still opens the window by itself when the window comes in front. That is so just after
  the start of Haven. The mark and the box show then too, and also after "Check now".
- The box is in each state of the panel. When the panel also has a problem box, the problem box
  comes first and the update box is below it.
- With "Install updates automatically" on, Sparkle downloads an update with no window, and the
  question "Update ready" comes. No mark and no box come then.
- Portal for the Mac has a Dock icon. Sparkle then waits until the user comes back to Portal and
  opens the window there. So Portal has no mark and no box.
- The two images of the menu bar icon have the same size, 24 by 22 points, with the glyph of 18
  points in the middle. So the glyph does not move when the mark comes. The mark needs room at
  the right of the glyph and above it. The image was 18 by 18 points before, so the item of Haven
  in the menu bar is 6 points wider than in release 0.0.3.
- `WaitingUpdateReminder` in `AppShared/AppUpdater.swift` gives Sparkle the answers. Sparkle calls
  this "gentle reminders". The two rules are in `AppUpdates`.
- The icon and the panel read the update from `WaitingUpdateNotice`, not from `AppUpdater`. So
  the icon does not start Sparkle before the app delegate does, after the crash reports.

### An app that is too old for the other one

Added for 0.7.2. The user updates Haven and Portal one after the other. Normally the two still work
together in between: see "The rule for versions" in `connection-design.md`. After 0.7.1 they did not on the
same Mac, and Portal said that Haven was offline.

- The Info.plist of Haven has `OldestPortalBuild`, and the one of Portal for the Mac has
  `OldestHavenBuild`. Each is the oldest build of the other app that works with this app on the same
  Mac. It is 212 now, the build of 0.7.1. **A release that changes the connection on one Mac must raise
  the two numbers.** `AppPairTests` reads the two files.
- Each app reads the Info.plist of the other app (`AppPairOnThisMac`) and compares the numbers
  (`AppPair`). So an older app also learns of a change that came after it. A build of the source has the
  number 1 and never needs an update.
- Portal looks only while it has no connection to Haven on this Mac, each 2 seconds. It then shows the bar
  of the drawing "Home · Mac · Portal needs an update" in place of "... is offline". The screen "Havens",
  the sidebar and the menu bar panel say it too.
- Haven shows the box of the drawing "Menu bar panel · Portal needs an update" and the mark on its icon. An
  update of Haven itself goes first. Haven looks at its start, when its panel opens and when Portal starts.
- "Update…" of Haven opens `portal://check-for-updates`. A Portal of before 0.7.2 does not know that link,
  so Haven then opens the page of the newest release. Portal opens that page too when Haven is the older one.

`--app-needs-update haven` or `portal` shows the state in a debug build. Portal shows it only without a
connection, for example with `HAVEN_HOME` set to an empty folder.

### The address of the update list

| App | Address |
| --- | --- |
| Haven | `https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/haven-appcast.xml` |
| Portal for the Mac | `https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/portal-appcast.xml` |

Each release on GitHub has its own two update lists as files, next to the two disk images. The
address `releases/latest` of GitHub gives the files of the newest release. Nexus works the same
way, with one list.

Each installed app keeps its address. An app with an address that does not work anymore finds no
update, and it cannot correct that by itself. So the address must never change.
`AppUpdatesTests` fails when an address changes.

Why this address:

- The repository has the setting "immutable releases" of GitHub on, as the repository of Nexus
  has. A published release then never gets a new or changed file. So an update list must be a
  file of its own release, and the script must give it to GitHub when it makes the release.
- GitHub says: "The latest release is the most recent non-prerelease, non-draft release". So a
  release of Portal and Haven is a normal release, also while it is a test version (Tim,
  2026-12-19). The release notes say that it is an early test version. A pre-release is possible,
  but the apps do not find it.
- Each app has a list of its own. Sparkle reads each item of a list as an update of the app that
  asks. One list for the two apps would offer Portal as an update of Haven.

The first design, of the morning of 2026-12-19, had the two lists on one release with the fixed tag
`updates`, and each release of the apps replaced them. Release 0.0.1 used it and failed: GitHub
refused the lists with "Cannot upload assets to an immutable release". The releases `v0.0.1` and
`updates` are deleted, and GitHub permits no new use of those two tag names.

Ways that were not chosen:

| Way | Why not |
| --- | --- |
| One release with a fixed tag that holds the lists | The setting "immutable releases" refuses each change of that release. |
| A file in the repository, read through `raw.githubusercontent.com` | Each release then needs a commit and a push only for the lists. |
| GitHub Pages | A second place to set up and to keep, for two small files. |
| A channel of Sparkle for the test releases | A channel is for users who choose test versions. Now each release is a test release, and later each release is a normal release. |

### The key of the updates

Sparkle accepts an update only when the signature of the update fits the public key in the app.
The private key stays in the Keychain of the Mac that makes the releases.

- The public key is the build setting `UPDATE_PUBLIC_KEY` in `Config/Signing.xcconfig`. A public
  key is no secret, so it can be in the repository.
- The two apps use one key.
- Portal and Haven have a key of their own, not the key of Nexus (Tim, 2026-12-19). A problem
  with one key then does not touch the other product. The tool `generate_keys` of Sparkle made it
  on 2026-12-19 and keeps it in the Keychain with the account name `portal-and-haven`. The release
  script always names that account: with no account, Sparkle signs with the key of Nexus.
- A copy of the private key must exist outside this Mac. Without the private key, no installed app
  can get an update anymore.
- The key must not change after the first release. An app with the old key refuses each update
  that has a signature of a new key.
- A trap of the config file: `//` starts a comment there. When the key has `//` in it, write
  `/$()/` in that place.

### What the release script must do

`Config/release-builds.sh` builds the apps and publishes nothing. For the updates, the release
script of step 3 of the plan of phase 6 must do these steps in this order.

1. Stop when `UPDATE_PUBLIC_KEY` is empty. A release with no key can never update.
2. Give each build its version and its build number: `MARKETING_VERSION` and
   `CURRENT_PROJECT_VERSION`. Sparkle compares the build numbers, so each release needs a higher
   number. Nexus uses the number of commits. The number is 1 in each build of today.
3. Make `Haven.dmg` and `Portal.dmg`, sign them, ask the check of Apple and staple the result.
4. Make the two update lists with the tool `generate_appcast` of Sparkle. Run it one time for each
   app, in a folder with only the disk image and the release notes of that app. Give it
   `-o haven-appcast.xml` or `-o portal-appcast.xml`, `--embed-release-notes`, the account name of
   the key, and
   `--download-url-prefix https://github.com/PortalAndHaven/portal-and-haven/releases/download/v<version>/`.
   The tool signs each update with the private key.
5. Publish the release `v<version>` with the two disk images and the two lists in one step, as a
   normal release that is the latest one. GitHub takes the four files before it publishes the
   release, so the release is complete at the moment that it cannot change anymore.
6. Check each address of a list: it gives the new version, and the download address in it gives
   a file.

The test mode of the script publishes nothing, so it cannot find a fault of step 5. The first
release with a new way to publish needs a check of each address directly after it.

### Tests

`AppUpdatesTests` checks the three cases with no update check, the first value of each switch, the
text with the version, the keys in the two Info.plist files and the two addresses. For the
automatic install it checks that the app permits it, that it needs the automatic check, that the
question comes only with the switch on and again after one hour, the texts of the question of each
app, and the address of the release notes. For an update that waits it checks that only an app
with no Dock icon shows the update itself, that such an app keeps the update window closed when
the window would open behind other windows, and the texts of the box.

### Points to verify

| Point | When |
| --- | --- |
| A release build with the key starts Sparkle and finds an update in a real list. | Checked on 2026-12-20: Haven 0.0.2 and Portal 0.0.2 found release 0.0.3 and installed it. |
| The export with Developer ID signs each program inside the Sparkle framework, and Apple accepts the result. | Checked with the releases 0.0.2 and 0.0.3. |
| A session continues through an update, and the background program has the new build after it. | Checked on 2026-12-20 with the update of Haven from 0.0.2 to 0.0.3: a session that started before the update continued, and the background program started again as the new build. |
| macOS keeps the permissions of Haven after an update. | After that update, Tim saw no new question about a permission, and the background program ran as a login item. Nobody read the state of each permission. |
| Haven shows the mark and the box after a check of Sparkle itself, and "Update…" brings the update window to the front. | A debug build has no update check, so this needs two releases that have this code. Release 0.0.4 is the first one, so the first test is the update from 0.0.4 to the release after it, with "Install updates automatically" off. Until then, only the look is checked, with the debug argument. |
| The item of Haven in the menu bar looks correct while its panel is open. The image of the icon is wider than before. | A look of a person at Haven Dev. A program cannot open the real panel. |
| An app with "Install updates automatically" on downloads an update by itself and asks the question "Update ready". | Checked on 2026-12-20 with the update from 0.0.3 to 0.0.4: Haven and Portal for the Mac downloaded the update by themselves, and Tim saw the question in each app. |
| "Restart and install" installs the update and starts the app again, and "Not now" brings the question again after one hour. | "Restart and install" is checked with the same update: each app started again as 0.0.4. "Not now" is checked only with the debug argument. |
| The switch of the tab follows the checkbox in the update window of Sparkle. | The first update of an app that has this code. |

## Homebrew

Haven and Portal have a recipe each in a tap of our own, `PortalAndHaven/homebrew-tap`:
`portalandhaven/tap/haven-app` and `portalandhaven/tap/portal-app`. The choices are those of Nexus where
they fit. The official list of Homebrew asks for more stars than the project has.

### The parts

- `Config/Homebrew` has the two recipes and the README of the tap. The version and the checksum in the
  recipes are zeros. `Config/homebrew.sh <version>` fills them in and pushes one signed commit to the tap.
  It reads the checksum from the disk image on GitHub.
- `Config/release.sh` runs that script as its last step. The release is public then. So a problem with
  Homebrew gives only a warning with the command for a new try.
- `auto_updates true`: the apps update themselves with Sparkle, and `brew upgrade` works too.
- The first version in the tap must be later than 0.7.2. An older Haven does not know the removal step. It
  would open as an app, and Homebrew would wait for its end. The script refuses such a version.

### The removal of Haven

Homebrew alone removes only the app. The background items, the extension in each AI tool and the lines in the
shell files would stay. macOS gives the background items only to the app that registered them. So the recipe
runs the program of the app: `Haven.app/Contents/MacOS/Haven homebrew-uninstall`. `HomebrewUninstall` in
HavenCore has the rules, and `Haven/HomebrewRemoval.swift` has the steps.

1. It reads the arguments of its parent process, because Homebrew runs the step also at `upgrade` and
   `reinstall` and does not tell which command runs. Only `uninstall`, `remove`, `rm` and `untap` count as a
   removal. With each other command, and with a parent that is not Homebrew, it changes nothing.
2. While a session runs, it stops with a message and the status 1. Homebrew then keeps the app. It counts the
   keepers from the files in `~/.haven/run`, so it needs no `havend`.
3. It closes the Haven app, because an open app registers its background items again.
4. It takes the helper for the lid, the login item and `havend` from macOS. When macOS refuses one, it stops,
   and Homebrew keeps the app.
5. It removes the plugin from each AI tool that has it, and the lines from the shell files. When that fails,
   it tells the user and goes on, because an AI tool with a problem must not block the removal. A plugin that
   stays only shows that the MCP server of Haven does not start. A line that stays names a folder with no
   command that works.
6. It forgets that the first run is done. So a new install asks again for each part that is gone.

The step is an `early_script`. Homebrew closes the app before a normal `script`. A removal that stops because
of a session would then leave Haven closed, and the devices would get no notifications.

**What stays after `brew uninstall`:** `~/Library/Application Support/Haven` with the projects, the templates,
the settings and the devices, `~/.haven` with the logs and the files that Portal sent, the settings of the app,
the caches and the keys of Haven in the keychain. So a device can connect again after a new install. macOS
keeps its own record of the background items, and it is off. Claude Code keeps an old copy of the plugin in its
cache.

**What `--zap` removes too:** all of that, except the keys in the keychain and the two records of macOS and
Claude Code. It goes to the Trash. A key in the keychain alone lets no device in, because the list of the
devices is gone.

### Tests

`HomebrewUninstallTests` checks which commands count as a removal, the order of the steps and each stop.
`SessionsThatRunTests` checks the count of the sessions, and `AdaptersTests` checks the removal of the plugin.
No test does a step on the Mac that it runs on.

By hand on 2026-12-28 on a virtual Mac with macOS 27.2 and Homebrew 7.0.23. The new versions were test builds
with the signature of the team and without the check of Apple.

| Test | Result |
| --- | --- |
| `brew upgrade` of the public 0.7.2 to a test build, with two sessions | Good. It took 3 seconds. The sessions went on, and Haven opened again. |
| `brew upgrade` and `brew reinstall` between two versions that both have the step | Good. The step changed nothing, and the sessions went on. Homebrew does not open Haven after a reinstall. |
| `brew upgrade` in a session of Haven | Good. The session went on. |
| `brew uninstall` with two sessions, and in a session | Good. It stopped with the message. Haven stayed open. |
| `brew uninstall` with no session | Good. The plugin, the lines, the login item and `havend` were gone. The projects stayed. |
| The same with the helper for the lid turned on | Good. The helper was gone, with no question for a password. |
| The same after the user turned Haven off in Login Items, and with Portal in the same command | Good. |
| Install and uninstall without a first open | Good. No file was made. |
| `brew uninstall --zap`, and `brew install --adopt` | Good. |
| The program of the public 0.7.2 before its first open, with Gatekeeper on | macOS let it run with no question. |

Not tested: a removal while the helper keeps a closed MacBook awake, because a virtual Mac has no lid. The
helper gives the setting back when macOS stops it. Also not tested: an update of Sparkle that waits for the end
of Haven while Homebrew removes the app.

## Crash reports (phase 6)

Status: built for step 5 of the plan of phase 6. Three test reports of dev builds went to Sentry on
2026-12-19.

A crash report tells the developer where a program stopped. Rule 11 of the security rules applies:
a report never has text of a session, and the user can turn the reports off. The reports are on from
the start. Since version 0.6.2, the first start of Haven and of Portal says that and has the switch:
the step Ready of Haven, and the screen "Connect Portal to your Mac" of Portal.

### The parts

- The apps use the [Sentry SDK for Apple platforms](https://github.com/getsentry/sentry-cocoa), as
  Nexus does. The SDK writes a crash to disk. The next start of the process sends it.
- `HavenKit/Sources/HavenCrashReports` is the one place that starts the SDK: `CrashReports`,
  `PrivateNames` and `ExceptionPorts`. The static library of the SDK is in each program that uses
  it, so `havend` needs no folder for frameworks.
- The reports go to the Sentry organization `portal-and-haven`, project `portal-and-haven`, with
  its data in the European Union. The address of the project (the DSN) is in `CrashReports`. A DSN
  is no secret.
- The three apps send to one project. The release of a report names the app: `haven@1.0.0+120`,
  `portal-mac@1.0.0+120` or `portal-iphone@1.0.0+120`. The tag `process` is `app` or `havend`.

### Which programs send a report

| Program | Reports | Reason |
| --- | --- | --- |
| The Haven app | Yes | It has the setup and the settings. |
| `havend` | Yes | A crash stops each connection of each Portal. launchd starts it again, so the user sees no message of macOS. |
| Portal for the Mac | Yes | |
| Portal for the iPhone | Yes | |
| `haven-keeper` | No | It has the screen of a session in its memory, and it starts the program of the user. One keeper runs for each session, so the SDK would be in memory one time for each session. A crash of a keeper shows in Portal as a session that Haven lost. |
| `haven` | No | It runs for a moment in the terminal of the user, who sees its error there. |
| The notification extension of Portal | No | iOS starts it for one notification and gives it little memory and time. |

### What a report has, and what it never has

A report has the place of the crash in the code, the kind of the crash, the version and the build
of the app, the version of macOS or iOS, and the model of the device.

| What must not be in a report | How |
| --- | --- |
| Text of a session | The SDK does not read memory near a crash (`enableMemoryIntrospection` is off, which is also the standard of the SDK). It keeps no breadcrumbs, no extra data and no values of variables. The text of a session is in no message of a crash: see "The messages of a crash". |
| The IP address and the location | The organization in Sentry stores no IP address ("Prevent Storing of IP Addresses"), and a rule removes the location (`$user.geo.**`). The SDK asks Sentry not to derive an address (`sendDefaultPii` is off). |
| The user and the device | `CrashReports.anonymized` removes the user, the name of the device, the server name, the hash of the device, the language and the time zone. |
| The home folder | Each path starts with `~` in place of the home folder. |
| The name of a session, a project, a group, a Haven or a device, and the folder of a project | `PrivateNames`, see below. |
| Other events | Only a crash goes. The SDK has each other part off: errors, hangs, sessions, performance data, logs, metrics, network data and pictures of the screen. `CrashReports.anonymized` drops each event that is no crash. |

### The names

- A name can only come into a report through a text: the message of a crash, or the name of a
  thread. The place of a crash is an address in the code.
- Each process gives the names that it knows to `CrashReports.remember`. `havend` gives the names
  of its state and of its history. The Haven app and Portal give the names of each Haven that they
  show. The lists are `privateNames` of `HavenState`, `HavenStore` and `HavenSnapshot`.
- Before a report goes, each name leaves the message, the description and the names of the
  threads. The mark `…` comes in its place. The paths of the programs keep their names, so a
  project with the name "Portal" does not change the place of a crash.
- A report of a crash goes at the next start. That start does not know the names of the run before.
  So each run also keeps its names in the file `private-names.json` next to the reports that wait,
  in the Caches folder of the app. The next start reads the file before the first report goes. The
  file is of the last run only. With the reports off, the file does not exist.
- No person can read a name in that file. Rule 7 of the security rules says that Portal keeps no
  session content on the device, and this file must not be the first place with the names of the
  sessions and the projects. The file has a random salt of 32 bytes and, for each name, the count
  of its characters and the SHA-256 hash of the salt with the name in lowercase. Each run has a
  salt of its own.
- The names of the run itself stay in memory as text. Their removal from a text is a search for
  each name, with no difference for the case.
- The removal of the names of the run before works on the hashes. For each count of characters in
  the file, it hashes each part of the text with that count and replaces each part whose hash is
  in the file. The longest names go first, so a name that is a part of a longer name leaves no
  rest. Each character becomes lowercase by itself and gets one fixed form of Unicode. So the
  places in the text stay the same, and a name leaves a text with a different case too.
- Limits: a name of one or two characters stays, because it can be a part of each word. A name
  longer than 300 characters counts with its first 300, and a file has a maximum of 5000 names.
  The removal with the hashes checks the first 2000 characters of a text. The rest of a longer
  text does not stay: the mark comes in its place. A test keeps the removal from the longest text,
  with a name of each length, below 2 seconds. A name that the process never knew is not in a list.
- A hash does not show its name. A person who has the file can still test if one known name is
  in it.

### The messages of a crash

A message of `fatalError`, `precondition` or a forced `try` can become the text of a report. So no
such message may have a name or text of a session. A search on 2026-12-19 found no such message in
the code: the messages are fixed texts, and the two dictionaries with unique keys in
`PortalShared/Templates.swift` have numbers as keys. Two messages of a debug build have a
name, and they exist to test the removal: the debug argument `--crash-after` of Portal and the
setting `crashesWithThisNameForACheck` of `havend`.

### The switch

| App | Where | For a new user | Stored |
| --- | --- | --- | --- |
| Haven | Tab "Advanced" of the settings | On | Defaults of the Haven app, and the settings of `havend` |
| Portal for the Mac | Tab "General" of the settings | On | Defaults of Portal |
| Portal for the iPhone | Group "Privacy" of the settings | On | Defaults of Portal |

- The switch is on for a new user in each app, as in Nexus (Tim, 2026-12-19). Most of the screen
  code is in Portal, so its crashes tell the most. The drawings are "Settings · Advanced" (page
  Haven), "Settings · Mac" and "Settings · iPhone" (page Portal).
- The Haven app keeps its switch, so the switch works while Haven does not run. `havend` has the
  setting `sendsCrashReports` in its state. The app sends its value at each change and at each
  connection where the two differ. The value is a new optional part of `change settings`, so the
  version of the messages stays 4. A device cannot change it.
- A change applies at once in each process. With the switch off, the SDK stops, and each report
  that waits on disk goes away.

### Programs that Haven starts

A program that a process starts inherits the Mach exception ports of that process. With the ports
of the SDK, a crash of a keeper or of a shell arrives at the crash handler of `havend`. So
`CrashReports` puts back the ports from before the start of the SDK, as Nexus does. The lock
`ProcessStarts` keeps each start of a program out of the moment between the two. A crash of the
process itself still reaches the signal handler of the SDK. The SDK leaves a signal alone that the
process ignores, such as the signal for a write to a closed connection in `havend`.

`havend` starts the SDK after it read its state and not at its first line. The names for a report
of the run before are in the state.

### A build of the source

Only an installed app sends by itself: a program with one of the bundle ids of the release. A dev
build, a program of `swift build` and a test send nothing. A `havend` with a home folder of its own
(`HAVEN_HOME`) never sends. Four settings in the defaults of the dev app are for a check:

| Setting | What it does |
| --- | --- |
| `sendsDebugCrashReports` | The dev build starts the SDK. The reports have the environment `development`. |
| `crashReportCopyFolder` | The dev build writes each report to this folder at the moment before it goes. |
| `keepsCrashReportsHere` | The dev build sends no report. It only writes the copy. |
| `crashesWithThisNameForACheck` | A debug build of `havend` stops one time with a crash. The message has the value of the setting, and the value counts as a name of that run. The state does not have that name. |

Portal for the Mac has the debug argument `--crash-after <seconds>` for the same check. Its message
has the name of the chosen session, the name of its project and the folder of the project.

### Tests

- `HavenCrashReportsTests`: what leaves a report, the names, the names file with its hashes, the
  rule for a dev build, the value of the switch for a new user, the name of the release, and the
  exception ports. The file has no name in plain text. A name of the run before leaves a text, also
  with a different case and as a part of a longer name. A text with no name stays the same.
- `CrashReportSettingTests`: the setting of `havend`, an older state file, an older client and a
  device. `HavenSnapshotTests` has the names of a snapshot.
- The test with a real crash of 2026-12-19, in Portal Dev for the Mac and in the dev `havend`: a
  session of its own showed a known text. Portal crashed with a message that had the name of the
  session, the name of its project and the folder of the project. `havend` crashed by a signal
  while Portal showed the session. The report on disk and the report at the moment before it went
  were searched for five texts.

| Text | Portal: on disk | Portal: before it went | `havend`: on disk | `havend`: before it went |
| --- | --- | --- | --- | --- |
| The known text of the session | 0 | 0 | 0 | 0 |
| The name of the session | 1, in the test message | 0 | 0 | 0 |
| The name of the project | 1, in the test message | 0 | 0 | 0 |
| The path of the home folder | 4, in the test message and in the paths of the dev build | 0 | 1, in the path of the dev build | 0 |
| The name of this Mac | 0 | 0 | 0 | 0 |

- A session whose program stopped with a real memory fault left no report in `havend`, and
  `havend` continued. So a crash of a started program does not arrive at the handler of `havend`.
- The same test ran again on 2026-12-19 with the hashes in the names file, and no report went. The
  next start had the names only from the file of the run before. Portal started with no Haven
  (`--first-start`), and its message became "Fatal error: … crash of … in … at …". `havend` crashed
  with a name that its state does not have, and its message became "Fatal error: … crash of …". In
  the report before it went, the name of the session, the name of the project, the path of the
  home folder and the name that only the file had were there 0 times. The two names files had no
  name in plain text.

### Points to verify

| Point | When |
| --- | --- |
| That Sentry shows the three test reports of 2026-12-19, with no user, no IP address and no location. Each report left the send folder after an answer of Sentry. The log of the answer was not read. | With the MCP server of the organization. |
| A report of a release build shows the file and the line. This needs the debug symbols in Sentry. | The release script, step 3 of the plan of phase 6. |
| A crash of Portal on a real iPhone gives a report. Only the switch was tested in the simulator. | Before the first build for a tester. |
| A crash of the Haven app gives a report. It uses the code that Portal for the Mac uses. | Before the first test release. |

## The commands and the MCP server (version 0.3.0)

Built on 2026-12-23. The `haven` tool can do in Haven and in Portal for the Mac what the user can do
there. An AI tool can do the same through the MCP server, which is the command `haven mcp`. MCP is the
way in which an AI tool gets extra tools. Tim decided that no extra rule limits what an agent reads or
types: the user can type each command too.

### The commands

| Command | What it does |
| --- | --- |
| `haven list`, `haven status <session>` | The sessions with their state, project and group. `status` also shows the question of a session. |
| `haven start` | Starts a program in the current folder, as before. With `--project`, `--group`, `--template`, `--value`, `--prompt`, `--tool` or `--haven`, the daemon starts the session in a project. |
| `haven attach` | Opens a session in this terminal. |
| `haven read <session>` | The last lines of a session as plain text. |
| `haven send <session> <text>` | Types a text and then Enter. With `--key` it presses keys, for example to answer a question with choices. |
| `haven wait <session>` | Waits until a session is done, needs the user or ended. |
| `haven rename`, `haven move`, `haven end`, `haven detach` | Change one session. |
| `haven projects`, `haven project`, `haven group` | Show, add, rename and remove projects and groups. |
| `haven templates`, `haven template` | Show, add, change and remove templates. |
| `haven settings` | Shows and changes the settings of Haven and of Portal on this Mac. |
| `haven device` | Shows the devices, starts a pairing and removes a device. |
| `haven havens` | The Haven on this Mac and the Havens on a different Mac. |
| `haven mcp` | The MCP server. |

- Most commands take `--haven <name>` for a Haven on a different Mac. See "The haven tool and a Haven
  on a different Mac" in `docs/connection-design.md`.
- Each command that shows something takes `--json`, for scripts.
- A session or a project can be given by its id or its name. When two have the same name, the command
  asks for the id.
- A session with no project goes next to the session in which the command runs. Without such a session
  it goes to the project of the current folder, or else to the Home folder.
- `haven project remove` refuses while sessions of the project run, unless `--end-sessions` is given.
- `--tool` chooses the AI tool, such as `codex` or `antigravity-cli` (since 0.9.0). Without it, `--prompt`
  starts Claude Code. A tool must be on in the tab "AI tools", also for a template with that tool.
- `haven start` refuses an option that it does not know. Before 0.3.0, such an option and `--help`
  became the program of a new session.

**What `haven wait` waits for.** An AI tool is done when it reports "done" or "needs input". A terminal
is done when no command has the keyboard of the session anymore. The keeper tells that. `haven send`
and `haven start` return when the program read the text. For an AI tool they also wait up to 3 seconds
for the state "working". Without this, a `wait` directly after them would see the state from before the
text.

**The settings that are not in `haven settings`.** The Haven app and Portal keep these for themselves:
the start at login, the updates and the crash reports of Haven. From a different Mac, only the name,
"Keep this Mac awake" with its switch for the lid, and "Colors and font" can change, because the daemon
refuses the others from a device. `keep-mac-awake` still takes "on" and "off" of version 0.3.0. The settings of Portal need an open Portal on this Mac.

### The MCP server

- The server talks over its standard input and output. It opens no network port. The target `HavenMCP`
  has the protocol, and `HavenToolbox` and `HavenToolList` have the 25 tools.
- It knows the protocol versions 2024-11-05, 2025-03-26, 2025-06-18, 2025-11-25 and 2026-07-28.
- Each call opens its own connection to the daemon. So a new start of Haven changes nothing for the
  agent.
- An update of Haven replaces the file of the tool. The server sees that and starts the new build in
  its place, when no call runs. The agent keeps its connection.
- `start_session` and `save_template` take `program`: `claude`, `terminal`, or a different AI tool that
  the user turned on (since 0.9.0). A tool that is off gives an error with the names of the tools that
  can start.
- `wait_for_session` stops after 50 seconds, or after 1200 seconds at most. Claude Code stops a call
  that gives no answer for 30 minutes.

**The access.** The setting "MCP access" is in the tab "AI tools" of the Haven app. One choice counts
for each AI tool on the Mac.

| Choice | What an agent can do |
| --- | --- |
| Off | Nothing. Each tool answers that the user turned the access off. |
| Only look | List and read the sessions, and see the projects, templates, devices and settings. |
| Look and change (the standard) | Also start sessions, type in them, and change projects, templates and settings. |
| Look, change and remove | Also end a session, and remove a project, a group, a template or a device. |

- The daemon keeps the setting as `mcpAccess`. A state file of before 0.3.0 gives the standard. A choice
  that a build does not know counts as "Only look".
- The server checks the access at each call, so a change counts at once.
- For a call to a Haven on a different Mac, the stricter setting of the two Macs counts (since 0.6.2).
  The server on the Mac of the agent reads the two settings and checks them.
- The setting also counts for a server that the user added to an AI tool by hand. So the menu works
  while each switch of the tab is off.
- An agent cannot change "MCP access" through the server. The command `haven settings mcp-access` can
  only make it less. The daemon takes a higher choice only from the Haven app (Tim, 2026-12-27). This is
  no hard limit: a program of the same user can still change the file with the state of Haven.
- The access decides which tools an agent gets. It is no limit for what a program in a terminal can do.
  An agent that types in a session can run each command there, also `haven end`. The text of the setting
  and the instructions for the agent say that.
- Each tool has the hints of MCP. `destructiveHint` is true for a tool that types, starts a program,
  removes something, or changes a setting or a template. An AI tool can use it to ask the user first.

**The plugin.** The switch "Claude Code" adds the plugin of Haven to Claude Code. The plugin has the
file `.mcp.json`, which starts `haven mcp`. Haven writes the full path of the tool in the copy of the
plugin, at the mark `{{tool}}`. A user who has the plugin already gets the server too: the Haven app
brings the copy up to date at its start, and Claude Code reads it at its next session.

### The command in the terminal of the user

The tool is inside the Haven app, so a terminal does not find it. The switch "Use the haven command in
your terminal" changes that. It is in the last step of the first run and in the tab "Advanced". It is
off for a new user, because it changes files of the user (Tim, 2026-12-23: the setup asks it, as the
setup of Nexus does).

- `TerminalCommand` makes the link `~/Library/Application Support/Haven/bin/haven` to the tool in the
  app. The folder holds only this link. The Haven app corrects the link at its start, because the app
  can move.
- One line at the end of `~/.zshrc` and of `~/.zprofile` puts that folder on the PATH. A terminal window
  reads the first file. A login shell with no window, as an AI tool starts it, reads only the second.
- A line of Nexus at the end of the file stays the last one. Nexus shows a warning when a line comes
  after its own.
- The files hold the setting. So the switch is also right after the user removed the lines.
- A file keeps its permissions, and a link into a folder of dotfiles stays a link. When one file does not
  take the line, the other file loses it again and the app shows a warning with "Try again". In the first
  run, the next "Done" goes on without the command.
- Haven Dev has the command `haven-dev`.
- Only zsh reads these files. It is the shell of macOS. A user of a different shell adds the folder
  to the PATH by hand.

`TerminalCommandTests` starts the real zsh with a home folder of the test. The debug argument
`--shell-home=<folder>` of Haven Dev uses the shell files in a different folder.

### A pairing that the tool starts

`haven device add` and the tool `pair_device` open the window "Add a device" of the Haven app and give
its code. The pairing belongs to the Haven app, not to the tool. So it goes on when the tool ends, and
only the user can confirm the device, in that window. Without the Haven app, the tool gets a reason.

### Tests of the commands and the server

- `HavenCommandsTests` starts the real `havend` and the real `haven`: the commands, the tools of the
  server, a keeper that acts as one of before 0.3.0, and a Haven through the socket of Portal.
- `HavenMCPTests`: the protocol, the input and the new start after an update.
- `ToolPairingTests` and `ToolMessageTests`: the pairing of the tool and the new messages.
- By hand on 2026-12-23, with Haven Dev, Portal Dev and Claude Code 2.1.357. Claude Code in a session
  started a second Claude Code and a terminal, waited for the two and read their answers. A different
  run answered a question with choices, used a template, changed settings and started a pairing. With
  "Look and change" it could not end a session.

### Not verified for the commands and the server

- A session that an installed Haven 0.2.0 started, after the update to 0.3.0.
- The new build of the server that takes the place of the old one, after an update of the installed
  Haven.

## What changes in the code of phase 0

- The keeper gets the watcher client and sends it the changes of the session.
- `haven list` asks the daemon when it runs, and shows the project and the memory. Without the
  daemon, a signed `haven` says that Haven isn't running. Another build then works as in phase 0.
- `haven start` does not change.

## Safety

- In phase 1, the daemon has no connection to a network.
- Only a program of the same macOS user and the same developer team can connect. See "Who can connect".
- The state file and the logs never hold bytes from a session.
- Haven starts the unmodified program. It does not read the output to make a different interface.
- Haven does not read or store a login of an AI tool.
- From phase 3, Haven looks only if the file of a conversation of Claude Code exists. It does not read the file.

## Tests

- **The state.** Unit tests for a write, a file that cannot be read and a file of an older version.
- **The daemon.** Tests with real keepers in a temporary folder: start, list, end, a restart of the
  daemon, a session from the `haven` tool and the removal of a project.
- **The connection.** A test client on the socket: the state, the changes and the terminal of a session.
- **The apps.** By hand, with the approved designs next to the screen.

## Points to verify

Each point gets a test before other work depends on it.

| Point | When | If it fails |
| --- | --- | --- |
| macOS leaves the keepers alone when `havend` stops or starts again. | Step 4. | The keepers start through a small launchd job of their own. |
| The file access that the user gives to Haven also applies to a program in a session. | Step 7. | The setup explains which app needs the access. |
| The start through the login shell works for zsh, bash and fish. | Step 4. | The daemon reads the environment of the login shell one time and starts the program directly. |
| The title that Claude Code sets is equal to the name of its conversation, without an extra sign. | Step 4. | Haven removes the extra sign from the name that it stores. |
## Not in this design

- Pairing, encryption, the device list and the addresses of Haven: phase 2.
- Portal for iPhone and iPad: phase 2. Apple permits an iPhone app only through TestFlight or the
  App Store.
- The six session states, notifications and templates of the user: phase 3.
- Groups and "Move to": phase 4, see "Groups (phase 4)". The Overview of Portal for the Mac and the search on the Mac and the iPhone are built since 2026-12-15 (step 6 of phase 4). The search looks at the name of a session, its earlier names and the name of its project. It also finds an ended session that left the sidebar while Haven keeps it. It does not search the text of a terminal.
- Updates of Haven and of Portal for the Mac: see "Updates (phase 6)". Crash reports: see "Crash reports (phase 6)".

## Order of the work

1. The Xcode project with the targets and the code signing, for the installed apps and for the dev apps.
2. The state and the logic of the daemon in `HavenKit`, with tests.
3. The watcher client in the keeper.
4. The sockets of the daemon and the messages, with tests.
5. `havend` as a background service of `Haven.app`.
6. Portal for the Mac.
7. The Haven app: first-run setup, menu bar panel and settings.
