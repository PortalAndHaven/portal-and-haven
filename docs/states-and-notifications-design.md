# Design of the session states and the notifications for phase 3

Status: Tim approved this note on 12 December 2026. He made the decisions 4 to 10 of the plan of phase 3 on that day. The build changed four points after that: the version of the messages, the time of a report, the process of the tool and the rule for a tool that leaves at the end of a session. Each point says so.
Scope: phase 3. Haven knows what a session does, Portal shows it, and the iPhone gets a notification when a session needs the user. This note also has the templates and "Continue session".

## The job

In phase 3 Haven does five new things:

1. It knows the state of a session: working, input required or done.
2. It tells each Portal that state, with a text for a "Needs you" card.
3. It sends a notification to the devices of the user when a session needs the user or is done.
4. It stores the templates of the user and types the text of a template into a new session.
5. It knows the conversation of an AI tool, so an ended session can continue.

Three rules of the project stay fixed:

- Haven is neutral about the AI tool. The code of Haven has no knowledge of one tool (Tim, 2026-12-12).
- Haven edits no settings file of a different program (Tim, 2026-12-12).
- Haven never reads the screen of a session to find its state, and never reads a login (plan, section 1).

## The two layers

| Layer | Where it is | Setup | What it gives |
| --- | --- | --- | --- |
| 1. Terminal signals | In the keeper of Haven | None | Working, input required and done, for each program that sends the signals |
| 2. The report command | The `haven` tool, called by an adapter of the tool | One switch for each tool | The exact state at once, the text of a question, the id of the conversation |

A report of layer 2 wins over a signal of layer 1. When a tool has its adapter, Haven ignores the signals of that session while the tool runs.

## Layer 1: the terminal signals

A terminal program can send messages to its terminal that are no text for the screen. They are part of the terminal protocol, as the title of the window is. The keeper already reads the title. It now also reads these three:

| Signal | Who sends it | Meaning for Haven |
| --- | --- | --- |
| Progress (`OSC 9;4`) | Claude Code and other tools | State 1, 2, 3 or 4 means working. State 0 means not working |
| Notification (`OSC 9`, `OSC 777`) | Claude Code 6 seconds after a question. The Codex CLI for "approval requested" and "turn complete" | Input required, with the text of the notification |
| Bell (`BEL`) | Many programs | Input required, with no text |

The rules:

- Progress on: the state is working.
- Progress off: the state is done.
- A notification or a bell while the session is not working: the state is input required.
- A key of the user in the session: input required goes back to done.
- A session that never sent a signal has no state. It shows as a terminal.

The keeper keeps the state that the signals give. It sends that state to the daemon over the watcher connection, as it does for the title. The keeper sends no text of the screen. Only the daemon gets the state: `haven list` does not print the text of a notification.

A tool that sends a notification at the end of its work shows as "input required" and not as "done". That is correct enough for a tool without an adapter: the tool asked for the user. Tim approved this on 2026-12-12.

The build added these points:

- The terminal library gives the three signals. So the keeper does not look for them in the bytes of the program. The library gives no notification of the kitty protocol (`OSC 99`). It also gives no notification of more than about 2000 bytes. A tool that knows Ghostty uses `OSC 777` or `OSC 9`.
- A bell less than 1 second after a key of the user does not count. A shell rings the bell when the user types something that it does not accept.
- A notification counts also while the program works: the program asks for the user with it. A bell during work does not count, because a build can ring it. This changes the third rule above for a notification. It agrees with the decision of Tim about a notification at the end of the work.
- A key of the user takes "input required" back to the state before it. That is working or done for a tool that showed progress. A session that had no state has no state again. So a terminal in which only a bell rang shows as a terminal again. A paste and a click count as a key. A move of the mouse over a window does not.
- The end of the progress gives "done" only after "working". It does not answer a question: a session with "input required" keeps that state until an answer of the user or new progress. A shell that removes a progress mark at each prompt gives no state.
- In a session with the shell of the user, progress counts only from a program that the shell started. The prompt of a shell can send progress marks too. A program that ended directly after its mark could never end it. Such a mark would stay for the life of the session.
- A tool that leaves sends no signal for that. When the program that showed the progress is gone, the states working and done go away. The session then shows as a terminal again. The keeper looks each second while such a program exists. "Input required" stays until an answer of the user: a short command can ring the bell at the end of long work.
- In a session that Haven started with a command, such as Claude Code, the program is the tool. Each signal counts there. The session ends when the tool ends. The same applies when the user replaces the shell with a program (`exec`).
- While an AI tool reports for a session through layer 2, the signals of that session do not count.

## Layer 2: the report command

The `haven` tool gets one new command:

```
haven report <state> [--tool <id>] [--process <pid>] [--text <text>] [--conversation <id>] [--conversation-file <path>] [--at <time>]
```

| State | Meaning |
| --- | --- |
| `started` | The tool started in this session, or it has a new conversation |
| `working` | The tool works |
| `needs-input` | The tool waits for the user. `--text` is the question or the description of the action |
| `done` | The tool ended its answer, or the user stopped it |
| `ended` | The tool left the session |

How it works:

- The command reads the session from the variable `HAVEN_SESSION`. Without that variable it does nothing and ends with no error. So an adapter is safe in a terminal outside Haven.
- The keeper gives each session a second variable, `HAVEN_TOOL`: the full path of the `haven` tool of this Haven. An adapter calls that path. So Haven Dev and the installed Haven each get their own reports.
- The command never waits for the tool that called it. When the daemon does not answer in 1 second, the command ends with no error.
- A report has the time of its event. The daemon ignores a report that is older than the last one. So two reports that arrive in the wrong order do no harm.
- `--at` is the time of the event in seconds since 1970, with a fraction. Without it, the time is the start of the command. The daemon never uses a time that is later than its own clock. So a wrong clock cannot block the later reports. The command uses the time of now for a value that is no number, that is negative or that is later than now. (Added in the build.)
- Only a program of the same macOS user and the same developer can reach the daemon, as for each other command. A device cannot send a report.
- The daemon keeps the state and the text in memory. They are not in the state file and not in a log.
- The daemon keeps the id of the tool in the state file. So a session still shows as a session of its tool after a restart of the daemon. It then has no state until the next report.
- A report without `--tool` keeps the tool that the session has. An adapter gives `--tool` with each report, so the daemon knows the tool again after its restart.
- `started` for the conversation that the session has already changes no state. Claude Code sends it after `/compact`. `started` for a new conversation, or without a conversation, removes the state: the tool waits for its first prompt.
- A later report of the same conversation can leave out `--conversation-file`. The daemon keeps the file that it has.
- The daemon refuses a tool id of more than 64 bytes, a conversation id of more than 256 and a file path of more than 1024.
- When the daemon refuses a report, the command writes one line with the reason to its error output and still ends with no error. A Haven that does not run, that does not answer or that closes the connection gives no line. A Haven of an older version closes the connection, because it does not know a report.
- A value of an option can start with a hyphen, such as the text "--force push?".

**The process of the tool.** (Added in the build, after a code review.) `--process` is the process id of the tool. An adapter gives it with each report. It does three things:

- A tool that crashes cannot report `ended`. The daemon looks each second if the process of the tool still runs in the session. When it is gone, the session shows as a terminal again.
- A session shows one tool. A second tool can run in the same session, for example when Claude Code starts `claude -p` for a task. While the process of the first tool runs, the daemon ignores each report of a different process. So the end of the second tool does not remove the first tool.
- A report can arrive after its tool crashed. The daemon ignores a report of a process that does not exist anymore, except `ended`.

A process that runs outside the session, such as a tool in a terminal multiplexer, gives no such check. The daemon then uses each report, as for an adapter without `--process`.

## An adapter

An adapter connects one AI tool to the report command. It is a folder in the Haven app, and it is data, not code of Haven:

| Part | Content |
| --- | --- |
| The definition | The name of the tool, the name of its program, and the commands that install the adapter, remove it and check it |
| The extension | What the tool needs: a plugin, a hooks file or a config part |
| The continue command | How the tool opens an old conversation, with a place for the id |

Haven shows each adapter whose program it finds on the Mac, in the step "AI tools" of the first run and on the tab "AI tools" of the settings. For a tool with its switch on, Haven runs the install command of the definition. For a switch that goes off, it runs the remove command. Haven runs these commands in the login shell of the user, as it starts a session.

### The adapter for Claude Code

- The extension is a plugin of Claude Code with a hooks file. Haven installs it with the plugin command of Claude Code, from the folder in the Haven app. Claude Code writes its own settings.
- Each hook calls `"$HAVEN_TOOL" report ... --tool claude-code --process $PPID` and does not wait for it. In a hook, `$PPID` is the process of Claude Code. A test with Claude Code 2.1.346 on 2026-12-12 showed this for `SessionStart`, `UserPromptSubmit`, `Stop` and `SessionEnd`.
- The test of 2026-12-12 (`docs/claude-code-events-test.md`) gives the events:

| Event of Claude Code | Report |
| --- | --- |
| `SessionStart` | `started`, with the id and the file of the conversation |
| `UserPromptSubmit` | `working` |
| `PermissionRequest` | `needs-input`, with the description of the command, the question or "Wants your approval for a plan" |
| `PostToolUse` | `working` |
| `Stop` | `done` |
| `Interrupt` | `done` |
| `StopFailure` | `needs-input`, with the kind of the error |
| `SessionEnd` with the reason `clear` or `resume` | Nothing. `SessionStart` follows with the new conversation |
| `SessionEnd` with a different reason | `ended` |

The text of a report has a maximum of 200 characters. The command cuts a longer text.

## The state of a session

A session has one of the six states of the designs:

| State | When |
| --- | --- |
| Working | The last report or signal says working |
| Input required | The last report or signal says that the tool waits for the user |
| Done | The tool ended its answer and waits for the next prompt |
| Ended with an error | The program of the session stopped with an error, as in phase 1 |
| Ended | The program of the session ended, as in phase 1 |
| Terminal | No AI tool reports in this session |

A new Claude Code session that waits for its first prompt has no answer yet. It shows the mark of a running session of phase 1 until the first report.

**A session follows its program.** After `started`, the session shows as a session of that tool, with its states. After `ended`, it shows as a terminal again. This works in a terminal session in which the user starts the tool by hand, because the hook has the variable of that session. Without the adapter, a terminal session with a tool in it shows the states of layer 1 and keeps the look of a terminal.

**The end of a session.** The rules of 2026-12-06 for the end of a session use the kind of the session at that moment. A terminal session in which Claude Code runs at the end counts as a Claude Code session: Haven keeps it for search and for "Continue session".

A tool can leave together with its session, in two ways. (Added in the build.)

- Haven ends the session. The tool in it then leaves a moment before the program stops.
- The tool is the program of the session, for example after `haven start -- <tool>`. The session then ends because the tool left.

In the two cases the tool counts as the tool of the session at the end. The rule: the tool left less than 3 seconds before the end started, or after that. An end on request starts with the request. The keeper tells the daemon how long before the end of the program the request came. Each other end starts when the program stops. A tool that left earlier does not count.

The conversation of a session stays when its tool reports `ended`. A session that Haven started as Claude Code ends after Claude Code left it, and "Continue session" needs the conversation then.

## What Portal gets

The message with a session gets four new optional parts: the state, the text for the card, the id of the tool that runs, and a mark that the session can continue. The first three are built. The mark comes with "Continue session", together with the request that continues a session.

The version of the messages stays 4. (Changed in the build: an earlier text of this note said 5.) Haven refuses a client with a different version. A version 5 would stop each Portal that is installed until it gets a new build. With the same version, an older Portal ignores the new parts and shows the two states of phase 1. The report of the `haven` tool is a new message type. An older Haven closes the connection of a tool that sends it, and the command then ends with no error.

Portal gets the id of the tool, such as `claude-code`. The name of the tool for the user comes from its adapter, with the adapters.

Portal shows:

- The mark and the badge of the state in each list.
- The "Needs you" cards on the iPhone, with the text and the path of the session.
- The count of sessions that need the user: in the line at the bottom of the sidebar on the Mac, in the menu bar panel of Haven and in the menu bar item of Portal for the Mac.
- A notification of macOS from Portal for the Mac, for a session on the same Mac. It follows the same rule as the notification through iCloud. The switches for the Mac come with the settings window of Portal in phase 4.

## The notifications

### The note in iCloud

Haven writes one small record for each notification, into the private iCloud database of the user, in the container `iCloud.nl.roodfruit.haven`:

| Field | Content |
| --- | --- |
| The Haven | Its id and its name |
| The session | Its id and its name |
| The project | Its name |
| The kind | "Needs input" or "done" |
| The time | When Haven wrote the note |

The note never has the text of a question or a text of the screen (security rule 10, and decision 6).

### When Haven writes a note

1. A session goes to "input required" or to "done".
2. No Portal shows that session at that moment.
3. Haven waits 5 seconds. The first two points are still true.
4. The switch "Send notifications to your devices" is on, and the Mac has an iCloud account.

Haven deletes the note when the session leaves that state, and each note after 24 hours.

### What Portal does

- Portal for the iPhone asks iOS for notifications one time. It makes a subscription in iCloud for new notes. Apple then sends a notification for each note, also when Portal is closed.
- A small part of Portal, a notification extension, makes the text on the iPhone before iOS shows it. The title is "TT-412 payment retry needs you". When Portal on this iPhone has two or more Havens, it is "TT-412 payment retry (Mac Mini) needs you" (decision 6). The second line is the project and the state: "Acme Booking API · Input required".
- The extension knows the number of Havens from a small shared setting of Portal. It has no key of a Haven and it opens no connection.
- A tap on a notification opens Portal at that session, after the lock.
- Portal removes the notifications of a session from the list of iOS when the user opens that session.
- The two switches "A session needs input" and "A session is done" of the settings of Portal stay on the device (decision of 2026-12-05).

### The servers of Apple

A dev build uses the test servers of Apple for iCloud and for push. A released build uses the production servers. The test of step 1 runs on the test servers.

## The templates

Haven stores the templates, and each Portal of that Haven shows the same ones (decision of 2026-12-04).

| Part of a template | Content |
| --- | --- |
| Name | The text in the list |
| Program | Terminal, or a tool that Haven has an adapter for |
| Text | What Haven types at the start, with `{1}`, `{2}` and so on for the values |
| Variables | For each number: a question and a type (number, text or a choice from a list) |
| Project | A fixed project, or "Ask at start" |

- The templates Terminal and Claude Code are fixed. The user cannot change or delete them.
- The list shows the fixed templates first. The user sorts the other ones by name or by hand.
- Portal asks for each value and shows the final text. Portal sends that text with the start of the session.
- Haven types the text when the program is ready: after the report `started` for a tool with an adapter, and after the shell is idle for a terminal. Without a report, Haven waits until the session gave no output for 2 seconds.
- Haven types the text and the Enter key as two parts with a short wait between them. The test of 2026-12-12 showed that Claude Code takes a fast text with its Enter as a paste.
- The field "Group" of a template waits for the groups of phase 4.

## Continue session

- Haven stores the id and the file of the conversation of a session, from the report `started`. It stores no text of the conversation.
- An ended session with a conversation shows "Continue session". Haven then starts a new session in the same folder, with the continue command of the adapter and the id.
- The daemon looks one time each day if the file of the conversation still exists. It never reads the file. When the file is gone and the 30 days are over, Haven removes the ended session (decision of 2026-12-05).

## The Haven app

- The first run has five steps: Permissions, AI tools, Connection, Devices and Ready. The frames of the step "AI tools" are approved (page Haven, slides 4 to 6).
- The settings have six tabs: General, AI tools, Devices, Network, Updates and Advanced. The frames are approved (slides 56 to 68). The window has a minimum height of 370 points.
- The tab General has the switch "Send notifications to your devices" and the state without an iCloud account.
- The tabs Network and Advanced have the same Apple symbols as the Nexus app.

## Safety

- Haven never reads, stores or sends a login of an AI tool. An adapter reports a state, a short text and the id of a conversation.
- The text of a question exists only in the memory of the daemon and of Portal. It is in no file, no log and no notification.
- A note in iCloud has names only: the Haven, the session and the project. It is in the private database of the user.
- The signals of layer 1 are messages of the terminal protocol. Haven builds no second interface from the screen of a tool.
- Haven installs an adapter only after the user turned its switch on, and only with the install command of the tool itself.

## Tests

- **The state.** Unit tests for each report and each signal, for a report that is older than the last one, and for a report for a session that Haven does not know.
- **The keeper.** A test program sends each signal. The test checks what the daemon gets.
- **The report command.** With the variable, without it, and with a daemon that does not answer.
- **The adapter.** A script runs Claude Code in a session of Haven Dev with the plugin, as the test of 2026-12-12 did, and checks each state.
- **The templates.** Unit tests for the values and the final text, and a test that types a text into a test program.
- **The notifications.** The test of step 1, and tap tests in the simulator for the screens of Portal.

## Points to verify

Each point gets a test before other work depends on it.

| Point | When | If it fails |
| --- | --- | --- |
| The notifications of iCloud arrive each time and fast. | Step 1, the result comes on 2026-12-15. | Tim chooses between iCloud with its faults and a service such as ntfy. |
| The keeper gets the three signals from the terminal library. | Step 4. It passed on 2026-12-12. | The keeper looks for the signals in the bytes of the program itself. |
| The background program of Haven can write to iCloud. | Step 1. | The Haven app writes the notes. The daemon asks the app. |
| A subscription in iCloud counts for one device, so the two switches of Portal work for each device. | Step 6. | The notification extension hides a notification that the device does not want. That needs a permission of Apple. |
| The notification extension can read the number of Havens. | Step 6. | The title always has the name of the Haven. |
| The plugin command of Claude Code installs a plugin from a folder in the Haven app, and the plugin still works after an update of Haven. | Step 4. | Haven installs the plugin again after each update. |
| A hook that does not wait adds no delay to Claude Code. | Step 4. | The hooks send the reports through a small background process. |
| Claude Code reports a login that expired with `StopFailure`. | When it happens. | The session shows "done". The signal of layer 1 still gives "input required". |

## Not in this design

- States for a tool without an adapter and without terminal signals: such a session shows as a terminal.
- The name of a tool for a session without an adapter. Haven can see the name of a program in a session. That is for later.
- An adapter for the Codex CLI or a different tool: with the guide of phase 6.
- The Nexus connection: with the Preview screen of phase 4 (decision of 2026-12-05).
- Groups, search, Overview and Portal for iPad: phase 4.
- The settings window of Portal for the Mac: phase 4.
- A released build with iCloud on the production servers: phase 6.

## Order of the work

1. The state in the daemon, the report command and the messages for Portal, with tests.
2. The signals in the keeper.
3. The adapter for Claude Code, and the step "AI tools" and the tab "AI tools" in the Haven app.
4. The settings of Haven with six tabs.
5. The states and the "Needs you" cards in Portal for the Mac and for the iPhone, and the menu bar item of Portal.
6. "Continue session".
7. The notifications: the note, the extension and the settings.
8. The templates.

## Decisions for Tim

Made on 2026-12-12:

- Decision 4: the two layers, the adapters, the step "AI tools" and the tab "AI tools".
- Decision 5: a notification only when no Portal shows the session, after a wait of 5 seconds.
- Decision 6: the names in a notification, with the name of the Haven when Portal has two or more Havens.
- Decision 7: the text of a "Needs you" card is the text that the tool reports.

- Decision 8: no link between Haven and Nexus in phase 3.
- Decision 9: Haven itself shows a notification on the Mac for a pairing and for a VPN that is off. Phase 3 builds it, with the row "Show notifications" of the first run.
- Decision 10: the tap tests stay outside the repository until phase 6.
- A tool without an adapter can send a notification when it is done. Haven cannot see if the tool is done or has a question. Such a session shows "input required", and the user gets a notification for it.
- Claude Code can stop with an error of the AI service, such as a rate limit or a login that expired. The session then shows "input required" with the kind of the error, because the user must do something. The user gets a notification for it.

No decision is open.

## Known limits of the build

- A tool whose adapter gives no `--process` and that crashes in a terminal session sends no `ended`. The session then shows as a session of that tool, with its last state, until the next report or the end of the session.
- Two tools that run side by side in one session, for example in a terminal multiplexer, share one state. The session shows the tool of the last report.
- A terminal session counts as a session of its tool when the user leaves the tool and ends the shell less than 3 seconds later. The same applies to a tool that crashed about a second before that. Haven then keeps the ended session for search. It is not in the sidebar.
- The terminal signals are a guess without a setup. Three cases give a state that is not correct. Inside a second shell, for example after `ssh` or `bash`, a program that ends directly after its progress mark leaves "working" until that shell ends. A tool that the user stops with Ctrl+Z keeps its state. A program that leaves a helper process behind keeps its state while the helper runs.
- After the report `ended` of a tool, the session can show the state of the terminal signals for a moment, until its shell is back.
- Portal for the Mac still decides with the kind of the program if a session is active. It uses the new state when Portal shows the states (point 5 of the order of the work).
