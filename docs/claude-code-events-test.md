# Test of what Claude Code reports

This is the result of step 2 of phase 3. The question: can Haven get the state of a Claude Code session from Claude Code itself, without a read of the screen?

The answer is yes. The hooks of Claude Code report each change that the six session states need.

## How the test ran

- Date: 2026-12-12. Claude Code 2.1.346, with the model Haiku.
- Each test session ran in Haven Dev, started with the `haven` tool.
- A test folder had a hook for 20 events of Claude Code. The hook wrote its input and the variable `HAVEN_SESSION` to a file.
- Claude Code started with `--setting-sources project,local`. So the settings of the user did not load and did not change.
- A script typed the prompts and the answers through `haven attach`. It kept the raw output of the session, to look for terminal sequences.

## What each hook gets

Each event has the id of the conversation (`session_id`), the place of the file of the conversation (`transcript_path`), the folder (`cwd`) and the name of the event. The hook runs as a child of Claude Code. So it has the variable `HAVEN_SESSION` of the keeper, and Haven knows which session the event is about.

## The events of each situation

| Situation | Events, in order | State for Haven |
| --- | --- | --- |
| Claude Code starts | `SessionStart` with `source: startup` | A Claude Code session that waits for a prompt |
| The user sends a prompt | `UserPromptSubmit` | Working |
| Claude Code uses a tool that needs no permission | `PreToolUse`, `PostToolUse` | Working |
| Claude Code asks permission for a tool | `PreToolUse`, `PermissionRequest` at once, `Notification` with `permission_prompt` 6 seconds later | Input required |
| Claude Code asks a question with choices | `PreToolUse` and `PermissionRequest` for the tool `AskUserQuestion`, `Notification` 6 seconds later | Input required |
| Claude Code asks approval for a plan | `PreToolUse` and `PermissionRequest` for the tool `ExitPlanMode`, `Notification` 6 seconds later | Input required |
| The user answers yes | `PostToolUse` | Working |
| The user cancels a question with Esc | `Interrupt` with `reason: permission_denied` | Done |
| The user answers "No" to a permission question | No event. Claude Code waits for the next prompt | Input required stays until the next prompt |
| Claude Code ends its answer | `Stop` | Done |
| The user stops an answer with Esc | `Interrupt` with `reason: stop` | Done |
| Nobody typed for 60 seconds after an answer | `Notification` with `idle_prompt` | No change |
| `/clear` | `SessionEnd` with `reason: clear`, then `SessionStart` with `source: clear` and a new id | A new conversation in the same session |
| `/compact` | `PreCompact`, `SessionStart` with `source: compact` and the same id, `PostCompact` | No change |
| `/exit` | `SessionEnd` with `reason: prompt_input_exit` | Claude Code is gone |
| Haven ends the session | `SessionEnd` with `reason: other` | Claude Code is gone |
| `claude --resume <id>` | `SessionStart` with `source: resume` and the id of the old conversation | The old conversation continues |
| The user starts `claude` by hand in a terminal session | `SessionStart` with the `HAVEN_SESSION` of that terminal session | The terminal session shows as a Claude Code session |
| The user leaves that Claude Code | `SessionEnd` | The session shows as a terminal again |

## The six states

| State | Possible | From |
| --- | --- | --- |
| Working | Yes | `UserPromptSubmit`, and `PostToolUse` after an answer of the user |
| Input required | Yes | `PermissionRequest`. It comes at once for a permission, a question and a plan |
| Done | Yes | `Stop` and `Interrupt` |
| Ended with an error | Yes | The keeper, as in phase 1: the program stopped with an error |
| Ended | Yes | The keeper, as in phase 1 |
| Terminal | Yes | No Claude Code runs in the session: before `SessionStart` and after `SessionEnd` |

## The text for a "Needs you" card

`PermissionRequest` has the tool and its input. This gives a sentence without a read of the screen:

- A shell command has a description that Claude Code wrote, for example "Write current date into out.txt in working directory".
- A question has its own text, for example "Which color do you prefer, red or blue?".
- A plan has the text of the plan.

The `Notification` event has only a fixed text: "Claude needs your permission" or "Claude Code needs your approval for the plan".

## Continue a session

- Haven gets the id of the conversation with `SessionStart`. The id changes after `/clear`. It stays after `/compact`.
- `claude --resume <id>` opens the old conversation, and Haven gets `SessionStart` with `source: resume`.
- The documentation names `SessionEnd` with `reason: resume` for `/resume` inside Claude Code. The test did not run `/resume`.

## What the terminal shows without a hook

Claude Code also sends terminal sequences, because the session names Ghostty as its terminal. The keeper can see them with no hook on the Mac.

| Sequence | When | Meaning |
| --- | --- | --- |
| `OSC 9;4;3` | Claude Code starts to work | Working |
| `OSC 9;4;0` | Claude Code stops or waits | Not working |
| `OSC 777;notify;Claude Code;<text>` | 6 seconds after a question for the user | Input required, with the fixed text |

These sequences do not give the id of the conversation, the text of a question or the difference between "done" and "stopped by the user". The test found no sequence with the number 7501, which `docs/keeper-design.md` names.

## Limits

- An answer "No" to a permission question gives no event. The session then waits for the user, so "input required" is still true.
- A question of Claude Code itself gives no event. The test saw one: "Teach auto mode about your environment?".
- In the auto mode Claude Code asks few permission questions. A test session started in the auto mode.
- `Interrupt` needs Claude Code 2.1.335 or later.
- A change to the hooks in a settings file works in a session that already runs.

## Not tested

- A login that expired. The documentation names the event `StopFailure` with `error: authentication_failed`. It also names `rate_limit`, `billing_error` and `server_error`.
- `/resume` inside Claude Code.
- A question of an MCP server. The documentation names `Notification` with `elicitation_dialog`.
- A session with subagents or with a task in the background.
- A crash of Claude Code. The keeper sees the end of the program, as in phase 1.
- The time that a hook adds to each action of Claude Code.
- If the keeper gets the three terminal sequences from the terminal library.

## The files of the test

The events, the hook, the settings and the raw output are in `designs/checks-2026-12-12-claude-events`, which git ignores.
