# Test notes of the session keeper

Phase 0 is done when each item of the acceptance checklist passes in a real terminal, compared with
`claude` started directly. This file gives the result of each item.

Each item has two results:

- **Automatic**: a test in `HavenKit/Tests` checks it. `swift test` runs these tests.
- **By hand**: a person checks it in a Ghostty terminal. A test cannot see flicker or the look of a color.

## Results on 3 December 2026

Mac with Apple silicon, macOS 27.2, Swift 6.4, libghostty-vt 1.0.2, Claude Code 2.1.335.

| # | Item | Automatic | By hand |
| --- | --- | --- | --- |
| 1 | Start `claude` in a keeper, close the window, attach from a new window: the screen is the same. | Pass | Pass. The text in the prompt that was not sent was there too. |
| 2 | Quit the terminal app: the session continues and can be attached again. | Pass for a closed window and for a killed tool | Pass. The session started in Terminal.app. After a quit of that app, another terminal showed it again. |
| 3 | The scrollback of a long conversation works as in a normal terminal. | Pass for the scrollback of a shell | Pass, with one remark (see below) |
| 4 | Shift+Enter inserts a new line. | Pass | Pass |
| 5 | Colors, bold, links and the cursor look the same. | Pass: the colors, the styles, the links and the cursor are equal | Pass: no difference seen |
| 6 | A larger and a smaller window wrap the lines correctly. | Pass | Pass |
| 7 | Long output shows no flicker and no garbled lines. | Not possible | Pass: no flicker reported |
| 8 | Two windows on the same session both stay correct. | Pass | Pass |
| 9 | The session continues when the `attach` client is killed. | Pass | Pass. The killed window needs `reset`, as after each `kill -9` of a full-screen program. |
| 10 | The two renderers of Claude Code pass the items above. | Pass for items 1, 4, 5, 6 and 8 | Pass for the classic and for the fullscreen renderer |
| 11 | A plain shell session passes the items above. | Pass | Pass |

"Pass" in the Automatic column means that the tests of that item passed in each run of this day.

The checks by hand were done in a terminal with the engine of Ghostty, once with the classic
renderer and once with the fullscreen renderer of Claude Code.

Remark on item 9: with the fullscreen renderer, the killed window also keeps the mouse mode of
Claude Code. A move of the mouse then prints numbers in the shell until `reset` runs.

Remark on item 3: above the start of the session, the scrollback had empty rows with the height of
the window. The cause was `haven attach`: it moved the whole window into the scrollback, also the
empty rows. It now asks the terminal for the position of the cursor and moves only the rows with text.

## What the automatic tests do

- **Session tests** (`KeeperSessionTests`, `KeeperQuestionTests`): they start a real keeper with a
  shell. A test client acts as a terminal window and draws the output with the engine of Ghostty.
  So a test reads what a user sees.
- **Tool tests** (`HavenToolTests`): they run the real `haven` in a pseudo-terminal. They close the
  window, kill the tool, resize the window and press the detach key.
- **Claude Code tests** (`ClaudeCodeTests`): they start the real Claude Code in a keeper, once with
  the classic renderer and once with the fullscreen renderer. One window stays open. A second window
  connects later. The test compares the text, the colors, the styles, the cursor and the keyboard
  mode of the two windows. They type in the prompt and never send it, so they use no model.

Run the Claude Code tests like this, with a folder that Claude Code trusts already:

```sh
HAVEN_TEST_CLAUDE=1 HAVEN_TEST_CLAUDE_FOLDER="$HOME/some/project" swift test --package-path HavenKit --filter ClaudeCodeTests
```

## How to check an item by hand

Build the programs first, as the README says. Do each step once with the classic renderer and once
with the fullscreen renderer. In Claude Code, `/tui default` selects the classic renderer and
`/tui fullscreen` selects the fullscreen renderer.

1. Run `haven start claude` in a project folder. Ask Claude Code for a long answer, for example a
   long explanation with a code block. Look for flicker and for garbled lines while the answer comes (item 7).
2. Scroll back to the start of the conversation and to the end again (item 3).
3. Press Shift+Enter in the prompt (item 4).
4. Make the window larger and smaller (item 6).
5. Open a second window and run `haven list`, then `haven attach <id>`. Compare the two windows.
   Type in the one and in the other (items 5 and 8).
6. Close the two windows. Open a new window and attach again. Compare with what you saw before (item 1).
7. Quit the terminal app. Start it again and attach (item 2).
8. In a window that shows no session, run `pkill -9 -x haven`. This kills each `haven` client and
   not the keepers. Then attach again (item 9).
9. Do steps 1 to 8 with `haven start` for a plain shell (item 11).

Write the result of each item in the table: "Pass", or what was wrong.

## Measurements

| What | Result |
| --- | --- |
| Memory of one keeper with an empty shell session | 9 MB |
| Memory of one keeper with a full scrollback (the limit is 10 MB) | 19 MB |
| Time of the build of libghostty-vt | about 2 minutes, one time |

## Found with these tests

- Claude Code asks the terminal seven questions at its start. The keeper answers each one in the
  same form as Ghostty when no window is connected. `docs/keeper-design.md` lists the questions.
- Claude Code changes small parts of its screen a moment after a resize. A test that compares two
  windows must read the two windows until the two are quiet.
- Claude Code changes its hints by itself. One hint goes away after some seconds. Another hint
  comes when the session gets focus and the clipboard holds an image. The hints are in the row
  above the prompt box and in the rows below it. A test that compares the screen before and after
  a pause must leave these rows out.
