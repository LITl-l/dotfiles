#!/bin/bash
# PreToolUse hook (matcher: Bash): DENY a command whose exit status a pipe has
# already thrown away.
#
# `cmd | tail; echo $?` reads tail's status: it once hid a failed `home-manager switch`
# for 24 days. Fish's lowercase `$pipestatus` is empty in bash, so it always "succeeds".
#
# Deny, not ask: a background worker cannot answer an ask. The reason text offers the
# one-line redirect shape, not a generated `Corrected command:` -- bash's braced
# pipeline-status array read itself prompts under acceptEdits, and rewriting a pipeline
# needs a log path and a choice of stage that cannot be made mechanically.
#
# Under-fires on purpose (a false deny blocks correct work): `&&`/`||` before `$?`, a `$?`
# in a later call or before the first pipe, and `$status`. Single-quoted spans are
# stripped; a `|` in double quotes still counts, so `grep -E "a|b" f; echo $?` over-fires
# -- use single quotes.

set -u

payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // ""' 2>/dev/null)
[ -z "$cmd" ] && exit 0

deny() {
  jq -n --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

# A newline separates commands exactly as `;` does, so collapsing it keeps a multi-line
# command on the same single-line predicate; single-quoted spans expand to nothing and
# are dropped; `||` is a separator, not a pipe.
norm=$(printf '%s' "$cmd" | tr '\n' ';' | sed "s/'[^']*'//g" | sed 's/||/ /g')

# fish syntax in bash. Unambiguous: bash spells its own pipeline-status array in
# capitals, so a lowercase $pipestatus is the empty string here, every time.
if printf '%s' "$norm" | grep -qE '\$[{]?pipestatus'; then
  deny "\$pipestatus is fish syntax. The Bash tool runs bash, not your login fish, and bash expands it to the empty string -- 21 commands in this corpus did exactly this and all reported success. Do not translate it into bash's braced array read of the pipeline status either: that shape itself raised a permission prompt under --permission-mode acceptEdits and stalled a background worker, even in a bare echo. Drop the pipe instead -- run '<cmd> > <logfile> 2>&1' as one line (the Bash tool itself reports a non-zero exit as an error; a second-line 'echo \$?' makes the command compound and prompts) -- and inspect <logfile> with grep or tail in a separate command."
fi

# `$?` read after a pipeline: that is the LAST stage's status.
if printf '%s' "$norm" | grep -qE '\|.*;.*\$\?'; then
  deny "\$? after a pipeline is the exit status of the LAST stage (tail/head/wc succeed on anything), not of the command you meant to check. This exact shape reported EXIT=0 while home-manager switch had failed its build, and the failure went unnoticed for 24 days. Do not reach for bash's braced array read of the pipeline status: that shape itself raised a permission prompt under --permission-mode acceptEdits and stalled a background worker, even in a bare echo. Drop the pipe instead -- run '<cmd> > <logfile> 2>&1' as one line (the Bash tool itself reports a non-zero exit as an error; a second-line 'echo \$?' makes the command compound and prompts) -- and inspect <logfile> with grep or tail in a separate command."
fi

# Default: silent, defer to the permission rules.
exit 0
