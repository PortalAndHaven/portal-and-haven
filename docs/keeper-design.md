# Design of the session keeper

Status: approved on 3 December 2026.
Scope: phase 0 only. No app, no network and no pairing.

## The job

The keeper does three things for one session:

1. It keeps the program alive when no window shows it.
2. It lets more than one client look and type at the same time.
3. It draws the current screen again when a client connects.

The keeper does not draw the session while a client is connected. The bytes of the program go to
the terminal of the client without a change. This is the difference from tmux.

## The parts

| Part | What it is |
| --- | --- |
| `haven-keeper` | One background process for each session. It holds the terminal and the program. |
| `haven` | The command-line tool: `haven start`, `haven attach`, `haven list`, `haven detach` and `haven end`. |
| `HavenKit` | The shared Swift package. Phase 0 adds the messages, the copy of the screen and the keeper logic. |

These names are a proposal. The layout follows Nexus: small programs on top of one Swift package.
Phase 0 builds with `swift build` and tests with `swift test`. The Xcode project comes in phase 1,
together with the apps.

## How the keeper holds the terminal

Start of a session:

1. `haven start` starts `haven-keeper` as a separate process in a new session (`setsid`).
2. The keeper opens a pseudo-terminal and sets its size.
3. The keeper starts the program (`claude` or a shell) with the pseudo-terminal as its controlling terminal.
4. The keeper offers its session to `havend`. A keeper without a developer team opens a local socket.
5. `haven start` connects as the first client.

The keeper has no controlling terminal of its own. So macOS does not stop it when the window closes
or when the terminal app quits.

Swift code must not run between `fork` and `exec`. So one small C file in the package does that step
for the program.

The keeper runs one event loop on one thread. The loop watches the pseudo-terminal, the new connections
and the clients. Only the list of new connections is shared with the thread of XPC (`Inbox`).

```
program <-> pseudo-terminal <-> haven-keeper <-> connection <-> haven attach <-> your terminal
                                     |
                                     +--> libghostty-vt: a copy of the screen, only for the redraw
```

The copy of the screen gets the same bytes as the clients. It is not between the program and the
client. So it cannot slow down or change the live session.

End of a session:

- When the program exits, the keeper sends the exit code to each client. Then it removes its file and exits.
- `haven end` asks the keeper to stop the program. The keeper sends SIGHUP first. After a wait it sends SIGKILL.

## The library that tracks the screen

The choice is **libghostty-vt 1.0.2**, the terminal engine of Ghostty as a library.

Why this library:

- It is the same engine as the Ghostty terminal and as the planned engine of Portal. So the copy of
  the screen behaves as the real terminal does. This includes how lines wrap again after a resize.
- Its C interface is stable from version 1.0. The Ghostty repository has an official Swift example
  that uses it as an XCFramework.
- zmx uses it for the same job. zmx is our main reference.
- The license is MIT.

What the keeper uses from it:

| Need | Part of the library |
| --- | --- |
| Keep the screen and the scrollback | `ghostty_terminal_new`, `ghostty_terminal_vt_write` |
| Write the screen as terminal sequences for a redraw | `ghostty_formatter_*` with the "extras" for modes, keyboard and cursor |
| Follow a resize with the same wrap rules as Ghostty | `ghostty_terminal_resize` |
| Answer a question of the program when no client is connected | the callbacks `WRITE_PTY`, `DEVICE_ATTRIBUTES`, `XTVERSION`, `COLOR_SCHEME` and `SIZE` |
| Know when it is safe to add a client to the stream | `GHOSTTY_TERMINAL_DATA_VT_GROUND` and the continuation functions |
| Measure and limit memory | `SCROLLBACK_MAX_BYTES`, `MEMORY_USAGE` and the compression functions |

How Swift gets the library:

- A script builds the XCFramework from the tag `vt-1.0.2` of Ghostty. The package uses it as a binary target.
- The build of the library needs Zig 0.17. Only this script needs Zig. The daily build needs only Swift.
- CI runs the same script and keeps the result in a cache.
- Ghostty also publishes a built XCFramework, but only for its newest development build. We want a fixed version.

Not chosen: an emulator of our own, and SwiftTerm. Each one wraps lines in a different way than the
terminal of the client. Then a redraw after a resize can differ from the real screen.

## How a client attaches

**The connection.** Since version 0.7.1, a signed keeper has no socket of its own. It offers its session to
`havend` over XPC, and `havend` passes each new connection on. macOS checks the program at the other side.
See "How a program on the Mac connects" in `haven-design.md`. The file `~/.haven/run/<session id>.sock`
holds the process id of the keeper, so a new `havend` knows which sessions run (`KeeperMark`).

**The socket.** A keeper of a debug build without a developer team, or with a home folder of its own, listens
on a socket at that path. The folder is only readable for the user. The keeper also checks that the other side is the
same macOS user (`ClientCheck`). The path is short on purpose, because macOS permits only 104 bytes for a
socket path. The log of a session is `~/.haven/log/<session id>.log`. The variable `HAVEN_HOME` gives
another folder than `~/.haven`.

**The messages.** Each message has a type, a length and the data. The first message carries a version
number. Portal will use the same messages in a later phase.

| From | Message | Content |
| --- | --- | --- |
| client | `hello` | version, kind of client (terminal, control, watcher or viewer), columns, rows, size of a cell in pixels, `followsTheSize` for a window that can show a session at a size that is not its own, and `includesEarlierOutput` for a viewer |
| client | `input` | what the user typed, pasted or did with the mouse |
| client | `reply` | an answer of the terminal of the client to a question of the program |
| client | `focus` | the window of the client got or lost focus. A client that gets focus becomes the active client |
| client | `resize` | new columns and rows |
| client | `detach` | the client leaves, the session continues |
| client | `info request`, `end program`, `detach clients` | for `haven list`, `haven end`, `haven detach` and a watcher |
| client | `start text` | the text of a template for a terminal, from the background program: the keeper types it one time when the program is ready, and then the Enter key. An AI tool starts with its prompt as an argument, see "The prompt of Claude Code" in `docs/states-and-notifications-design.md` |
| client | `program is ready` | the AI tool of the session reported its start, from the background program: a start text for the tool waits for this |
| client | `clear screen` | the user pressed the clear key in a window: the keeper clears the output of the session (see "The clear key of a window"). Only for a keeper whose `welcome` has `clearsTheScreen` |
| client | `text request`, `typing` | the last lines of the session, and a text and keys to type, for the `haven` tool (see "The text of a session and typing for the haven tool"). Only for a keeper whose `welcome` has `givesTextAndTypes` |
| keeper | `welcome` | version and the data of the session, `clearsTheScreen` for a window and `givesTextAndTypes` for a control client |
| keeper | `refused` | the reason, for example another version of the messages |
| keeper | `output` | bytes for the terminal of the client, only for a terminal client |
| keeper | `info` | the data of the session, as the answer to `info request` or for a watcher after a change |
| keeper | `detached` | the client must leave, the session continues |
| keeper | `program exit` | the program stopped, with its exit code or its signal, and whether a client asked for the end |
| keeper | `session size` | the size of the session, and whether the session has the size of this window. Only for a terminal client whose `hello` has `followsTheSize` |
| keeper | `session text`, `typed` | the answers to `text request` and `typing` |

There are four kinds of client:

- A **terminal** client is a window. It shows the session and types in it.
- A **control** client gets answers and no output. `haven list` is a control client.
- A **watcher** follows the session. It gets no output. The daemon of Haven is a watcher.
- A **viewer** shows the session to a different person, who only looks (since version 0.7.0).

**The viewer.** The user can share a session with a different person: see "Share a session with a
different person" in `docs/connection-design.md`. Haven opens the connection for that person.

- A viewer gets the present screen and the output after it. It gets the lines above the screen only when
  `hello` has `includesEarlierOutput`. Haven sets it from the choice of the user for that share. Those
  lines go through `ViewerOutput` too.
- The keeper ignores each message of a viewer. A viewer never changes the size, the focus or the
  keyboard, and it gives no answer to a question of the program.
- A viewer does not count in the number of terminal clients. A session has 16 viewers at most, so the
  windows of the user always have room.
- `ViewerOutput` lets only the text, the sequences for the cursor and the styles, and the sequences for
  the colors pass. The title, the folder, the address behind a link, an image, a notification and a text
  for the clipboard do not pass. It reads each byte as the engine of Portal does. A test asks that engine
  for each byte that a program can put inside a sequence.
- `welcome` and `program exit` tell a viewer nothing about the command, the folder or the exit code.
- An older keeper does not know this kind. A keeper that knows it says so to its watcher with
  `takesViewers` in `welcome`.

**The watcher.** A watcher must not ask the keeper again and again. So the keeper sends it `info`
with the data of the session each time that data changes. The data that changes is the title that
the program set, the size and the number of terminal clients.

- The data in `welcome` is the first data that a watcher gets.
- The keeper compares the data at the end of each turn of its loop. It sends `info` only when the
  data differs from the data that this watcher got last.
- Changes that come in the same turn of the loop arrive as one `info`.
- A watcher can send `info request`, `end program` and `detach clients`, as a control client can.
- A watcher is not a window. It does not count in the number of terminal clients. The keeper
  ignores its `input`, its `resize` and its `focus`.
- `detach clients` makes each terminal client leave. A watcher stays connected.
- When the program ends, a watcher gets `program exit` before the keeper closes the connection.
- The messages keep version 1. An older keeper does not know the watcher. It closes the connection
  of a watcher without `refused`.

**The steps of an attach.**

1. `haven attach` moves the text of its window into the scrollback of the terminal. So the user does
   not lose what the window showed, and the redraw starts in an empty window.
2. The client connects and sends `hello` with its size.
3. When no other client is connected, the copy of the screen takes the size of this client.
4. The keeper writes the copy of the screen as terminal sequences and sends them as `output`.
5. When the program is in the middle of a sequence, the keeper sends the start of that sequence
   after the screen. So the terminal of the client reads the rest of the sequence correctly.
6. From the next byte, the client gets the live output.
7. The keeper gives the pseudo-terminal the new size. The program then gets the usual resize signal.

**The redraw** has two parts, as in zmx:

1. The scrollback, as text with colors and styles. It moves up into the scrollback of the client's
   own terminal. So the user scrolls with the normal scroll of the terminal. There is no copy mode.
2. The visible screen, with the state that belongs to it: the alternate screen, the modes, the
   keyboard protocol, the position and the shape of the cursor, and the title.

A long line can start in the scrollback and end on the visible screen. The keeper sends such a line
in one piece, so the terminal of the client wraps it again as one line after a resize.

The redraw leaves out the "synchronized output" mode. zmx found that a client can stop its updates
when a redraw sends this mode.

The redraw does not send the color palette. The colors belong to the terminal of the client.

**Detach.** The client leaves on the detach key `Ctrl+\`, on `haven detach` or when its window
closes. The keeper then sends the sequences that put the terminal back: normal screen, normal
keyboard, no mouse capture, visible cursor. The keeper sends them, because only the keeper knows
if the program uses the alternate screen.

**A slow client.** Each client has a buffer with a limit of 8 MB. A client that is too far behind
gets the current screen in place of the missed bytes. So one slow client cannot stop the program or
the other clients. The missed lines are not in the scrollback of that client.

A watcher has the same limit. A watcher that is too far behind gets the newest data of the session
in place of the `info` messages that wait for it.

## The clear key of a window

Added on 2026-12-20, after a report of Tim: Cmd+K cleared the output in Portal, and the output came
back after a change to a different session and back.

**The cause.** Cmd+K is the clear key of the terminal engine in Portal (`clear_screen`). The engine
clears its own terminal: the history, and the rows above the cursor. The copy of the screen in the
keeper still had the complete output. A window that opens later gets the redraw of that copy. Portal
opens a new window at each change of the session.

**The rule.** The keeper owns the output of a session. So the keeper does the clear, and each
terminal that shows the session follows it.

1. A window sends `clear screen` in place of the clear of its own engine.
2. The keeper makes the bytes of the clear from the state of its copy (`ScreenCopy.clearSequences`).
3. The keeper writes these bytes to its copy and sends them as `output` to each window that follows
   the live output, the window that asked included.
4. Each terminal reads the same bytes at the same place in the output. So the windows and the copy
   show the same after the clear, and a window that opens later gets the cleared copy.

The result does not depend on the order of two things, because only the keeper acts. With a clear
in the engine of a window and a second clear in the keeper, a redraw of the shell could come between
the two.

**The bytes of the clear** follow the clear key of the Ghostty app:

| State of the copy | Bytes for the terminals | Bytes for the program |
| --- | --- | --- |
| The alternate screen | None. A program draws that screen itself. | Cmd+K as a key of the kitty keyboard protocol (`CSI 107;9u`), only when the program asked for that protocol. The engine gives the key to the program there too. |
| The cursor is at a prompt that the shell marks (OSC 133) | Cursor to the first row, erase the window, erase the history | A form feed (Ctrl+L). The shell draws its prompt again. |
| Each other state | Scroll the rows above the cursor out of the window, move the cursor up by the same number, erase the history | None |

- Most shells have no prompt marks. Then nobody knows if a shell waits, so the row of the cursor
  and the rows below it stay, as in the engine.
- At a marked prompt, the library moves the window into the history when the window is erased. So
  the erase of the history comes last. The Ghostty app erases the history first there, and the last
  window stays in its history. This is a difference from the look of before, only for a shell with
  prompt marks.
- The Ghostty app also removes each image of the kitty graphics protocol at its clear. The keeper
  removes only the images that leave the window with the rows above the cursor.
- A window that opened later does not have the marks: the redraw is text. Its terminal erases the
  window in place. The cursor goes to the first row before the erase, so the two kinds of terminal
  end in the same state.
- The bytes go into the output only between two sequences of the program. The keeper waits a
  maximum of 250 ms for the end of a sequence. After that time the request is gone.
- A window that waits for a fresh screen at that moment gets no bytes of the clear. The same holds
  for a window that is too far behind, when the bytes of the clear are in the output that the keeper
  drops. A fresh screen draws only the window again. So the fresh screen of such a window also
  erases the history of its terminal.
- The window that asks becomes the active client, as for each key that the user types.
- Only a terminal client can ask. The keeper ignores `clear screen` from each other client.

**An older keeper.** A keeper of before this message closes a connection that sends it a type that
it does not know. A session can run for days in such a keeper. So the keeper tells a window in
`welcome` that it knows the message, with the optional field `clearsTheScreen`. A window sends
`clear screen` only then. For an older keeper the engine of the window clears its own terminal, as
before, and the output comes back in a later window.

**Portal.** The terminal view takes Cmd+K before the engine gets it (`PortalTerminalView` on the
Mac, `PhoneTerminalView` for a hardware keyboard of the iPhone). It asks `SessionStream.clearScreen`.
That function is false for an older keeper and while the stream has no connection. The key then
goes to the engine. With a keeper that clears, a different binding for Cmd+K in the Ghostty config
of the Haven has no effect in Portal. The debug argument `--clear-key-after <seconds>` of Portal
for the Mac does the two steps of the key with no key, for a check.

**Not covered.** `haven attach` shows a session in a terminal app of the user. The clear key of
that app clears only that app: the app does not tell Haven about it.

## The text of a session and typing for the haven tool

Added on 2026-12-23 for version 0.3.0. `haven read`, `haven send` and the MCP server use it.

**The text.** A control client sends `text request` with a number of lines. The keeper gives the last
lines of its copy of the screen as plain text, 5000 lines at most. A line that the window wraps is one
line. For a program on the alternate screen, the text is only the window, and `isOnlyTheWindow` tells
that. For a session that runs the shell of the user, `commandRuns` tells if a command has the keyboard.

**The typing.** A control client sends `typing` with a text, keys or the two. The keeper has a queue
(`TypingQueue`) and types one step at a time:

- It starts after the start text of the session and its Enter key.
- After a text it waits 250 ms, and after a key 100 ms. A program reads keys that arrive together as a
  paste, and the window of an AI tool draws again after each key.
- It waits until the program read the step before. A program that does not read its keyboard in time
  gives `refused` with the reason.
- It answers `typed` when the program read all of it.
- A `typing` with no text and no key asks when the start text is over. The answer is `typed`, or
  `refused` with the reason when the program did not get the start text. `haven start` and
  `start_session` use this.
- The text gets the paste marks when the program asked for them, as a start text does. Control
  characters are removed from the text. A key gets the form that the program asked for
  (`ScreenKeys`).
- The typing counts as typing of the user, so "input required" ends. The active window and the size of
  the session stay as they are.

**An older keeper.** A keeper of before these messages does not have `givesTextAndTypes` in its
`welcome`. The tool then becomes a window of the session for a moment. It takes the size that the
session has and it has no focus. So nothing changes for the program and for the other windows.

**The tests** are `KeeperTypingTests`, `ScreenTextAndKeysTests`, `KeyPressTests` and `OlderKeeperTests`.

## The shell after the program

Added on 2026-12-20, after a decision of Tim: a session of Claude Code keeps a terminal after
Claude Code leaves it, as a terminal session in which the user started `claude` and left it. The
rule for Haven and Portal is "The terminal after Claude Code" in `docs/haven-design.md`.

**The option.** The keeper has the option `--shell-after-command`. The daemon gives it for a
session of an AI tool: a new session of Claude Code and a session that "Continue session" starts.
A session with no command, and a session of the `haven` tool with a command, do not have it.

**The rule.** The keeper starts the login shell of the user in place of the program of the
command when three things are true:

1. The session has the option.
2. The program ended with exit code 0 and no signal stopped it.
3. Nobody asked for the end of the session.

Each other end is the end of the session, as before. A crash keeps its exit code for the clients,
and a user who ended the session wants no shell.

**What the keeper does.**

- It reads the last output of the program, so that output comes before the first output of the
  shell.
- It starts the login shell on a new terminal of its own, with the environment and the folder of
  the session, at the size of the session. This is the start of a session with no command.
- The copy of the screen stays. So each window keeps the output of the program above the prompt
  of the shell, and a window that opens later gets the two.
- From here the session is a session with no command for each rule of the keeper: who sends a
  terminal signal, when the shell has the keyboard, and the `command` in the data of the session.
- What the program showed as its work is gone, so the session shows as a terminal.
- A start text that still waited for the program is gone. A start text that arrives later is not
  taken. The text was for the tool, and the shell would run it as a command.
- When the shell does not start, the session ends with the exit of the program.

**How the daemon hears it.** The data of the session for a watcher has an empty `command` and the
process of the shell. The daemon knows the session with a command. So an empty command tells it
that the shell took the place of the tool. This needs no new message and no new field. A daemon
that starts after the change reads the same data in `welcome`.

**The shell ends.** The end of that shell is the end of the session, with its exit code. The
keeper starts no second shell.

**Why the keeper starts the shell.** Two other ways were possible, and both are worse.

- The command of the session could run the tool and then become a shell (`claude; exec zsh -l`).
  That needs the syntax of each shell of a user, and the keeper cannot see the moment of the
  change: the process stays the same.
- The session could start as a shell, and the keeper could type `claude`. A start file of the
  shell that reads the keyboard can then take the typed text, and the tool does not start.

The start of Claude Code itself did not change with this rule.

**Tests.** `KeeperShellAfterTests` has the rules of the keeper with test programs. The tests for
the daemon are `ToolSessionShellTests` and one test in `ContinueSessionTests`.

## Size and more than one client

- The session has one size at a time.
- The active client is the client that the user uses now. The session takes its size. A client
  becomes the active client when it reports the focus with `focus` and when the user types in it.
  (Changed on 2026-12-14. Before, only a key made a client the active one.)
- The other clients show the same session at that size. A window with fewer columns than the
  session cannot show it at its normal text size: each long line would break. A window of Portal
  shows such a session in smaller text (see "A window that is narrower than the session" below).
  `haven attach` and a window of before 2026-12-14 cannot do that.
- When the active client leaves, the oldest client with the focus becomes the active client. With no
  such client, the oldest client does. A client that never reports its focus counts as a client with
  the focus.
- A window of Portal reports the focus itself, at each of these moments:
  - Its terminal gets the keyboard.
  - The window opens or comes to the front.
  - The user clicks, taps or scrolls in its terminal.

  It sends one such report in each half second. It does not pass on the focus reports of its
  terminal engine: the engine makes them only while the program asked for them, and on the Mac it
  also makes them for a window in the background.
- A terminal can be in use with no keyboard, such as on the iPhone with the keyboard closed. Such a
  window sends `focus` on and `focus` off in one write. The keeper makes it the active client. The
  keeper tells the program about the focus one time at the end of each turn of its loop, so the
  program hears nothing of this pair. A keeper of before 2026-12-14 tells the program about each
  of the two.
- `haven attach` reports the focus at its start, because the user started it in that window. After
  that it passes on the focus reports of its terminal.
- When the session gets another size, each other client gets the current screen again. Its terminal
  still has the layout for the old size.

### A window that is narrower than the session

Added on 2026-12-14. A window of Portal that has fewer columns than the session shows the complete
screen in smaller text. When the user uses that window, the session takes its size and the text
has its normal size again.

- The window must know the size of the session. A terminal client asks for it with
  `followsTheSize` in its `hello`. The keeper then sends it `session size` directly before each
  screen: the first screen, and each new screen after a change of the size. The message also says
  whether the session has the size of this window.
- A client of before this message does not know it and would close its connection. So the keeper
  sends it only to a client that asked. A keeper of before this message sends none, and the window
  then shows the session as before.
- The active client that changes its own size gets no `session size` and no new screen. The session
  follows it.
- When a different client of the same size becomes the active client, no client gets a new screen.
  The two clients then get `session size` alone, so each one knows which of them has the session.
- The screen after a `session size` is drawn for that size. So Portal keeps the output that follows
  the message until its terminal engine has the grid for it. A view that does not answer in one
  second gets the output anyway.
- A second `session size` can arrive before the view answered the first one, for example when a window
  opens a session that a different window has. Portal then shows the two screens one after the other,
  each at its own size. Otherwise the lines of the first screen appear twice in the history.
- The window can change its size while that screen is on its way. In a window with fewer rows, the
  first lines of the screen would move out of the window. So Portal drops that screen and opens the
  session again with the new size.
- The engine draws a cell with whole pixels, so no text size gives an exact number of columns.
  Portal makes the text smaller until the columns of the session fit. Then it makes the terminal
  view narrower by the columns that are too many. The engine then has exactly the columns of the
  session, and each line breaks where it breaks in the session.
- The lowest text size is 4 points of the engine, the lowest size of a pinch on the iPhone. A
  session that is wider still keeps that size. Its terminal view is then wider than the window, and
  the window cuts it at the right.
- The smaller text is no setting. Portal does not save it, and "Text size" in the menu of a session
  changes the normal text size. A step of the text size in a window with smaller text first gives
  the session to that window.
- The window keeps the size that it has at its normal text size for Haven. It measures that size
  again when the session gets another size and when the window gets another width.
- Only the columns count. A window with fewer rows than the session and enough columns stays as it
  is.
- Portal changes the text size and the width of the view only after the terminal engine has
  returned from its own call. The engine reports a new grid in the middle of a change of the text
  size that the user made. See "The calls of the terminal engine to Portal" in `haven-design.md`.

## Questions from the program to the terminal

A program asks the terminal questions, for example "which keyboard protocol do you support?".

- **A client is connected.** The question goes to the real terminal and the real terminal answers.
  The keeper passes on only the answer of the active client. So the program gets one answer.
- **No client is connected.** The keeper answers with libghostty-vt. This is the same engine as the
  real terminal, so the form of each answer is the same.
- **Only a watcher is connected.** A watcher has no terminal. So the keeper answers, as with no client.
- The name and the version in such an answer come from the terminal that started the session. The
  pixel size comes from the last active client.
- The keeper does not know the colors of the terminal. So a question about a color gets no answer
  while no client is connected.
- **"Do you know the program status?" (`OSC 7501 ; ?`)** always gets its answer from the keeper, also
  while a client is connected. The keeper reads the status, and the terminal in Portal does not
  answer this question. An answer of a client to this question does not reach the program, so the
  program gets one answer. (Changed for 0.9.1)

Claude Code 2.1 asks these questions at its start: the name and version of the terminal, the
keyboard protocol, the device attributes, synchronized output, the kitty graphics protocol, the
size of a cell and the mouse mode with pixels.

`haven attach` must tell `input` from `reply`. It uses the parser of the library for this. In a case
of doubt it sends `input`. This only matters when two clients are connected at the same time.
Portal has the engine built in and knows the difference exactly.

## What passes through untouched

The keeper does not read or change the live stream in either direction. So each feature works when
the terminal of the client supports it: true color, the kitty keyboard protocol (Shift+Enter),
synchronized output, bracketed paste, focus events, mouse modes, the alternate screen, links,
the clipboard and notifications.

Two additions:

- The keeper tells the program if a window of the session has focus. The session has focus while
  one connected window has it. When the last client leaves, the session loses focus. The keeper
  does this only when the program asked for focus events. Claude Code uses it to decide if it sends
  a notification.
- The redraw must restore each of these modes. The acceptance checklist tests this for each feature.

## What the program sees

- In phase 0 the program gets the environment of the terminal that ran `haven start`. This includes
  `TERM`, `TERM_PROGRAM`, `COLORTERM` and `TERMINFO`. So Claude Code sees the same terminal as in a
  direct start.
- The keeper adds no terminal name of its own. A different name would make programs turn features off.
- The keeper adds one variable, `HAVEN_SESSION`. `haven attach` uses it to refuse an attach from
  inside the same session.

## The two renderers of Claude Code

| Renderer | How it draws | What the keeper must get right |
| --- | --- | --- |
| Classic (`CLAUDE_CODE_NO_FLICKER=0`) | On the normal screen. The conversation is in the scrollback of the terminal. | The redraw must rebuild the scrollback and put the cursor on the exact same position. |
| Fullscreen (`CLAUDE_CODE_NO_FLICKER=1`) | On the alternate screen, with its own scroll and mouse support. | The redraw must restore the alternate screen, the mouse modes and the keyboard protocol. |

The amount of scrollback that the keeper keeps is a setting. We choose the default after we measure
the memory of real sessions.

## Safety

- The keeper does not listen on the network.
- Only a program of the same macOS user and the same developer team can connect.
- The log of the keeper never contains bytes from the session.
- The keeper starts the unchanged program. It does not read the output to build another interface.
  The library reads the output only to keep the copy of the screen.
- The keeper does not read or store a login of an AI tool.

## Tests

- Unit tests: the messages, the split between `input` and `reply`, and the redraw. A redraw test
  feeds output to one copy of the screen, sends the redraw to a second copy and compares the two.
- Session tests: they start a real keeper with a shell. A test client acts as a terminal window.
  They cover attach, detach, two clients, sizes, questions of the program, focus, a slow client,
  a watcher and the end of the program.
- Clear tests. `ScreenCopyTests`: the bytes of a clear in each state of the copy, a second
  terminal that reads the same bytes, a terminal without the prompt marks, and the redraw after a
  clear. `KeeperClearTests` with a real keeper: a window that opens after a clear gets no older
  output, each open window loses the output, the alternate screen, a marked prompt, and a window
  that missed the clear. `ClearScreenTests`: a window of Portal through the background program,
  and a keeper of before the clear, which gets no message that it does not know.
- Tool tests: they run the real `haven` in a pseudo-terminal of the test.
- Claude Code tests: they start the real Claude Code in a keeper, for the two renderers. They
  compare a window that stayed open with a window that connects later. They only run on request,
  because they need a Mac with Claude Code.
- By hand: the acceptance checklist of phase 0 in a Ghostty terminal, for the two renderers and
  for a shell. The results are in `docs/keeper-test-notes.md`.

## Known limits

- When the program uses the alternate screen, a new client gets that screen only. It does not get
  the text and the scrollback of the normal screen behind it.
- A question about a color gets no answer while no client is connected.
- `haven attach` cannot always tell an answer of the terminal from a key. The report of the cursor
  position for row 1 has the same form as F3 with a modifier key. This only matters when two
  clients are connected.
- When `haven attach` is killed, it cannot put the terminal back. The command `reset` does that.
- The keeper has no limit for the memory of all sessions together. Each session keeps a maximum
  of 10 MB of scrollback.

## Order of the work

1. Build libghostty-vt as an XCFramework and call it from Swift.
2. A keeper without the copy of the screen: start, attach, detach, list and end.
3. Add the copy of the screen and the redraw. Test the classic renderer and its scrollback first.
4. Answers to questions when no client is connected.
5. Two clients, and the slow client.
6. The complete checklist.

## Found during the research

- **Claude Code has its own background sessions** (`claude --bg`, `claude attach`, `claude agents`).
  They keep a session alive on one machine. They always use the fullscreen renderer. They stop the
  process of an idle session after about one hour and start it again on an attach. They have no
  access from another device. They are only for Claude Code. So the keeper is still needed. We must
  test what happens when the user moves a session to the background from inside a keeper.
- **Claude Code reports its state to the terminal** (working, waiting for the user, done) with the
  sequence OSC 7501. libghostty-vt can give this to the keeper. This can make the "needs you" state
  of phase 3 simple. Verify this in phase 3.
- **libghostty-vt can save and restore a complete terminal.** This is exact, but the other side must
  also use the library. Portal does. So Portal can get an exact redraw in phase 1.
- **The build of the library needs Zig 0.17.** Homebrew has it. It is free.

## Sources

- libghostty-vt: https://github.com/ghostty-org/ghostty (folder `include/ghostty/vt`, tag `vt-1.0.2`)
- The Swift example: https://github.com/ghostty-org/ghostty/tree/main/example/swift-vt-xcframework
- zmx: https://github.com/neurosnap/zmx and https://zmx.sh/architecture
- Claude Code and terminals: https://code.claude.com/docs/en/terminal-config.md
- The fullscreen renderer: https://code.claude.com/docs/en/fullscreen.md
- Background sessions of Claude Code: https://code.claude.com/docs/en/agent-view.md
