#!/bin/sh
# Tells Haven what Claude Code does in a session of Haven. Each hook of hooks/hooks.json runs this
# script with the name of its event. The event itself comes as JSON on the standard input.
#
# The script prints nothing, because Claude Code reads the output of some hooks. Outside a session
# of Haven it does nothing.

event=$1
# Haven writes its own name here when it copies the plugin. A Mac can have Haven and Haven Dev,
# each with its own copy. Each Haven takes only the reports of its own copy.
haven='{{haven}}'

# Claude Code can move a conversation to the background. One shared program starts each of these
# conversations, with the variables of the session that first needed it. So HAVEN_SESSION and
# HAVEN_TOOL can be those of a different session, or of no session. Only CLAUDE_JOB_DIR is right.
# The haven tool reads it too, and Haven knows which session the conversation came from.
job=${CLAUDE_JOB_DIR%/}
job=${job##*/}
place=$HAVEN_SESSION
if [ -n "$job" ]; then
    HAVEN_TOOL={{tool in a shell}}
    place=$job
fi

[ -n "$place" ] && [ -x "$HAVEN_TOOL" ] || exit 0

# Grok Build and the Cursor CLI also run the plugins of Claude Code. Their session is no session of
# Claude Code, and Grok Build tells its state through the terminal.
[ -z "$GROK_PLUGIN_ROOT$CURSOR_PLUGIN_ROOT" ] || exit 0

exec >/dev/null 2>&1
umask 077

# More than one question can wait for the user at the same time: Claude Code and each of its
# subagents can ask one. Claude Code tells when a question starts. It does not tell which question
# is on the screen. So this folder keeps one file for each question that waits, and what Claude
# Code itself did last. Each report gives the state that follows from the two.
state="${TMPDIR:-/tmp}/haven-claude-code/$haven.$place.$PPID"

input=

read_event() {
    [ -n "$input" ] || input=$(/bin/cat)
}

# One value of the event. plutil prints its error on the standard output, so a value that the
# event does not have gives an empty text.
value() {
    result=$(printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null) || result=
    printf '%s' "$result"
}

report() {
    if [ -n "$job" ]; then
        read_event
        conversation=$(value session_id)
        file=$(value transcript_path)
        # A conversation that moved gets a new id at once, and a file only with its first prompt.
        # Without that file, the user can still continue the conversation of before the move. After
        # /clear, the old conversation is gone for the user, as in a session.
        if [ -n "$conversation" ] && { [ -e "$file" ] || [ "$(value source)" = clear ]; }; then
            set -- "$@" --conversation "$conversation" --conversation-file "$file"
        fi
        # Claude Code removes this value after the first answer in the background. Haven keeps it.
        moved=$(/usr/bin/plutil -extract movedFromSessionId raw -o - "$CLAUDE_JOB_DIR/state.json" 2>/dev/null) || moved=
        [ -n "$moved" ] && set -- "$@" --moved-from "$moved"
    fi
    exec "$HAVEN_TOOL" report "$@" --tool claude-code --process "$PPID" --haven "$haven" </dev/null
}

# The agent that an event is about: the id of a subagent, or "main" for Claude Code itself.
agent() {
    name=$(value agent_id)
    case $name in
    '' | *[!A-Za-z0-9_-]*) name=main ;;
    esac
    printf '%s' "$name"
}

questions_wait() {
    for question in "$state"/q.*; do
        [ -e "$question" ] && return 0
    done
    return 1
}

# The number in the name keeps the questions in the order in which they came. Each number has six
# digits, so the order of the names is the order of the numbers.
add_question() {
    [ -d "$state" ] || /bin/mkdir -p "$state"
    number=100000
    for question in "$state"/q.*; do
        [ -e "$question" ] || break
        number=${question##*/q.}
        number=${number%%.*}
    done
    printf '%s\n' "$2" >"$state/q.$((number + 1)).$1"
}

# Removes the questions of an agent that got an answer. True when the agent had a question.
# Claude Code shows the questions in the order in which they came. So each question before an
# answered question has its answer too. Claude Code gives no event for some of those answers.
remove_answered_questions() {
    last=
    for question in "$state"/q.*."$1"; do
        [ -e "$question" ] && last=$question
    done
    [ -n "$last" ] || return 1

    last=${last##*/q.}
    last=${last%%.*}
    for question in "$state"/q.*; do
        [ -e "$question" ] || continue
        number=${question##*/q.}
        [ "${number%%.*}" -le "$last" ] && /bin/rm -f "$question"
    done
    return 0
}

# Removes the questions of an agent that is gone. True when the agent had a question. An agent
# can go while its question still waits behind a different question.
remove_questions_of() {
    removed=1
    for question in "$state"/q.*."$1"; do
        [ -e "$question" ] || continue
        /bin/rm -f "$question"
        removed=0
    done
    return $removed
}

remove_each_question() {
    for question in "$state"/q.*; do
        [ -e "$question" ] && /bin/rm -f "$question"
    done
}

# What Claude Code itself did last: working, done or failed. With failed, the second value is
# the reason for the user.
remember() {
    [ -d "$state" ] || /bin/mkdir -p "$state"
    printf '%s\n' "$1" >"$state/did"
    [ -z "$2" ] || printf '%s\n' "$2" >"$state/reason"
}

forget_everything() {
    [ -d "$state" ] && /bin/rm -rf "$state"
}

# Reports the state of the session: the oldest question that waits, or else what Claude Code did
# last.
tell() {
    for question in "$state"/q.*; do
        [ -e "$question" ] || break
        report needs-input --text "$(/bin/cat "$question")"
    done

    did=
    [ -r "$state/did" ] && IFS= read -r did <"$state/did"
    # A conversation can move during its work. It then gets no prompt in the background.
    [ -z "$job" ] || did=${did:-working}
    case $did in
    working | done) report "$did" ;;
    # The user must do something before Claude Code can continue.
    failed) report needs-input --text "$(/bin/cat "$state/reason")" ;;
    esac
    exit 0
}

# What Claude Code asks, for the card "Needs you" of Portal.
question_text() {
    tool=$(value tool_name)
    case $tool in
    AskUserQuestion)
        value tool_input.questions.0.question
        ;;
    ExitPlanMode)
        printf '%s' 'Asks you to approve a plan.'
        ;;
    Bash)
        description=$(value tool_input.description)
        if [ -n "$description" ]; then
            printf 'Asks to run a command: %s' "$description"
        else
            printf 'Asks to run: %s' "$(value tool_input.command)"
        fi
        ;;
    Edit | MultiEdit | Write | NotebookEdit | Read)
        file=$(value tool_input.file_path)
        [ -n "$file" ] || file=$(value tool_input.notebook_path)
        case $tool in
        Read) printf 'Asks to read %s' "${file##*/}" ;;
        Write) printf 'Asks to write %s' "${file##*/}" ;;
        *) printf 'Asks to edit %s' "${file##*/}" ;;
        esac
        ;;
    # The MCP server of Haven itself, which this plugin adds.
    mcp__plugin_"$haven"_"$haven"__*)
        printf 'Asks to use Haven: %s' "$(printf '%s' "${tool##*__}" | /usr/bin/tr _ ' ')"
        ;;
    mcp__*__*)
        name=${tool#mcp__}
        server=${name%%__*}
        # The server of a plugin has the name of the plugin before its own name.
        case $server in
        plugin_*_*)
            server=${server#plugin_}
            server=${server#*_}
            ;;
        esac
        printf 'Asks to use %s from %s' "${name#*__}" "$server"
        ;;
    *)
        printf 'Asks to use %s' "$tool"
        ;;
    esac
}

# Why Claude Code stopped, when the AI service gave an error.
failure_text() {
    case $(value error) in
    rate_limit) printf '%s' 'Stopped at a usage limit.' ;;
    authentication_failed) printf '%s' "Stopped because the login didn't work." ;;
    cloud_credential_error) printf '%s' "Stopped because the cloud login didn't work." ;;
    billing_error) printf '%s' 'Stopped because of a billing problem.' ;;
    account_on_hold) printf '%s' 'Stopped because the account is on hold.' ;;
    model_not_found) printf '%s' "Stopped because the model isn't available." ;;
    max_output_tokens) printf '%s' 'Stopped because the answer got too long.' ;;
    server_error) printf '%s' 'Stopped because the AI service had a problem.' ;;
    *) printf '%s' 'Stopped because of an error.' ;;
    esac
}

case $event in
SessionStart)
    read_event
    # After /compact the conversation and its questions stay. What Claude Code did last always
    # stays: Claude Code that starts with a prompt can report that prompt before this start.
    [ "$(value source)" = compact ] || remove_each_question
    [ -z "$job" ] || report started
    conversation=$(value session_id)
    file=$(value transcript_path)
    set -- started
    [ -n "$conversation" ] && set -- "$@" --conversation "$conversation"
    [ -n "$conversation" ] && [ -n "$file" ] && set -- "$@" --conversation-file "$file"
    report "$@"
    ;;
UserPromptSubmit)
    remember working
    remove_answered_questions main
    # The user cannot type a prompt while a question is on the screen. So after a prompt of the
    # user, no question waits. Claude Code also starts a turn by itself when a subagent is done,
    # and a question of a different subagent can wait then.
    if questions_wait; then
        read_event
        case $(value prompt) in
        '<task-notification>'*) ;;
        *) remove_each_question ;;
        esac
    fi
    tell
    ;;
PermissionRequest)
    read_event
    add_question "$(agent)" "$(question_text)"
    tell
    ;;
Notification)
    # Claude Code sends this when a question waited for about 6 seconds. Some questions give no
    # other event, such as the network question of a command in the sandbox.
    questions_wait && exit 0
    read_event
    add_question "$(agent)" "$(value message)"
    tell
    ;;
PostToolBatch)
    # The tools of one step of an agent are done. So the question of that step has its answer.
    questions_wait || exit 0
    read_event
    who=$(agent)
    remove_answered_questions "$who" || exit 0
    # Claude Code itself continues with its work after the tools of a step.
    [ "$who" = main ] && remember working
    tell
    ;;
SubagentStop)
    questions_wait || exit 0
    read_event
    remove_questions_of "$(agent)" || exit 0
    tell
    ;;
Stop | Interrupt)
    remember done
    remove_answered_questions main
    tell
    ;;
StopFailure)
    read_event
    remove_answered_questions main
    remember failed "$(failure_text)"
    tell
    ;;
SessionEnd)
    read_event
    # After /clear and /resume, Claude Code continues with a different conversation.
    case $(value reason) in
    clear | resume) exit 0 ;;
    esac
    forget_everything
    report ended
    ;;
esac
