# Design of OpenCode and Grok Build

Status: OpenCode and Grok Build are built on 2026-12-29, for version 0.9.1. Tested in sessions of Haven with OpenCode
2.5.1 and 2.7.0, Grok Build 2.0.31 and Claude Code 2.1.358, on a virtual Mac with no network and with a fake AI service.
Tim tested both tools with a real login on the same day.

## No Cursor CLI

Cursor changed its name to Grok Build on 2026-11-30. The program `grok` (Homebrew: `grok-build`) is the successor of the
Cursor CLI (`cursor-agent`), and the website of Cursor has the new name too. So Haven supports Grok Build and not the old
program. The Cursor CLI still gets new versions, and many people use it: Homebrew counted 10,814 installs in 30 days, and
8,635 for Grok Build.

When people ask for it, it can work like this. It sends no program status, and its hooks tell no permission and no
question. But with `display.showStatusIndicators` in `~/.cursor/cli-config.json`, its window title has the state: "Waiting
for confirmation", "Waiting for you", "Working" and "Ready". The setting is off by default. This comes from its code, and
nobody tested it: a test needs an account.

The lists of the apps show the tools in this order: Claude Code, Codex, Antigravity CLI, OpenCode, Grok Build. A new tool
comes after the tools that the user knows from an earlier version.

## What each tool can report

| | OpenCode | Grok Build |
| --- | --- | --- |
| The program | `opencode` | `grok` |
| Working, needs you, done | The program status of the terminal (OSC 7501), since 2.2.0 | The same, since 1.0.52 |
| A permission | Needs you, "Permission needs input" | Needs you, "Allow `rm`, `touch`?" |
| A question | Needs you, "Input needs response" | Needs you, with the text of the question |
| The answer | Working within half a second | Working within half a second |
| An error of the AI service | Done | Needs you, "Sign in again" for a login that does not work |

So the states of the two work in each session of Haven, with no switch.

- OpenCode sends `idle` after an error of the AI service, and nothing about the error. So Haven cannot show it.
- OpenCode 2.5.1 shows "needs you" in each session of a folder when one of them waits. OpenCode 2.7.0 does not
  (https://github.com/anomalyco/opencode/pull/71421). So Haven needs no option for it.
- While Grok Build works, its window title is `⠙ - Waiting for response… - Fix the tests - grok`. The title of OpenCode is
  `OC | Fix the tests`. The name of the session is only `Fix the tests` (`SessionTitle`). Without this, the name in the
  lists would change all the time.
- The default of Grok Build is "auto-review": it approves simple actions itself. So it asks less often than the others.
- Grok Build first asks the terminal if it knows the program status, and it tells no status without an answer. Then it
  only shows its progress, so the session stays "Working" at a question. Tim found this in a session with an open window
  of Portal. The keeper always answers now. A test must have an open window: without one, the keeper answered already.

## A new session with a prompt

| The prompt | OpenCode | Grok Build |
| --- | --- | --- |
| The command | `opencode --prompt=<prompt>` | `grok -- <prompt>` |
| A prompt that starts with "-" | Plain text. With a space in place of "=", it is an option | Plain text |
| `!touch file` | Plain text | Plain text |
| A slash command at the start | **A command of the user or of the repository runs** | **Runs.** A space before it does not stop it |
| A slash command later in the text | Plain text | Plain text |

A prompt can come from a ticket of somebody else. Two of these commands are dangerous (both tested):

- **Grok Build:** `/always-approve` turns off each permission question.
- **OpenCode:** a command file in the repository can run the text after it in a shell, with no question. With 2.5.1, this
  works with each command file: ``/issue 1 !`touch file` ``. With 2.7.0, it works with a file that has a shell block with
  `$1` or `$ARGUMENTS`: `/view 1; touch file`. A command that is part of OpenCode is plain text. The first test missed
  this, because the background program of OpenCode did not know the folder yet.

So Haven puts U+200B directly before the slash, and then nothing runs. OpenCode and Grok Build send that character to the
AI, and Antigravity CLI does not. `runs_slash_commands` in `adapter.json` tells where a command can run: `nowhere`
(Codex, also tested with a command of the user), `at_the_start` (OpenCode and Grok Build) and `everywhere` (Antigravity
CLI). So a path in the middle of the text stays as it is. An adapter without the value gets the protection at each place.

## The adapter for Grok Build

A plugin with `.grok-plugin/plugin.json` and `.mcp.json`:

- Add: `grok plugin uninstall {haven}`, `grok plugin install {extension} --trust` and `grok plugin enable {haven}`. A second
  install gives an error without the first command. The last one is for a user who turned the plugin off before.
- Check: `grok inspect --json`, with `"name": "{haven}"`, a path in `installed-plugins/grok-build-...` and
  `"enabled": true`. `grok plugin list --json` does not tell if the user turned the plugin off.
- Remove: `grok plugin uninstall {haven}`
- Update: not needed. Grok Build makes a link to the folder of Haven's copy.

The MCP server gets no `HAVEN_SESSION`. So a new session goes into the project of the folder, as for Codex.

**Grok Build also runs the plugins of Claude Code.** With the switch of Claude Code on, version 0.9.0 shows a session of
Grok Build as "Claude Code", with the states of the hooks. Two changes solve this:

- The script of the plugin for Claude Code does nothing when Grok Build or the Cursor CLI runs it. The two set
  `GROK_PLUGIN_ROOT` or `CURSOR_PLUGIN_ROOT`.
- Grok Build reads the copy that Claude Code made at the install, and not the copy of Haven. So the adapter for Claude
  Code has an update command now, `claude plugin update`, and the plugin has a new version number.

With the switch of Grok Build on, its own plugin of Haven takes the place of the one of Claude Code, because the two have
the same name. So it never gets two MCP servers of Haven. With only the switch of Claude Code on, Grok Build still gets the
MCP server of Haven from that plugin. Haven cannot prevent this. "MCP access" counts for it too. Grok Build then also says
"Hooks loaded with 10 errors": each hook of that plugin has `async`, which Grok Build does not know. The message does no
harm, and it goes away with the switch of Grok Build on.

## The adapter for OpenCode

OpenCode has no command that removes an MCP server. A plugin file does it: `{haven}.js` in the folder `plugins` of the
OpenCode settings. It adds the server with `ctx.mcp.transform`. Haven writes and removes only this file, with the script
`plugin.sh` of the extension. An alias of the user, such as `cp="cp -i"`, does not count in a script.

- The folder is `~/.config/opencode/plugins`, or the one of `OPENCODE_CONFIG_DIR` or `XDG_CONFIG_HOME`. Haven keeps the
  place of its file in `.opencode.place`, next to its copy. So it also removes the file from a folder that the user does
  not use anymore.
- A file of the user with the same name stays. The switch then says "The plugin couldn't be added."
- OpenCode reads its plugins at the start of its background program. So Haven runs `opencode reload` after a change, but
  only while that program runs: the command would start it. A session that works goes on (tested).
- **OpenCode 1 does not start anymore with this file.** So Haven adds it only to version 2 or newer. For an older version,
  the switch says "The plugin couldn't be added."
- One background program works for all sessions, with the variables of the session that started it. So the MCP server would
  get the wrong `HAVEN_SESSION`. The file sets it to an empty text. A command in OpenCode gets the right one.

## Portal

With more programs than the row "Program" of the window "Templates" has room for, the row has a menu in place of the
segments. Portal for the iPhone has that menu already.

## The security review

Done on 2026-12-29 by reading, with a test of the serious point. It found the commands of OpenCode in a prompt (see
above) and four small points about the plugin file, which are all corrected. A tool that did not take the plugin also
keeps no copy anymore, so "New session" does not offer it.

One small point stays: with only the switch of Claude Code on, Grok Build has the MCP server of Haven (see above).

## Other tools that send the program status

https://areweosc7501yet.com lists them. GitHub Copilot CLI, Amp, Factory Droid, Kiro CLI, goose, Crush, Mistral Vibe,
Qwen Code and pi send it. Haven has not been tested with them.
