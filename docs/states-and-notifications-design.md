# Design of the session states and the notifications for phase 3

Status: Tim approved this note on 12 December 2026. He made the decisions 4 to 10 of the plan of phase 3 on that day. The build changed these points after that: the version of the messages, the time of a report, the process of the tool, the rule for a tool that leaves at the end of a session, the place of the extension of an adapter, the events of the adapter for Claude Code, the one terminal signal that counts while a tool reports, the program that writes the notes to iCloud and the time limit of a note. Each point says so.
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

One signal still counts. (Added in the build.) A tool reports its question at once, but it can be late with the answer of the user. Claude Code reports again only when the action that the user allowed is done. A test with a command of 8 seconds showed "input required" for 8 seconds after the answer "yes". The progress mark of the terminal comes at the moment of the answer. So when the terminal starts to show progress while the tool waits for the user, the tool works again. A report of that same question that arrives after that moment changes nothing. This rule uses a fact about Claude Code from the test: it shows no progress while a question is on the screen. Since Claude Code 2.1.358, the program status of the terminal tells the same (see "The program status (OSC 7501)"), and the rule takes that one.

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

The keeper keeps the state that the signals give. It sends that state to the daemon over the watcher connection, as it does for the title. The keeper sends no text of the screen. Only the daemon gets the state. The table of `haven list` does not print the text of a notification. `haven status`, `haven list --json` and the MCP server give it as the question of the session.

A tool that sends a notification at the end of its work shows as "input required" and not as "done". That is correct enough for a tool without an adapter: the tool asked for the user. Tim approved this on 2026-12-12.

The build added these points:

- The terminal library gives the three signals. So the keeper does not look for them in the bytes of the program. The library gives no notification of the kitty protocol (`OSC 99`). It also gives no notification of more than about 2000 bytes. A tool that knows Ghostty uses `OSC 777` or `OSC 9`.
- A bell less than 1 second after a key of the user does not count. A shell rings the bell when the user types something that it does not accept.
- A notification counts also while the program works: the program asks for the user with it. A bell during work does not count, because a build can ring it. This changes the third rule above for a notification. It agrees with the decision of Tim about a notification at the end of the work.
- A key of the user takes "input required" back to the state before it. That is working or done for a tool that showed progress. A session that had no state has no state again. So a terminal in which only a bell rang shows as a terminal again. A paste and a click count as a key. A move of the mouse over a window does not.
- The end of the progress gives "done" only after "working". It does not answer a question: a session with "input required" keeps that state until an answer of the user or new progress. A shell that removes a progress mark at each prompt gives no state.
- In a session with the shell of the user, progress counts only from a program that the shell started. The prompt of a shell can send progress marks too. A program that ended directly after its mark could never end it. Such a mark would stay for the life of the session.
- A tool that leaves sends no signal for that. When the program that showed the progress is gone, the states working and done go away. The session then shows as a terminal again. The keeper looks each second while such a program exists. "Input required" stays until an answer of the user: a short command can ring the bell at the end of long work.
- In a session that Haven started with a command, such as Claude Code, the program is the tool. Each signal counts there. The session ends when the tool ends. The same applies when the user replaces the shell with a program (`exec`). Since 2026-12-20 a session of Claude Code keeps a terminal after a tool that ended with no error: the shell of the user takes the place of the tool, and from then the rules of a session with the shell of the user apply. See "The terminal after Claude Code" in `docs/haven-design.md`.
- The keeper knows the shell of the user by its program file, which it reads at the first output of the session. A different file later means that the user replaced the shell with a program. When a key came before that first output, the output can be the key that the terminal shows, and the shell can still be in its start: a new process is a copy of the keeper for a moment, and `/bin/sh` of macOS starts a different shell program. So after such a key the keeper follows the program file for the first 10 seconds. A user who types while the shell after Claude Code starts is such a case.
- While an AI tool reports for a session through layer 2, the signals of that session do not count. There is one exception: the start of work while the tool waits for the user.

### The program status (OSC 7501)

Added for version 0.9.0. A program can tell its terminal exactly what it does. It is a proposal of October 2026: https://www.superlogical.com/rex/docs/build/program-status. Codex, Antigravity CLI and Claude Code use it, so their sessions have their states with no setup. See `docs/codex-and-antigravity-design.md`.

A program has one main record, and it can have more records with an id of their own. The rules (`ProgramRecords` and `SignalActivity` in the keeper):

- The oldest record that is "blocked" counts first, then the main record. For a program with no main record, a part that works counts, then a part with an error, then a part that is done.
- "Blocked" and "error" give input required. The text is the message of the program. Without a message it is "Needs your permission.", "Asks a question.", "Asks you to log in." or "Stopped because of an error."
- "Idle" gives done after work. Before the first work it gives no state.
- A key of the user does not answer a question: the program tells itself when it has the answer. A file on a different computer can have a status in it that only looks like a question. So Escape or Ctrl+C, pressed two times with no new status between them, takes a question away. A real question ends at the first one, and the program tells that. The rule needs two, because Codex can show a next question after the first one, and it tells no status then.
- Each key takes an error away.
- While a program has records, its progress marks, bells and notifications do not count. They only repeat the status.
- When the program is gone, its records are gone. An error stays until a key of the user. An error also counts from a program that ended before the keeper read it.
- A shell on a different computer, inside `ssh`, marks its prompt (`OSC 133`). At such a prompt, the records "working" and "blocked" go away, because their program does not run anymore.
- A program can keep 256 records.
- The keeper answers a program that asks if the terminal knows the protocol, also while a window shows the session. The terminal in Portal does not answer this question. In 0.9.0 the keeper left the question to the window, so Claude Code (without its plugin) and Grok Build told no status when a window was open at their start. (Changed for 0.9.1) While 64 KB of input wait for a program that reads nothing, the keeper gives no more answers.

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
| The update command | For a tool that makes a copy of the extension of its own: how it takes a new version. (Added for 0.9.0) Claude Code reads the copy of Haven, but Grok Build reads the one of Claude Code. So Claude Code has this command too. (Added for 0.9.1) |
| The prompt command | How the tool starts with a prompt, with a place for the prompt. Haven offers only a tool with this command in "New session". (Added for 0.9.0) |
| The mark for slash commands | For a tool that runs a slash command in the prompt that it starts with. Haven then makes that command plain text. (Added for 0.9.0) Its value tells where such a command runs: nowhere, only at the start of the prompt, or at each place in it. An adapter without it gets the protection at each place. (Added for 0.9.1) |
| The place | The place of the tool in the lists of the apps. A tool without one comes last. (Added for 0.9.0) |

Haven shows each adapter whose program it finds on the Mac, in the step "AI tools" of the first run and on the tab "AI tools" of the settings. For a tool with its switch on, Haven runs the install command of the definition. For a switch that goes off, it runs the remove command. Haven runs these commands in the login shell of the user, as it starts a session.

The build added these points:

- The adapters are in the folder `Adapters` of the repository. Each adapter has the file `adapter.json` with the definition and the folder `extension`. A build copies the folder into the resources of the Haven app.
- The definition has three commands: check, install and remove. The check command ends with 0 when the tool has the extension and uses it, and with 1 when it does not. Each other status is no answer, for example when the tool cannot list its extensions. (Changed for 0.9.0: before, an error of the tool counted as "off".) Without a copy of the extension in the support folder, Haven runs no check: the tool is off, and an extension with the same name is one of the user. Haven shows a tool when its login shell knows the program of the definition.
- After the install command and after the remove command, Haven runs the check command. The result of the check tells if the change worked. The status of an install command of a tool is not the same for each case.
- The commands are in the language of `sh`. A login shell with a different language starts `/bin/sh` for them and still gives its PATH. fish is such a shell. A command has a time limit: 20 seconds for a check and 120 seconds for a change. After that time Haven stops the shell and each program that the command started.
- The changes of one tool run one after the other. So an update of the extension at the start of the app cannot add the extension again after the user turned the tool off. (Added for 0.9.0)
- A check with no answer is no "tool not found". Haven then keeps what it showed before. When Haven showed nothing before and no tool gave an answer, the step and the tab say "Couldn't check this Mac for AI tools." with the button "Try again". The frames of this state have the name "No answer".
- When only some tools gave no answer, the step names them in a notice above the list. On the tab, such a tool keeps its place in the list. Its switch is off and cannot change, and its row says "Couldn't check this tool." with the button "Try again". A tool that did not take the plugin shows "The plugin couldn't be added." in the same way. A message about one tool stands in the row of that tool. (Changed for 0.9.0; the frames are "One tool without an answer" and "Plugin not added")
- Haven gives the tool a copy of the extension, in its own support folder (`~/Library/Application Support/Haven/Adapters/<id>`). (Changed in the build: the note said "from the folder in the Haven app".) There are two reasons. The first is the path: Claude Code loads a plugin from the folder that it got at the install. A move or an update of the app changes the path of a folder in the app. The second is the name: Haven and Haven Dev can be on one Mac. A tool keeps one extension for each name. So Haven writes its name into the copy: `haven` or `haven-dev`.
- At each start, the Haven app compares a copy that exists with the extension in the app. It writes the copy again when the two are different. So a new version of Haven brings a new version of the extension, with no command of the tool.
- The definition has the continue command in the part `continue`, with the mark `{conversation}` for the id. For Claude Code it is `claude --resume {conversation}`. An adapter without this part gives no "Continue session".
- The background program of Haven reads the definitions at its start, from the folder of the adapters in the Haven app. It needs the continue command and the prompt command.

### The adapters for Codex and Antigravity CLI

Added for version 0.9.0. See `docs/codex-and-antigravity-design.md`.

### The adapters for OpenCode and Grok Build

Added for version 0.9.1. See `docs/opencode-and-grok-build-design.md`.

### The adapter for Claude Code

- The extension is a plugin of Claude Code with a hooks file. Haven installs it with the plugin command of Claude Code (`claude plugin install <name> --marketplace <folder>`). Claude Code writes its own settings.
- Each hook runs one script of the plugin with the name of its event. The script calls `"$HAVEN_TOOL" report ... --tool claude-code --process $PPID --haven <name>`. Claude Code does not wait for a hook: it starts the script in the background in 1 to 5 milliseconds. In a hook, `$PPID` is the process of Claude Code.
- The script uses only programs of macOS: `/bin/sh` and `plutil`, which reads one value of the event.
- Grok Build and the Cursor CLI also run the plugins of Claude Code. The script does nothing then, because the session is not one of Claude Code. (Added for 0.9.1)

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
| A tool of an MCP server | "Asks to use create_issue from github". For the server of a plugin, only the name of the server and not the name of the plugin |
| A tool of the MCP server of Haven | "Asks to use Haven: start session" |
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
- The tool is the program of the session, for example after `haven start -- <tool>`. The session then ends because the tool left. A session that Haven started as Claude Code ends this way only when Claude Code ends with an error. After an end with no error it keeps a terminal.

In the two cases the tool counts as the tool of the session at the end. The rule: the tool left less than 3 seconds before the end started, or after that. An end on request starts with the request. The keeper tells the daemon how long before the end of the program the request came. Each other end starts when the program stops. A tool that left earlier does not count.

The conversation of a session stays when its tool reports `ended`. A session that Haven started as Claude Code can end directly after Claude Code left it: Claude Code ended with an error, or the user ended the session. "Continue session" needs the conversation then.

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
| The note | An id of its own |
| The Haven | Its id and its name |
| The session | Its id and its name |
| The project | Its name |
| The kind | "Needs input" or "done" |
| The time | When Haven made the note |

The note never has the text of a question or a text of the screen (security rule 10, and decision 6).

The name of the session in a note (changed on 2026-12-13 after the code review, with the yes of Tim):

- A session of an AI tool has the name that a list shows. This is the name that the user typed or the title that the tool set.
- A plain terminal has only the name that the user typed. The program of a terminal can put a command of the user in its title, and such a command can hold a password. A notification shows on a locked screen and goes through iCloud. So that title is in no note.
- A plain terminal with no name from the user gets the notification of a session with no name: "Terminal needs you".
- A session in the messages has the field `nameOfTheUser` for this rule. Portal for the Mac uses the same rule for its own notification. For a Haven of before this field, a plain terminal has no name there.

- The record type is `SessionNote`. The name of a record is `note-` and the id of the note. So a delete finds a record by its name, and no search in iCloud is necessary.
- The fields of the record are `kind`, `haven`, `havenName`, `session`, `sessionName`, `program`, `shownName`, `project`, `time` and `payload`. The field `payload` is the complete note as one text. Apple sends it with the notification, so Portal gets the complete note with no second request.
- A session with no name has no `sessionName`. The note then has the name of the program in `program`, such as "Claude Code". A notification shows that name, as a list does. The field `shownName` is the name of the session or else the name of the program. iCloud uses it for the simple text of a notification (see "What Portal does").
- iCloud takes a subscription only when the record type has each field that the subscription names. In the Development environment the first note of a Haven with these fields adds them. A released build needs them in the production schema before the first user: `kind` with an index for queries, `shownName`, `project` and `payload`.

### Which program writes the note

Changed in the build. The note said that Haven writes the note, and it named a check: can the background program of Haven write to iCloud? The test of step 1 gave the answer on 2026-12-13: it cannot.

- macOS gives iCloud only to a program that holds a provisioning profile. A command-line program such as `havend` cannot hold one. macOS stops such a program at its start when it has the iCloud entitlements.
- So the Haven app writes the notes, as this note said for that result. The background program decides when a note is necessary. It asks the Haven app to write or to delete the note.
- The Haven app tells in its `hello` that it writes notes (`writesNotes`). The background program sends the message `note request` only to such an app on the Mac with Haven. The app gives the message `note answer`. The version of the messages stays 4.
- A request is one of three kinds: `write` (a note), `delete` (the id of a note) and `keep_only` (the ids that Haven knows). Haven sends `keep_only` at each new connection of the app. The app then deletes each other note that it wrote. This cleans iCloud after a stop of the background program, which keeps the notes only in memory.
- The app keeps a list of the notes that it wrote and did not delete yet, in its settings file. It uses that list for `keep_only`. A search in iCloud needs an index that a new record type does not have.
- An answer is one of four kinds: `written`, `deleted`, `failed` and `no_account`. Haven asks again after 30 seconds for `failed`, after 5 minutes for `no_account`, and after 60 seconds with no answer.
- Haven sends one request at a time and waits for its answer before the next request. The app does its requests one after the other. iCloud can use 40 seconds for one of them. After 60 seconds with no answer, Haven goes on with the next request. An answer that comes after that time still counts, until Haven asks the same thing again.
- The welcome of the background program tells that it makes notes (`makesNotes`). A Haven app with iCloud that gets no such welcome starts the background program of its own bundle again, one time. Each session continues. This is the case after an update, while the old background program still runs.
- A build with no signature has no iCloud entitlement. The app then does not say `writesNotes`, and Haven sends no notifications to the devices.

### When Haven writes a note

1. A session goes to "input required" or to "done".
2. No window shows that session at that moment. A window is a window of Portal on a device or on the Mac, or a terminal with `haven attach`.
3. Haven waits 5 seconds. The first two points are still true.
4. The switch "Send notifications to your devices" is on.

Haven deletes the note when the session leaves that state, and each note after 24 hours.

- A session that already waits at the start of Haven gets no note. Only a change to that state gives one.
- A window that opens during the 5 seconds stops the note. A window that opens after the note does not delete the note.
- A session that stays in its state for more than a day gets no second note for that state.
- The switch off deletes each note that exists. A device cannot change the switch, as it cannot change the networks.
- Added in the build: a note that iCloud did not get in 15 minutes is dropped. The Haven app can be closed, the Mac can be without a network, or the Mac can be without an iCloud account. A notification is no news after that time. So a start of the Haven app in the morning sends no notifications of the evening before. A request to write that is open at that moment gets its answer first.
- On a Mac without an iCloud account the note waits and Haven asks again each 5 minutes, for a maximum of 15 minutes.

### What Portal does

Built for the iPhone and for the Mac on 2026-12-13, and for the iPad on 2026-12-26. The iPad has the app of the iPhone, so each rule for the iPhone below also applies to the iPad. Portal for the Mac has a section of its own below.

- Portal for the iPhone asks iOS for notifications one time: directly after the first Haven is paired, so the user knows what they are for. An install that has a Haven already gets the question at its next start.
- Portal makes a subscription in iCloud for each kind of note that the user wants: one for "needs input" and one for "done". Apple then sends a notification for each new note of that kind, also when Portal is closed. The names of the two subscriptions are fixed (`session-notes-needs_input` and `session-notes-done`).
- A small part of Portal, a notification extension, makes the text on the iPhone before iOS shows it. The title is "TT-412 payment retry needs you" or "TT-412 payment retry is done". The second line is the project and the state: "Acme Booking API · Input required" or "Acme Booking API · Done". A session with no name shows the name of its program: "Claude Code needs you".
- Changed on 2026-12-13 (decision 6): the user chooses if a notification shows the name of the Haven. The settings of Portal have the switch "Show the Haven's name" with the two other notification switches. With the switch on, the second line starts with the name of the Haven: "Mac mini · Acme Booking API · Input required". A new user has the switch off. The number of Havens has no effect. This note had the name in the title for a Portal with two or more Havens: "TT-412 payment retry (Mac Mini) needs you". iOS shows a title on one line and cuts a long one. So the words "needs you" were lost on an iPhone. The second line can use more lines.
- The switch "Show the Haven's name" counts for one device. It needs no iCloud. The extension reads it from a small setting that Portal and the extension share (an app group). The extension has no key of a Haven and it opens no connection. It reads only that setting and the note in the notification.
- The subscription also tells iCloud to make a simple text from the fields `shownName` and `project`. The user sees that text only when the extension did not run. It never names the Haven.
- A tap on a notification opens Portal at that session, after the lock. A note of a Haven that this iPhone is not paired with opens only Portal. A note of a session that Haven does not have anymore also opens only Portal. While Portal still connects, the screen of the session opens first. It closes when the sessions of Haven arrive without that session.
- Portal removes the notifications of a session from the list of iOS when the user opens that session. It does the same when Portal comes back to the front with that session on the screen. A note for the session that is on the screen shows no banner.
- The two switches "A session needs input" and "A session is done" are in the settings of Portal. A new user has the first one on and the second one off, as the frame shows.

Changed in the build: these two switches count for the iCloud account, and not for one device. This note said that a subscription counts for one device. That was wrong. iCloud keeps a subscription for the account of the user. Apple sends its notifications to each device of that account that has Portal. No rule of a subscription can name one device. So:

- A switch that goes off removes the subscription of its kind for the account. A switch that goes on makes it. With one iPhone this is the same as a switch for the device.
- Each device shows what the account has. Portal reads the subscriptions when it comes to the front, with 30 seconds or more after a look that worked. A look that failed does not count. So Portal looks again at its next move to the front. A look changes nothing, with one exception: the first look of a device at an account with no subscription makes the standard one.
- A look and a change of a switch run one after the other. A change of a switch before the first look that worked looks first. So the change of one switch does not decide the other one.
- The decision of 2026-12-05 said that the two switches stay on the device. A switch for one device needs a notification extension that can hide a notification. Apple gives that right only on request. This is a question for Tim before Portal for iPad.
- Without the permission of iOS no notification shows. The switches then do nothing, and the settings show the way to the settings of iOS. An iPhone with no iCloud account gets no notifications, and the settings say so.

Each note of the iCloud account reaches each device with Portal. So an iPhone also gets the notifications of a Haven that it is not paired with, when that Haven uses the same iCloud account.

The frames of the page Portal, as of 2026-12-13 at 22:45: "Notification · iPhone" (slide 5), "Notification · iPhone · Done" (8), "Notification · iPhone · With the Haven's name" (10) and "Notification · iPhone · Session with no name" (11). The settings are "Settings · iPhone" (444) and "Settings · iPhone · Scrolled" (456), with the states "Settings · iPhone · Notifications off" (457), "Settings · iPhone · No iCloud account" (458) and "Settings · iPhone · iCloud not reached" (459). Tim approved the three notification frames and the three state frames on 2026-12-13. After that, each settings frame of the iPhone got the row "Show the Haven's name", and the frame "Notification · iPhone · Two Havens" got its new name. Tim did not approve these two changes yet.

### Portal for the Mac

Built on 2026-12-13. Portal for the Mac shows a notification of macOS for a session of the Haven on the same Mac. This notification does not go through iCloud: Portal has a connection to that Haven while it runs, so it sees each change of a session itself.

The rule is the rule of Haven for a note, with one difference. Haven asks if a window shows the session. Portal asks if the user looks at the session now. A window of Portal can be behind a different app, and the user is then at work in that app.

1. A session goes to "input required" or to "done", and the user wants a notification for that state.
2. The user does not look at that session at that moment. The user looks at a session when Portal is the app in front, its window is on the screen and not in the Dock, and the session is the chosen one.
3. Portal waits 5 seconds. The first two points are still true.

- The notification goes away when its session leaves that state, and when the user looks at the session.
- A state that a session already has at the start of Portal gives no notification. The same applies to the sessions of a new connection to Haven. Only a change that Portal sees gives one.
- The text is the text of a notification on the iPhone, from the same code: "TT-412 payment retry needs you" and "Acme Booking API · Input required". A session with no name shows the name of its program.
- A click on the notification brings Portal to the front at that session. It opens the window when Portal runs without it.
- macOS shows the question for notifications one time, when Portal knows the sessions of a Haven for the first time. Without the permission no notification shows.
- Portal for the Mac has no settings window until phase 4. Until then it uses the standard values of the frame "Settings · Mac": a notification for "needs input", none for "done", and no name of the Haven. The three values are in the settings file of Portal already (`notifiesWhenASessionNeedsInput`, `notifiesWhenASessionIsDone` and `notificationsNameTheHaven`), so phase 4 only adds the switches. Until then the user turns all the notifications of Portal on or off in the settings of macOS.
- One event gives one notification on a Mac. Portal for the Mac makes no subscription in iCloud and does not ask for the notifications of Apple. So the note of Haven in iCloud reaches the iPhone, and only the notification of Portal itself shows on the Mac. The iPhone can get a notification for the same event, when no window shows the session.
- For phase 5: Portal on a different Mac gets its notifications through iCloud. A subscription counts for the iCloud account, so Portal on the Mac with Haven then gets that notification too, next to its own. Phase 5 must choose one of the two for that Mac.

The frames of the page Portal: "Notification · Mac" (slide 7), "Notification · Mac · Done" (9) and "Notification · Mac · Session with no name" (12). The last two are new, and Tim did not approve them yet.

### The warning before the Mac sleeps

Added in version 0.4.0. A MacBook that stays awake with its lid closed goes to sleep when it gets too hot or when its battery is low (see "Also when the lid is closed" in `docs/haven-design.md`). It stays asleep until the user opens the lid, so the user must know why Portal can't reach it.

- The title is "⚠️ Your Mac is going to sleep". The text names the Mac and the reason: "MacBook Pro got too hot with its lid closed. Your sessions continue once you open the lid." or "The battery of MacBook Pro dropped below 20%. Your sessions continue once you open the lid."
- The warning goes through iCloud as a note does: `SleepWarning` in the record type `SessionNote`, with the kind `mac_sleeps`. It uses only fields that the record type has already, so the Production schema of iCloud needs no change. It goes before each other note, because the Mac waits for it.
- Portal for the iPhone makes the subscription `session-notes-mac_sleeps` at its next look at iCloud. The warning has no switch in the settings of Portal. The switch "Send notifications to your devices" of Haven also counts for the warning.
- The notification extension gives the warning the level "Time Sensitive". So iOS also shows it in a Focus that allows such notifications. Portal for the iPhone has the entitlement `com.apple.developer.usernotifications.time-sensitive` for that.
- Portal on a different Mac shows the warning through its own connection, from the message `awake changed`. Portal on the Mac that goes to sleep shows nothing, because nobody looks at that screen.
- Haven deletes the note when the lid opens or when the reason is gone.

### The servers of Apple

A dev build uses the test servers of Apple for iCloud and for push. A released build uses the production servers. The source has no setting for this: Xcode writes the Production environment into the app when it exports an archive for distribution (`Config/release-builds.sh`). The two environments share no record and no subscription. The test of step 1 ran on the test servers.

The result of step 1: the Mac wrote 51 notes from 2026-12-12 to 2026-12-13. The iPhone of Tim got 51 notifications, each in 15 seconds or less. The slowest one took 4.3 seconds. The pass rule asked for 100 notes. Tim stopped the test after 51 notes on 2026-12-13 and decided that the notifications through iCloud count as a part that works. Not tested: an iPhone in a Focus, an app that the user closed with a swipe, mobile data and a VPN.

### The notifications of Haven itself

Haven shows two notifications on the Mac (decision 9). They do not go through iCloud.

- "iPhone wants to pair with this Mac", with the name of the device. The text is "If this iPhone is yours, you can confirm it in Haven." A click brings Haven to the front, where the window "Add a device" is open. The notification goes away when the device waits no more.
- "The VPN on this Mac is off", with the first sentence of the box in the menu bar panel. Haven waits 60 seconds first, because a VPN can drop for a moment when the network changes. The time that the Mac sleeps does not count for this wait. A click opens the VPN page of System Settings. The notification goes away when the VPN is back. The user gets it one time for each time that the VPN goes off.
- macOS shows no notification of the app that is in front. So the user gets these only while Haven is not in front.
- The row "Show notifications" of the first run asks macOS for the permission. Haven works without it. After a "no" the row has the button "Open Notification Settings", because macOS asks only one time.
- The frames are "Notification · Device wants to pair" and "Notification · VPN off" (page Haven, slides 66 and 67), and "First run 1 · Permissions · Notifications off" (slide 4).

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
- Claude Code starts with the text as its prompt, as an argument of `claude`. Haven types nothing and presses no key there. Tim decided this on 2026-12-27, see "The prompt of Claude Code" below.
- In a terminal, Haven types the text when the shell is idle. Without that sign, Haven waits until the session gave no output for 2 seconds.
- Haven types the text and the Enter key as two parts with a short wait between them. The test of 2026-12-12 showed that Claude Code takes a fast text with its Enter as a paste.
- The field "Group" of a template waits for the groups of phase 4.

The build added these points:

- A template has an icon. The user chooses one of 12 icons. Tim decided this on 2026-12-13.
- The keeper of a session types the text. The background program does not. The keeper sees the output of the session and it has the clock.
- The background program gives the text to the keeper directly after the start of the session, with the keeper message `start text`. It tells the keeper about the report `started` with the keeper message `program is ready`. The keeper takes the two messages only from the background program, and not from a window of the session.
- The prompt of Claude Code. The login shell of the user starts `claude -- "$HAVEN_PROMPT"` and removes the value of that variable for `claude`. So the prompt needs no quotes for the shell. `LoginShellCommand` has the command line for each shell. The prompt is no argument of the shell itself: zsh shows such an argument to the start files of the user, and a start file can remove it. When Claude Code asks a question first, for example if the user trusts the folder, the question stays until the user answers it. Claude Code then works on the prompt. A prompt of one word gets a space at its end, because `claude update` is a command and no prompt.
- The daemon gives the prompt to the keeper in the variable `HAVEN_PROMPT`, and the keeper gives it only to the command of the session. The shell after Claude Code does not get it. The command itself does not have the prompt. So the prompt is not in the state file of Haven, and no client gets it. As each argument of a program, it is visible in the list of processes of the Mac.
- For a login shell other than zsh, bash, sh, ksh, dash and fish, Haven does not know how the shell reads a variable. The keeper then types the text, and only after the report `started`. Claude Code reports it after its first questions. Without the plugin of Haven, Claude Code gets no text there.
- `haven start --detached` and the MCP tool `start_session` return when Claude Code works on its prompt. When it reports nothing, they return after 15 seconds.
- The keeper types a text in one of three cases. In the first case, the tool reported `started` and the session gave no output for 0.5 seconds. In the second case, the shell of a terminal session has the keyboard and the session gave no output for 0.5 seconds. In the third case, the program of a terminal session wrote to the screen and the session gave no output for 2 seconds.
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
- A template must have a name. This changed on 2026-12-14 with the yes of Tim. Before that a new template had the name "New template". A new template starts with an empty field for the name. A name of only spaces counts as empty. Portal saves a new template only when it has a name. A template that exists keeps the name of before when the user empties the field, and its other changes still go to Haven.
- On the iPhone the screen of a template has no cancel. "Done" and the back button save. A close of "New session" saves too, also from the screen of a variable, the icon or the project. The empty field of the name shows "Required". "Done" is off while the name is empty. The back button then adds no new template.
- The screen of a template follows a change from a different device while the user has no change of their own. When a different device deletes the template, the screen closes and saves nothing. The window of the Mac does the same.
- On the Mac the templates have a window of their own. The window saves 0.4 seconds after a change. A save that fails shows its reason one time until a save works again, and the next save sends the change again. The user cannot choose the fixed templates in its list.
- A text that the user types in the window "Templates" never changes by itself. Three rules keep this since 2026-12-20, after a report of Tim. Before that, the field for the text could show an older text again after a save. It could then change between two texts for as long as the window was open.
  - Haven tells the new templates before it answers a save. The connection gives its owner that change before the answer (`HavenConnection.handle`). A request about a template returns only after the model has each report that the connection gave before the answer (`ReportQueue`). So the window never reads the templates of before its own save. Before, the answer could be first. The window then took the old template of the list for a change from a different device and showed it.
  - The field for the text takes a text of the user only from a write of the editor of the system that changes its characters (`TemplateText.typed`). A text that the window got from Haven never goes back to Haven as typed text. Before, the field compared its characters with the text of the template after each change of its styled text. So it took an older text that the window showed as typed, and the window saved that older text.
  - The field gives each key to the template at once. Before, a key that came while the screen still worked on the key before could stay out of the template until the next key.
  - A check in Portal Dev typed `/jira-auto {}` and eight more keys near the moments of the saves. With the code of before, the field changed 14 times with no key and lost the first text. With the three rules, the field had exactly the typed text after each key and at the end.
  - The screen of a template on the iPhone uses the same field, so it has the second and the third rule. It saves only when the user leaves the screen. So it did not have the change between two texts.
- On the Mac the button "+" adds a row for the new template, and the field of the name has the keyboard. The row is of that window only until the template has a name. It shows "New template" in the color of a placeholder. The hint "A template needs a name." is below the field while the name is empty. A new template with no name goes away when the user chooses a different template or closes the window. "Delete template" removes such a row with no question. A new template whose first save failed keeps its row with what the user typed.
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
- The tool starts through the login shell of the user, as a new session of Claude Code does. The tool is the program of the new session, also when the ended session was a terminal. The new session keeps a terminal after its tool, as a new session of Claude Code does.
- The new session takes the place of the ended one. It has the same project, the same folder, the same names and the same conversation. Haven removes the ended session from its history. So a search finds one session for one conversation.
- The message of the new session names the ended session that it continues. Haven sends the new session first and removes the ended one after that. So each Portal that shows the ended session shows the new session in its place, also a Portal that did not ask.
- The program of the new session has no terminal title at its start. The new session keeps the title of the ended one until its program sets a title. The state file keeps this, so a new start of the background program does not remove the title.
- The new session is a session of its tool from its start, also before the first report of the tool. At its end it counts as a session of that tool, also when the tool reported nothing. So a new session whose tool stops at once with an error keeps the conversation and shows "Continue session" again.
- Haven starts no tool for a folder that is gone. Portal then shows the reason.
- The state file gets the new session and the history loses the ended one, or neither. When a file does not take its change, Haven stops the new program and the ended session stays. A new session from Portal follows the same rule since this unit: Haven stops its program when the state file does not take it.
- Until search exists, Portal shows an ended session only when it crashed or when Haven lost it. So "Continue session" is in the panel of those two states. The frames are "Session · iPhone · Ended", "Session · Mac · Ended" and the two frames "Lost". A session that cannot continue shows only "Close": the frames "Ended · Cannot continue" and "Lost · Cannot continue".
- On the Mac the panel is at the top of the session, below the toolbar. Before, it was below the terminal. Tim asked for this on 2026-12-13. On the iPhone the panel stays at the bottom, where the thumb reaches its buttons.
- After the 30 days, an ended session stays while the file of its conversation exists. An ended session with no file of a conversation goes after the 30 days.

## The Haven app

- The first run has five steps: Permissions, AI tools, Connection, Devices and Ready. The frames of the step "AI tools" are approved (page Haven, slides 5 to 10).
- The step Permissions has three rows: "Run in the background", "Open all files on this Mac" and "Show notifications". Haven needs the first two to work. The frames are slides 2 to 4.
- The settings have six tabs: General, AI tools, Devices, Network, Updates and Advanced. The frames are slides 72 to 93. Tim approved them, except slide 74 of 2026-12-13. Six of them came later, on 2026-12-12. Three are the states "No network", "VPN off" and "Address in use" of the tab Network (slides 88 to 90). Three are the state "Haven does not run" of the tabs General, Devices and Network (slides 75, 86 and 91). The window has a minimum height of 370 points.
- While Haven does not run, the tabs General, Devices and Network show a notice at the top of the tab. The app then names no network and shows no empty list of devices, because it does not know them.
- Haven sends its state at the start of each connection. Until that state arrives, the menu bar panel shows only "Starting Haven…", with no list of sessions and no list of devices. The frame is "Menu bar panel · Starting" (slide 41).
- In the first run of a new user, the switch of each tool that Haven finds starts on. Haven adds and removes the plugins when the user clicks "Continue". When a tool did not take its plugin, the step stays and shows the frame "Plugin not added". The next "Continue" goes on without the plugin. A later first run shows what each tool has now.
- On the tab "AI tools", a change of a switch adds or removes the plugin at once.
- The look for the tools and a change of a plugin take one or two seconds. In that time the footer of the step shows "Looking for AI tools…", "Adding the plugin…" or "Removing the plugin…". The tab shows a wait sign next to the switch. The frames of these states have the names "Looking" and "Adding the plugin". Tim approved them on 2026-12-12, with the frames "No answer".
- The tab General has the switch "Send notifications to your devices". Below the switch is its hint, or a warning while the switch is on and iCloud has a problem. The Mac without an iCloud account is the frame "No iCloud account" (slide 73). An account that exists and a last request that iCloud did not do is the frame "iCloud not reached" (slide 74). That warning stays until iCloud does a request again. The app asks macOS for the account when the tab opens and when the account changes.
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
- **The notifications.** The test of step 1. Unit tests with a clock of the test for the rule of a note: the wait, each reason for no note, the delete, the day limit, the limit of 15 minutes and each answer of the app. Tests with the real daemon for the requests to an app that writes notes. Unit tests with a list in place of iCloud for the part of the Haven app that does a request. No test writes to iCloud. Tap tests in the simulator for the screens of Portal.

## Points to verify

Each point gets a test before other work depends on it.

| Point | When | If it fails |
| --- | --- | --- |
| The notifications of iCloud arrive each time and fast. | Step 1. Tim stopped the test on 2026-12-13 after 51 of 100 notes: 51 arrived, and the slowest took 4.3 seconds. He decided that this part works. | Tim chooses between iCloud with its faults and a service such as ntfy. |
| The keeper gets the three signals from the terminal library. | Step 4. It passed on 2026-12-12. | The keeper looks for the signals in the bytes of the program itself. |
| The background program of Haven can write to iCloud. | Step 1. It failed on 2026-12-13: macOS stops a command-line program that has the iCloud entitlements. The same program inside a small app bundle can write. | The Haven app writes the notes. The daemon asks the app. The build does this. |
| A subscription in iCloud counts for one device, so the two switches of Portal work for each device. | Step 6. It failed on 2026-12-13: a subscription counts for the iCloud account. Apple says so in its note QA1917 ("per-user"), and the Mac test program lists the subscription that the test iPhone made. | The notification extension hides a notification that the device does not want. That needs a permission of Apple. Until Tim decides, the two switches count for the account (see "What Portal does"). |
| The notification extension can read a setting of Portal. | Step 6. Built with an app group. The signed build has the group for the app and for the extension. Not checked on an iPhone yet. The setting was the number of Havens. Since 2026-12-13 it is the switch "Show the Haven's name". | The second line never has the name of the Haven. |
| iCloud takes a subscription with a rule on the field `kind`. | Step 6. It passed on 2026-12-13 from the Mac test program, for the two kinds, after the first note with the field `shownName`. | One subscription for each note, and the extension reads the kind. |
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
- A released build with iCloud on the production servers: `Config/release-builds.sh` makes it since 2026-12-14. The release for other users stays in phase 6.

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
- Decision 6: the names in a notification, with the name of the Haven when Portal has two or more Havens. Changed by Tim on 2026-12-13: the user chooses with the switch "Show the Haven's name", and the number of Havens has no effect. A new user has the switch off.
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
- A command of the start files of the shell that asks a question can get the text of a template. In a terminal session with zsh the text waits 10 seconds for such a command. bash does not show the keeper that a command of its start files has the keyboard.
- With `/bin/sh` as the login shell, macOS starts a different shell in its place. The keeper takes that change as the start of the tool. So the output of the start files counts as output of the tool.
- When one device saves a template at the moment at which a different device deletes it, Haven adds the template again. Portal sends no save for a template that it knows is gone.
- Each change of a template sends the complete list of the templates to each Portal. With 100 templates of 10,000 characters that is more than 1 MB for each change.
- A change in the window "Templates" of the Mac in the last 0.4 seconds before Portal quits can get lost.
- Haven cannot see that Claude Code asks at its start if the user trusts the folder. The session then shows no state until the user answers.
- A template has no field "Group", on its own screen and in "New session", until the groups of phase 4. The frames show the field.
- The settings of Haven have four of the six tabs of the frames: General, AI tools, Devices and Network. The tabs Updates and Advanced have no code until phase 6.
- No device gets a notification while the Haven app does not run, for example after "Quit Haven". The sessions continue. The app starts at login when "Start Haven at login" is on. A note that waited more than 15 minutes for the app is dropped.
- A device that goes away with no close counts as a window for about 60 seconds. Portal for the iPhone closes its connections when it goes to the background, so this applies to a connection that drops. A session that starts to wait in that time gets no note.
- The Haven app keeps the list of its notes in its settings file. When that file is gone, a note that Haven forgot stays in iCloud. It gives no new notification.
- A write to iCloud that fails is tried again after 30 seconds. The tab General shows the warning "iCloud not reached" until a later request passes. Haven asks again for a note that iCloud can have, so the warning goes away when iCloud answers again.
- The two switches of Portal for the iPhone count for the iCloud account of the user. A second device with Portal on the same account shows and changes the same two switches.
- An iPhone gets the notifications of each Haven that uses its iCloud account, also of a Haven that it is not paired with. A tap on such a notification opens only Portal.
- iOS shows the title of a notification on one line. A long session name is cut there.
- The notification extension makes the text of a notification. When iOS does not start it, the user sees the simple text of iCloud: the same title, and the second line with no name of a Haven. A note of a Haven of before the field `shownName` has an empty name in that simple text.
- Portal for the iPhone cannot make its subscription before the first note of a Haven with the field `shownName` is in the Development environment of iCloud. It tries again each time it comes to the front. A released build needs that field in the production schema.
- A change of a switch needs iCloud at that moment. Without a network the switch goes back, and Portal says so.
- Portal for the iPad is the same app as Portal for the iPhone, with the same notifications. A tap on a notification opens the session in the first window that the user can see.
- Portal for the Mac shows a notification only while it runs, with or without its window. A session that starts to wait while Portal has no connection to Haven gets no notification on the Mac.
- Portal for the Mac has no switches for its notifications until phase 4. A notification for "done" and the name of the Haven are off until then.
- Portal for the Mac counts only itself as a look at a session. A session that the user watches in a terminal with `haven attach` still gives a notification on the Mac. A window of Portal that the user can see behind a different app does too.
- macOS can hide the text of a notification on the screen, as it does on the Mac of Tim. The banner then shows only the name of Portal and the word "Notification". This is a setting of macOS for all apps.
- Portal for the iPhone needs the capabilities iCloud, Push Notifications and App Groups. A free developer team does not have the first two. Such a team sets `PORTAL_ICLOUD = NO` (`Config/Signing.xcconfig`), and that Portal gets no notifications.
- The Haven app needs the iCloud capability. A free developer team does not have it. Such a team builds Haven without the entitlements file (`HAVEN_ENTITLEMENTS` in `Config/Signing.xcconfig`), and that Haven sends no notifications to the devices.
- A release build of Haven with Developer ID needs a provisioning profile for `nl.roodfruit.haven` with iCloud and the production environment of iCloud. The record type `SessionNote` must be in the production schema of the container. This is work for the first release build with the notifications.
