# Design of the session states and the notifications for phase 3

Status: Tim approved this note on 12 December 2026. He made the decisions 4 to 10 of the plan of phase 3 on that day. The build changed these points after that: the version of the messages, the time of a report, the process of the tool, the rule for a tool that leaves at the end of a session, the place of the extension of an adapter, the events of the adapter for Claude Code and the one terminal signal that counts while a tool reports. Each point says so.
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

One signal still counts. (Added in the build.) A tool reports its question at once, but it can be late with the answer of the user. Claude Code reports again only when the action that the user allowed is done. A test with a command of 8 seconds showed "input required" for 8 seconds after the answer "yes". The progress mark of the terminal comes at the moment of the answer. So when the terminal starts to show progress while the tool waits for the user, the tool works again. A report of that same question that arrives after that moment changes nothing. This rule uses a fact about Claude Code from the test: it shows no progress while a question is on the screen.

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
- While an AI tool reports for a session through layer 2, the signals of that session do not count. The one exception is the start of progress while the tool waits for the user.

## Layer 2: the report command

The `haven` tool gets one new command:

```
haven report <state> [--tool <id>] [--process <pid>] [--text <text>] [--conversation <id>] [--conversation-file <path>] [--at <time>] [--haven <name>]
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
- A tool that starts with a prompt reports its start and its work at almost the same moment. The report of the start can arrive last. Such a report still gives the conversation when the session has none. It does not remove the state "working" that the same process reported. (Added in the build.)
- A later report of the same conversation can leave out `--conversation-file`. The daemon keeps the file that it has.
- The daemon refuses a tool id of more than 64 bytes, a conversation id of more than 256 and a file path of more than 1024.
- When the daemon refuses a report, the command writes one line with the reason to its error output and still ends with no error. A Haven that does not run, that does not answer or that closes the connection gives no line. A Haven of an older version closes the connection, because it does not know a report.
- A value of an option can start with a hyphen, such as the text "--force push?".
- `--haven` is the name of the Haven that added the extension: `haven` for Haven and `haven-dev` for Haven Dev. A Haven with a different name ignores the report. A Mac can have the two apps, each with its own copy of an extension. The tool runs the two copies for each event. With this option a session gets each report one time. A Haven without the extension gets none. (Added in the build.)
- A session from the `haven` tool arrives at Haven with the next look at the folder of the sessions, one time each second. A tool that is the program of such a session can report before that look. Haven then looks first. (Added in the build.)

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

The build added these points:

- The adapters are in the folder `Adapters` of the repository. Each adapter has the file `adapter.json` with the definition and the folder `extension`. A build copies the folder into the resources of the Haven app.
- The definition has three commands: check, install and remove. The check command ends with no error when the tool has the extension and uses it. Haven shows a tool when its login shell knows the program of the definition.
- After the install command and after the remove command, Haven runs the check command. The result of the check tells if the change worked. The status of an install command of a tool is not the same for each case.
- The commands are in the language of `sh`. A login shell with a different language starts `/bin/sh` for them and still gives its PATH. fish is such a shell. A command has a time limit: 20 seconds for a check and 120 seconds for a change. After that time Haven stops the shell and each program that the command started.
- A check with no answer is no "tool not found". Haven then keeps what it showed before. When Haven showed nothing before, the step and the tab say "Couldn't check this Mac for AI tools." with the button "Try again". The frames of this state have the name "No answer".
- Haven gives the tool a copy of the extension, in its own support folder (`~/Library/Application Support/Haven/Adapters/<id>`). (Changed in the build: the note said "from the folder in the Haven app".) There are two reasons. The first is the path: Claude Code loads a plugin from the folder that it got at the install. A move or an update of the app changes the path of a folder in the app. The second is the name: Haven and Haven Dev can be on one Mac. A tool keeps one extension for each name. So Haven writes its name into the copy: `haven` or `haven-dev`.
- At each start, the Haven app compares a copy that exists with the extension in the app. It writes the copy again when the two are different. So a new version of Haven brings a new version of the extension, with no command of the tool.
- The definition has the continue command in the part `continue`, with the mark `{conversation}` for the id. For Claude Code it is `claude --resume {conversation}`. An adapter without this part gives no "Continue session".
- The background program of Haven reads the definitions at its start, from the folder of the adapters in the Haven app. It needs only the continue command.

### The adapter for Claude Code

- The extension is a plugin of Claude Code with a hooks file. Haven installs it with the plugin command of Claude Code (`claude plugin install <name> --marketplace <folder>`). Claude Code writes its own settings.
- Each hook runs one script of the plugin with the name of its event. The script calls `"$HAVEN_TOOL" report ... --tool claude-code --process $PPID --haven <name>`. Claude Code does not wait for a hook: it starts the script in the background in 1 to 5 milliseconds. In a hook, `$PPID` is the process of Claude Code.
- The script uses only programs of macOS: `/bin/sh` and `plutil`, which reads one value of the event.

The events changed in the build, after a test with Claude Code 2.1.346 in a test Haven on 2026-12-12. The reason is that more than one question can wait for the user at the same time. Claude Code and each of its subagents can ask one. Claude Code tells when a question starts. It gives no event when the next question comes on the screen. With the first table of this note, a question of a subagent that waited behind a question of Claude Code showed as "done".

So the script keeps two things in a folder for temporary files. The first is one file for each question that waits. The second is what Claude Code itself did last: work, the end of an answer or a stop with an error. Each report gives the state that follows from the two: the oldest question that waits, or else what Claude Code did last.

Claude Code shows the questions in the order in which they came. So when a question has its answer, each question before it has its answer too. The script uses this, because Claude Code gives no event for the answer "yes" to a long action until that action is done.

| Event of Claude Code | What the script does |
| --- | --- |
| `SessionStart` | Reports `started`, with the id and the file of the conversation. It forgets the questions, except after `/compact`. It keeps what Claude Code did last: a Claude Code that starts with a prompt can report that prompt first |
| `UserPromptSubmit` | Claude Code works. Its own question is gone. After a prompt that the user typed, each question is gone |
| `PermissionRequest` | A question waits for the agent of the event: Claude Code itself or one subagent |
| `Notification` for a question | A question waits, when no question waits yet. Claude Code sends it about 6 seconds after a question. Some questions give no other event, such as the network question of a command in the sandbox |
| `PostToolBatch` | The tools of one step of an agent are done. The question of that agent is gone, with each question before it |
| `SubagentStop` | The question of that subagent is gone |
| `Stop`, `Interrupt` | Claude Code is done. Its own question is gone, with each question before it. An answer "No" gives `Interrupt` |
| `StopFailure` | Claude Code stopped with an error. The session needs the user until the next prompt. The card shows the kind of the error |
| `SessionEnd` with the reason `clear` or `resume` | Nothing. `SessionStart` follows with the new conversation |
| `SessionEnd` with a different reason | Reports `ended` |

`PostToolBatch` comes one time for each step, after each tool of the step. `PostToolUse` comes for each tool and also for the tools of a subagent. So with `PostToolUse` a tool of a subagent would end the question of Claude Code. The script starts no `haven` program for a `PostToolBatch` while no question waits.

The text of a question, for the card "Needs you":

| Question | Text |
| --- | --- |
| A question with choices | The question itself |
| A shell command | "Asks to run a command: " and the description that Claude Code wrote, or "Asks to run: " and the command |
| A change of a file | "Asks to edit README.md", "Asks to write notes.txt" or "Asks to read hosts" |
| A plan | "Asks you to approve a plan." |
| A tool of an MCP server | "Asks to use create_issue from github" |
| A different tool | "Asks to use " and the name of the tool |
| A question with only a notification | The text of the notification, such as "Claude needs your permission" |
| An error of the AI service | "Stopped at a usage limit.", "Stopped because the login didn't work." and a text for each other kind |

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

A new Claude Code session that waits for its first prompt has no answer yet. It shows the mark of a running session of phase 1 until the first report. Its text in a list is the name of the tool.

A session that Haven lost shows the mark of an error and the text "Lost", as in phase 1.

**An active session.** A session that runs is active when it is a session of an AI tool, or when it has a state from the terminal signals. A terminal with only its shell is not active. The second question of "Remove project" lists the active sessions (decision of 2026-12-05).

**A session follows its program.** After `started`, the session shows as a session of that tool, with its states. After `ended`, it shows as a terminal again. This works in a terminal session in which the user starts the tool by hand, because the hook has the variable of that session. Without the adapter, a terminal session with a tool in it shows the states of layer 1 and keeps the look of a terminal.

**The end of a session.** The rules of 2026-12-06 for the end of a session use the kind of the session at that moment. A terminal session in which Claude Code runs at the end counts as a Claude Code session: Haven keeps it for search and for "Continue session".

A tool can leave together with its session, in two ways. (Added in the build.)

- Haven ends the session. The tool in it then leaves a moment before the program stops.
- The tool is the program of the session, for example after `haven start -- <tool>`. The session then ends because the tool left.

In the two cases the tool counts as the tool of the session at the end. The rule: the tool left less than 3 seconds before the end started, or after that. An end on request starts with the request. The keeper tells the daemon how long before the end of the program the request came. Each other end starts when the program stops. A tool that left earlier does not count.

The conversation of a session stays when its tool reports `ended`. A session that Haven started as Claude Code ends after Claude Code left it, and "Continue session" needs the conversation then.

## What Portal gets

The message with a session gets five new optional parts: the state, the text for the card, the id of the tool that runs, a mark that the session can continue, and the id of the ended session that this session continues. The request that continues a session is a new message type.

The version of the messages stays 4. (Changed in the build: an earlier text of this note said 5.) Haven refuses a client with a different version. A version 5 would stop each Portal that is installed until it gets a new build. With the same version, an older Portal ignores the new parts and shows the two states of phase 1. The report of the `haven` tool is a new message type. An older Haven closes the connection of a tool that sends it, and the command then ends with no error. Portal sends the request that continues a session only for a session with the mark. An older Haven gives no mark, so it never gets that request.

Portal gets the id of the tool, such as `claude-code`. The name of the tool for the user comes from its adapter, with the adapters.

Portal shows:

- The mark and the badge of the state in each list. The menu bar panel of Haven shows the same mark for each session.
- The "Needs you" cards on the iPhone, with the text and the path of the session. A card shows a maximum of three lines of the text. A tool can report no text. The card then has no third line.
- The count of sessions that need the user on the Mac, in two places. The first place is the menu bar item of Portal. The second place is the line "9 sessions · 2 need you" below the name of the Mac, on the screen with no chosen session. The frames show this line on the screen Overview, which comes in phase 4. Tim chose the screen with no chosen session until then (2026-12-12).
- The panel of the menu bar item of Portal for the Mac, with the list "Needs you". A click on a session opens it in the window of Portal. Without a connection to Haven the panel shows no list and no count. The item "Settings…" of the frame comes with the settings window in phase 4 (Tim, 2026-12-12).
- Portal for the Mac keeps running after its window closes, so the menu bar item stays (Tim, 2026-12-12). "Open Portal" shows the window again.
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
| Icon | One of 12 icons, for the lists |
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

The build added these points:

- A template has an icon. The user chooses one of 12 icons. Tim decided this on 2026-12-13.
- The keeper of a session types the text. The background program does not. The keeper sees the output of the session and it has the clock.
- The background program gives the text to the keeper directly after the start of the session, with the keeper message `start text`. It tells the keeper about the report `started` with the keeper message `program is ready`. The keeper takes the two messages only from the background program, and not from a window of the session.
- The keeper types the text in one of three cases. In the first case, the tool reported `started` and the session gave no output for 0.5 seconds. In the second case, the shell of a terminal session has the keyboard and the session gave no output for 0.5 seconds. In the third case, the program wrote to the screen and the session gave no output for 2 seconds.
- A session of an AI tool starts through the login shell of the user. The output of that shell before the tool runs does not count. The keeper uses three signs that the tool runs: the program file of the process changed, a different process group has the keyboard, or 10 seconds passed. An interactive shell also gives the keyboard to each command of its start files. So the second sign counts only while the same group keeps the keyboard. When that group leaves, its output does not count. After 10 seconds with no sign, the output of before counts too.
- In a terminal session the text is for the prompt of the shell. So it waits while a command of the start files of the shell has the keyboard, for a maximum of 10 seconds. After that time the command can be a program that stays, such as a terminal multiplexer.
- The Enter key comes 0.25 seconds after the text. It waits longer while the program did not read the text yet. A program that does not read the text for 60 seconds gets no Enter key.
- A text that waited 60 seconds is gone. The user can type in the session by then.
- A program that asked for paste marks gets the text as a paste. It then reads a line break as a part of the text. A program that asked for each key as an escape sequence gets the Enter key in that form.
- The keeper never types a control character of a text. Only the line break and the tab stay. So a template cannot send a key such as Escape or Ctrl+C. Without paste marks the keeper types a tab as four spaces, because the Tab key completes a word in a shell.
- The limits: a name of 64 characters, a text of 10,000 characters, the marks `{1}` to `{20}`, 20 choices of 64 characters for one variable and a value of 1,000 characters. A Haven stores a maximum of 100 templates.
- The variables follow the text. A new mark gives a new variable that asks for a text. Its question is "Value 2" for the mark `{2}`. A variable whose mark left the text goes away. While the screen of the template is open, that variable comes back with its question, its type and its choices when its mark comes back. A cut and a paste of a mark then loses nothing.
- A change of the sort keeps the order that the user set by hand. The user gets that order back after a time with the sort by name.
- A number takes only digits. A choice with no choices asks for a text.
- Portal sends three new requests: save a template (155), remove a template (156) and set the order (157). Haven sends the new message `templates changed` (213). The state message has the templates. The version of the messages stays 4.
- An older Portal closes its connection on a message type that it does not know. So Haven sends `templates changed` only to a client whose `hello` has the mark `followsTemplates`. Portal sends a request about a template only to a Haven whose state has templates. For a Haven with no templates in its state, Portal tells the user to update Haven.
- The start request has the new optional part `text`. Portal fills in the values and sends the final text. Haven does not get the values as separate parts.
- Haven starts no session for a final text of more than 128 KB. Portal then shows the reason. The keeper takes a text of twice that length, so it never drops a text that Haven accepted.
- The tool can report `started` before the keeper has the text. The background program then tells the keeper about the report directly after the text.
- A fixed project of a template is the chosen project in step 2 of "New session". The user can choose a different one there. A template with no fixed project keeps the project that the user chose before.
- "New session" shows a choice with a few choices as a row of segments. It shows a choice with more choices as a menu: from 4 choices on the iPhone and from 5 on the Mac.
- "New session" shows the text "Sends ..." only for a template with variables. A variable with no value yet shows as its mark in that text. On the iPhone the sheet scrolls so that the text stays in view above the keyboard, when the field with the keyboard is the last field or the one before it. The row of a template tells what the template asks for: a number, 3 values or nothing.
- "Delete template" asks first, as "Remove project" does. Haven deletes the template from every device. Sessions that the template started keep running.
- On the iPhone the screen of a template has no cancel. "Done" and the back button save. A close of "New session" saves too, also from the screen of a variable, the icon or the project. Portal does not keep a new template that the user did not change. An empty name keeps the name of before.
- The screen of a template follows a change from a different device while the user has no change of their own. When a different device deletes the template, the screen closes and saves nothing. The window of the Mac does the same.
- On the Mac the templates have a window of their own. The window saves 0.4 seconds after a change. An empty name keeps the name of before there too, and the other changes still go to Haven. A save that fails shows its reason one time until a save works again, and the next save sends the change again. The user cannot choose the fixed templates in its list.
- The window "Templates" opens from the sheet "New session", and the sheet stays open. Cmd+W closes the window "Templates" then. Cmd+Up and Cmd+Down move the cursor in its text fields and do not change the session of the main window.
- The field for the text shows each mark in the colors of a token of the frames. The editor of the system cannot draw the round box of the frames around a part of its text. So a mark has a color box with square corners and no room around it.
- A test by hand with Claude Code 2.1.346 passed on 2026-12-13. The text `/cost` ran as a command. A text of two lines went in as one prompt. With the plugin of Haven the text came 1.1 seconds after the start. Without the plugin it came after 2.8 seconds.
- The frames are in the sections "Templates" and "New session" of the page Portal. The build added these frames: "Templates · iPhone · Own order", "Template · iPhone · New", "Template · iPhone · Icon", "Template · iPhone · Project", "Template · iPhone · Delete", "Variable · iPhone · Text", "Templates · Mac · New template", "Templates · Mac · No templates", "Templates · Mac · Delete", "New Session · iPhone · Many choices" and "New Session · Mac · Many choices". Each one has a dark version.

## Continue session

- Haven stores the id and the file of the conversation of a session, from the report `started`. It stores no text of the conversation.
- An ended session with a conversation shows "Continue session". Haven then starts a new session in the same folder, with the continue command of the adapter and the id.
- The daemon looks one time each day if the file of the conversation still exists. It never reads the file. When the file is gone and the 30 days are over, Haven removes the ended session (decision of 2026-12-05).

The build added these points:

- An ended session can continue when four things are true. It was a session of an AI tool at its end. Haven has its conversation. The adapter of that tool has a continue command. The file of the conversation still exists, when the tool gave the place of the file. A terminal that crashed after its tool left has nothing to continue. A folder does not count as the file of a conversation.
- The id of a conversation comes from a program in a session. So Haven accepts only an id of letters, digits, `-`, `_` and `.` that starts with a letter or a digit. A different id could be read as an option of the tool. Such a session gets no "Continue session".
- The tool starts through the login shell of the user, as a new session of Claude Code does. The tool is the program of the new session, also when the ended session was a terminal.
- The new session takes the place of the ended one. It has the same project, the same folder, the same names and the same conversation. Haven removes the ended session from its history. So a search finds one session for one conversation.
- The message of the new session names the ended session that it continues. Haven sends the new session first and removes the ended one after that. So each Portal that shows the ended session shows the new session in its place, also a Portal that did not ask.
- The program of the new session has no terminal title at its start. The new session keeps the title of the ended one until its program sets a title. The state file keeps this, so a new start of the background program does not remove the title.
- The new session is a session of its tool from its start, also before the first report of the tool. At its end it counts as a session of that tool, also when the tool reported nothing. So a new session that stops at once keeps the conversation and shows "Continue session" again.
- Haven starts no tool for a folder that is gone. Portal then shows the reason.
- The state file gets the new session and the history loses the ended one, or neither. When a file does not take its change, Haven stops the new program and the ended session stays. A new session from Portal follows the same rule since this unit: Haven stops its program when the state file does not take it.
- Until search exists, Portal shows an ended session only when it crashed or when Haven lost it. So "Continue session" is in the panel of those two states. The frames are "Session · iPhone · Ended", "Session · Mac · Ended" and the two frames "Lost". A session that cannot continue shows only "Close": the frames "Ended · Cannot continue" and "Lost · Cannot continue".
- On the Mac the panel is at the top of the session, below the toolbar. Before, it was below the terminal. Tim asked for this on 2026-12-13. On the iPhone the panel stays at the bottom, where the thumb reaches its buttons.
- After the 30 days, an ended session stays while the file of its conversation exists. An ended session with no file of a conversation goes after the 30 days.

## The Haven app

- The first run has five steps: Permissions, AI tools, Connection, Devices and Ready. The frames of the step "AI tools" are approved (page Haven, slides 4 to 9).
- The settings have six tabs: General, AI tools, Devices, Network, Updates and Advanced. The frames are slides 64 to 84. Tim approved them. Six of them came later, on 2026-12-12. Three are the states "No network", "VPN off" and "Address in use" of the tab Network (slides 79 to 81). Three are the state "Haven does not run" of the tabs General, Devices and Network (slides 66, 77 and 82). The window has a minimum height of 370 points.
- While Haven does not run, the tabs General, Devices and Network show a notice at the top of the tab. The app then names no network and shows no empty list of devices, because it does not know them.
- Haven sends its state at the start of each connection. Until that state arrives, the menu bar panel shows only "Starting Haven…", with no list of sessions and no list of devices. The frame is "Menu bar panel · Starting" (slide 39).
- In the first run of a new user, the switch of each tool that Haven finds starts on. Haven adds and removes the plugins when the user clicks "Continue". When a tool did not take its plugin, the step stays and shows the frame "Plugin not added". The next "Continue" goes on without the plugin. A later first run shows what each tool has now.
- On the tab "AI tools", a change of a switch adds or removes the plugin at once.
- The look for the tools and a change of a plugin take one or two seconds. In that time the footer of the step shows "Looking for AI tools…", "Adding the plugin…" or "Removing the plugin…". The tab shows a wait sign next to the switch. The frames of these states have the names "Looking" and "Adding the plugin". Tim approved them on 2026-12-12, with the frames "No answer".
- The tab General has the switch "Send notifications to your devices" and the state without an iCloud account. The build adds them together with the notifications (point 7 of the order of the work).
- The tabs Network and Advanced have the same Apple symbols as the Nexus app.
- The build has four tabs until phase 6: General, AI tools, Devices and Network. The tabs Updates and Advanced come together with the update check and the crash reports. Tim decided this on 2026-12-12.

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
- **The adapter.** Unit tests give the script of the plugin each event as Claude Code sends it and read what it reports. Unit tests with a test tool check the copy of an extension and the three commands. One test runs the plugin commands of the real Claude Code with a config folder of the test. A Mac without Claude Code skips it. A test by hand ran Claude Code with the plugin in a session of a test Haven: a permission question with the answers "yes" and "No", a question with choices, a question of a subagent behind it, `/clear` and `/exit`.
- **Continue session.** Unit tests with a test tool as the continue command: the tool gets the id in the folder of the session, the new session takes the place of the ended one, and each case that cannot continue. One test sends the request to the real daemon. A test by hand ran the real Claude Code in a test Haven: the new session showed the conversation of the session that stopped.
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
| The plugin command of Claude Code installs a plugin from a folder of Haven, and the plugin still works after an update of Haven. | Step 4. It passed on 2026-12-12 with a folder in the support folder of Haven: Claude Code runs the hooks from that folder. | Haven installs the plugin again after each update. |
| A hook that does not wait adds no delay to Claude Code. | Step 4. It passed on 2026-12-12: Claude Code moves a hook to the background in 1 to 5 milliseconds. | The hooks send the reports through a small background process. |
| Claude Code reports a login that expired with `StopFailure`. | It passed on 2026-12-12 for a Claude Code with no login: the kind is `authentication_failed`. | The session shows "done". The signal of layer 1 still gives "input required". |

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
4. The settings of Haven with the tab Network.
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
- Portal for the Mac has no "Needs you" cards. The frames show them on the screen Overview of phase 4. The menu bar item of Portal has no item "Settings…" until phase 4.
- Without a connection Portal for the iPhone keeps the cards of that Haven. The cards then have less opacity. A tap on such a card does nothing.
- A question of Claude Code itself that is no permission question gives no event at once. The session shows "input required" about 6 seconds later, with the fixed text of the notification of Claude Code. A question of an MCP server is such a question. The notification does not tell which agent asked. So such a question of a subagent stays in the list of the plugin until the next step of Claude Code itself ends. The progress mark of the terminal still shows the answer at once.
- When two questions wait, the card shows the text of the oldest one. After the answer "yes" to a long action of Claude Code, a new question of a subagent shows with the text of the question before it.
- The adapter for Claude Code assumes that Claude Code shows the questions in the order in which they came. If a later version shows a newer question first, the answer to it also removes an older question that still waits. The notification of Claude Code after about 6 seconds does not come again for that question.
- An adapter needs a login shell that can run `/bin/sh -c` with the PATH of the user. A function or an alias of a shell with a different language than `sh` is not found.
- The answer to a question shows at once only with the progress mark of the terminal. A user who turned off the terminal progress bar of Claude Code sees "input required" until the action that the user allowed is done.
- A tool that keeps its progress mark on while it waits for the user gets no such answer from the terminal. For such a tool with a terminal notification, the first key of the user in the session counts as the answer.
- A session of an AI tool that the user ended has no "Continue session" in Portal yet, because it is not in the sidebar. Search shows it in phase 4. Until then the user opens the conversation with the tool itself, for example with `/resume` in Claude Code.
- "Continue session" starts the tool with its continue command only. An option that the user gave to the tool in the ended session, such as a model, is not there in the new session.
- A terminal in which the user started the tool continues as a session of the tool. When the user leaves the tool, the new session ends. It does not go back to a shell.
- Portal knows that a file of a conversation is gone only from its next connection. Until then the panel can still show "Continue session". Haven then starts nothing, and Portal shows the reason.
- A program that writes nothing to the screen gets no text of a template. The keeper waits for output first. After 60 seconds the text is gone.
- A command of the start files of the shell that asks a question can get the text of a template. In a session of an AI tool with no report of its start, this occurs after 2 seconds with no output. In a terminal session with zsh the text waits 10 seconds for such a command. bash does not show the keeper that a command of its start files has the keyboard.
- With `/bin/sh` as the login shell, macOS starts a different shell in its place. The keeper takes that change as the start of the tool. So the output of the start files counts as output of the tool.
- When one device saves a template at the moment at which a different device deletes it, Haven adds the template again. Portal sends no save for a template that it knows is gone.
- Each change of a template sends the complete list of the templates to each Portal. With 100 templates of 10,000 characters that is more than 1 MB for each change.
- A change in the window "Templates" of the Mac in the last 0.4 seconds before Portal quits can get lost.
- The keeper cannot see what a program asks. When Claude Code asks at its start if the user trusts the folder, the text of the template can go to that question.
- A template has no field "Group", on its own screen and in "New session", until the groups of phase 4. The frames show the field.
- The settings of Haven have four of the six tabs of the frames: General, AI tools, Devices and Network. The tabs Updates and Advanced have no code until phase 6. The tab General has no switch for the notifications until the notifications are built.
