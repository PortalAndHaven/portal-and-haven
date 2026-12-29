# Design of Codex and Antigravity CLI for version 0.9.0

Status: built on 2026-12-28 and 2026-12-29. Tested with Codex 0.180.0, Antigravity CLI 1.6.5 and Claude Code 2.1.358,
each with a home folder of its own and a fake AI service.

## The choice

| | Codex | Antigravity CLI |
| --- | --- | --- |
| The program | `codex` | `agy` |
| Working, needs you, done, error | The program status of the terminal (OSC 7501) | The same, since its version 1.4.0 |
| Haven's MCP server | A plugin, through the switch in "AI tools" | A plugin, through the switch in "AI tools" |
| Hooks | No, see below | No, see below |
| A new session in Portal, and a template | While its switch is on | While its switch is on |
| "Continue session" | No | No |

So the states of the two work in each session of Haven, with no switch and no question to the user. The switch lets
the tool use Haven, and it adds the tool to "New session".

**Why not Gemini CLI.** The first build had it. Since 2026-06-18, Gemini CLI works only with a license of Gemini Code
Assist or with a paid API key. Google moved the free accounts and the accounts with Google AI Pro and Ultra to
Antigravity CLI. Tim chose on 2026-12-29 to replace it.

## The program status of the terminal (OSC 7501)

A program tells its terminal what it does: `ESC ] 7501 ; state=working:app=codex ESC \`. It is a proposal of
October 2026: https://www.superlogical.com/rex/docs/build/program-status.

| Part | Values |
| --- | --- |
| `state` | `idle`, `working`, `done`, `blocked`, `error`, `clear` |
| `kind`, only with `blocked` | `permission`, `question`, `auth` |
| `app` | The name of the program, such as `codex` |
| `id` | A record of its own next to the main one, such as `startup/hooks` for a question at the start |
| `title`, `msg` | A text in base64. Codex sends none. Antigravity CLI sends the title of the conversation and a text for each state |

It goes through the output of the session itself, so Haven never mixes up two sessions. This is layer 1 of
`states-and-notifications-design.md`. The rules are there, under "The program status (OSC 7501)". The keeper reads
it with libghostty-vt (`GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS`).

- The texts of the card are "Needs your permission.", "Asks a question.", "Asks you to log in." and "Stopped because
  of an error.", or the `msg` of the program.
- The `title` of the main record is the name of the session when the program sets no window title (`SessionTitle`).
  Antigravity CLI sets no window title.
- A report of an adapter wins, as for each signal of layer 1.
- A person who only looks at a shared session gets no such sequence (`ViewerOutput`).
- A program in the session chooses the text. So it is limited in length and has no control characters, as the
  text of a notification.

**Claude Code sends it too.** It first asks the terminal (`OSC 7501 ; ?`), and it sends the status only after an
answer. The keeper always gives that answer. In 0.9.0 it did not while a window showed the session, so the middle column
below was only true for a session that started with no window. Tested on 2026-12-29 with the fake service:

| What happened | Without the plugin of Haven | With the plugin |
| --- | --- | --- |
| A command that needs a permission | Needs you, "approve Bash: touch ..." | Needs you, "Asks to run a command: Makes a file" |
| A key that only moves the choice | Still needs you | Still needs you |
| The answer "yes" | Working within half a second | Working within half a second |
| Escape at a question, or during work | Done | Done |
| A question with choices | Needs you, "answer: Which tax rate applies? (Six · Twelve)" | Needs you, "Which tax rate applies?" |
| An error of the AI service | Needs you, "API Error: 400 ..." | Needs you, "Stopped because of an error." |

So a session of Claude Code also has its states while its switch is off. The rule "the terminal starts to show work,
so the question has its answer" stays as it is: with the plugin on, it now takes the program status in place of the
progress mark. It still works for an older Claude Code.

**Antigravity CLI** also asks the terminal first. Tested on 2026-12-29 in sessions of Haven, on a virtual Mac with no
network:

| What happened | The session shows |
| --- | --- |
| The question at the first start in a folder | Needs you, "Trust this folder?" |
| A command that needs a permission | Needs you, "Approve Bash: touch ..." |
| A key that only moves the choice | Still needs you |
| The answer "yes" | Working within half a second, and done after the command |
| The answer "no" or Escape | Done |
| A question with choices | Needs you, "Which tax rate applies?" |
| An error of the AI service | Needs you, with the text of the error |

## Why no hooks

**Codex:**

- Codex runs one background program for all its windows ("daemon", on by default since a version of 2026). It
  runs the hooks. The hooks get the environment of the first window that started it. In the test, two sessions
  of Haven both reported as the first one. `codex --no-daemon` avoids it, but Haven does not start each Codex.
- Codex runs a hook only after the user trusts it. It asks at its next start ("Hooks need review"), and again
  after each change of a script.
- After an error of the AI service, Codex runs no `Stop` hook.

The hooks can give the id of the conversation (`session_id`), so "Continue session" could use
`codex resume <id>`. The problem with the background program stays, so this is not in 0.9.0.

**Antigravity CLI** has no hook for a permission or a question, and a report through hooks would hide the program
status, which tells more. Its hooks give the id of the conversation (`conversationId`), so "Continue session" could
use `agy --conversation <id>`. That needs a report that gives only the id, so this is not in 0.9.0.

## The adapter for Codex

`Adapters/codex` is a marketplace with one plugin, as for Claude Code. The plugin has only the MCP server. Its
commands work without a login:

- Add: `codex plugin marketplace add {extension}` and `codex plugin add {haven}@{haven}`
- Check: `codex plugin list --marketplace {haven} --json`, with `"pluginId": "{haven}@{haven}"` and `"enabled": true`.
  With an account and without the name of the marketplace, Codex first asks the servers of OpenAI, which can take a
  minute. A Codex that does not know this option gives no answer.
- Remove: `codex plugin remove {haven}@{haven}` and `codex plugin marketplace remove {haven}`
- Update: `codex plugin add {haven}@{haven}`

Codex copies the plugin to `~/.codex/plugins/cache/<marketplace>/<plugin>/<version>`. So a new version of Haven's
copy does not reach it. That is why `adapter.json` can have `update`. The Haven app runs it one time after its copy
changed, and only while the plugin is on. When the command fails, the app tries it again at its next start. An empty
file `.codex.old-version` next to the copy keeps that.

Codex starts one MCP server for each conversation, in the right folder and without `HAVEN_SESSION`. So a new session
that Codex starts goes into the project of that folder, and never next to a wrong session.

## The adapter for Antigravity CLI

`Adapters/antigravity-cli` is a plugin with only `plugin.json` and `mcp_config.json`. Its commands work without a login,
and each one can run two times:

- Add: `agy plugin install {extension}` and `agy plugin enable {haven}`
- Check: `agy plugin list --json`, with `"name": "{haven}"` and `"enabled": true`
- Remove: `agy plugin uninstall {haven}`
- Update: `agy plugin install {extension}`. A plugin that the user turned off stays off.

Antigravity CLI copies the plugin to `~/.gemini/config/plugins/<plugin>`, so it needs the update command, as Codex.

It starts one MCP server for each session, with the right `HAVEN_SESSION`, also with six sessions at once. The server
runs in the folder of the plugin and not in the folder of the project. A new session goes next to the session that asks
for it, so that folder does not matter.

## A new session and the templates

- Haven offers a tool in "New session" and in the templates while its switch is on. The daemon looks each second if
  the folder `Adapters/<id>` is in the support folder of Haven. It refuses a tool that is off.
- The apps show the tools in the order of `place` in `adapter.json`: Claude Code, Codex, Antigravity CLI. The next tools
  are in `opencode-and-grok-build-design.md`.
- The wire has new optional fields: `TemplateList.tools`, `Template.tool`, `StartSession.tool` and
  `SessionSummary.toolName`. `SessionProgram` has no new value: such a session has the value `other`. So an older app
  still reads each message.
- The prompt goes in as an argument: `codex -- <prompt>` and `agy --prompt-interactive=<prompt>`
  (`prompt` in `adapter.json`). So a prompt that starts with "-" is no option.
- Haven never types the prompt of these tools, also not in a shell that it does not know, such as nu. That shell
  starts `/bin/sh` for the line. The reason: the two first ask if the user trusts the folder, and the Enter key after a
  typed prompt would answer that.
- Codex runs a prompt that starts with "!" as a command of the shell, with no question. A prompt can come from a
  ticket or an issue of somebody else. So Haven puts a space before such a prompt, for each tool, and Codex then takes
  it as a prompt (tested, also with Antigravity CLI).
- A slash command as the prompt is plain text for Codex (tested with six prompts). Claude Code runs it, and templates
  use that.
- Antigravity CLI 1.6.5 runs some slash commands in its first prompt: `/goal`, also in the middle of the text, and a
  skill of the user at the start of the text. `/help`, `/quit` and `/plan` were plain text. A space before the slash and
  the option `--disable-slash-commands` do not stop it. With an invisible character (U+200B) directly before the slash,
  nothing runs (20 of 20 tests), and Antigravity CLI sends the text to the AI without that character. So Haven puts it
  before each slash that starts a word: `runs_slash_commands` in `adapter.json` has the value `everywhere`.
- `haven start --tool codex` and the MCP tool `start_session` with `program` start the same tools.

## The test bench

The tests used a fake AI service on the same Mac, which is not in this repository. It knows the Responses API of
OpenAI, generateContent of Google and the Messages API of Anthropic. The prompt decides the answer: "MOCK hello",
"MOCK slow", "MOCK run it" (a command that needs a permission), "MOCK ask me" (a question) and "MOCK
error 401". To send the requests of a tool to such a service, Codex needs `model_provider` in its
`config.toml`, Antigravity CLI needs `"modelProvider": "gemini"` in `~/.gemini/antigravity-cli/settings.json` with
`GEMINI_API_KEY` and `GOOGLE_GEMINI_BASE_URL`, and Claude Code needs `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`
and `CLAUDE_CONFIG_DIR`. Haven passes no such variable to a session, so they go into `.zshenv` of the test home.
**Stop the background program of Codex after a test.**

## Not tested

- Each tool with a real login.
- `kind=question` and `kind=auth` of Codex, and `kind=auth` of Antigravity CLI.
- The prompt in fish.
