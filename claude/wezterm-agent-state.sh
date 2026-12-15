#!/usr/bin/env bash
# Claude Code hook: turns hook events into OSC 9;4 progress so WezTerm
# (wezterm/agents.lua) can show each interactive agent's state on its tab.
#
# Synchronous on purpose: Claude Code drops `terminalSequence` from async hooks.
# Background (fleet) sessions stay invisible -- `claude agents --json` is the
# only source that says which sessions are background, so its `kind` is cached
# per session and nothing is emitted or recorded unless it is `interactive`.
#
# No toast is emitted here for normal events: the user asked for a toast only
# when their input is needed, and wezterm/agents.lua raises that one on the
# transition into waiting. The single exception is a once-per-session toast
# when this hook itself fails, which would otherwise go unnoticed.
#
# Test seams: WEZTERM_AGENTS_STATE_DIR, WEZTERM_AGENTS_CLAUDE.
set -u

STATE_DIR=${WEZTERM_AGENTS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/wezterm-agents}
CLAUDE_BIN=${WEZTERM_AGENTS_CLAUDE:-claude}
EVENTS=$STATE_DIR/events.jsonl
SESS=$STATE_DIR/sessions
MAX_EVENTS_BYTES=1048576
MAX_TRIES=3

ESC=$'\e'
BEL=$'\a'

# Decided by the phase 2 spike (decision.env, 2026-12-15): every event reached
# the terminal through terminalSequence, so the pts direct-write route was
# never needed and is not implemented. PostToolUseFailure was not part of the
# spike; it is the failure twin of PostToolUse and is given the same route.
route_for() {
  case "$1" in
    UserPromptSubmit | PreToolUse | PostToolUse | PostToolUseFailure | PermissionRequest | Notification | Stop | StopFailure | SessionEnd) echo seq ;;
    *) echo none ;;
  esac
}

print_routes() {
  local e out='{}'
  for e in UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure PermissionRequest Notification Stop StopFailure SessionEnd; do
    out=$(jq -c --arg e "$e" --arg r "$(route_for "$e")" '. + {($e): $r}' <<<"$out")
  done
  printf '%s\n' "$out"
}

sid=''
event=''
cwd=''
seq=''

append_line() { # event state error
  local line size
  mkdir -p "$STATE_DIR" 2>/dev/null || return 1
  if [ -f "$EVENTS" ]; then
    size=$(wc -c < "$EVENTS" 2>/dev/null || echo 0)
    if [ "$size" -gt "$MAX_EVENTS_BYTES" ]; then
      mv -f "$EVENTS" "$EVENTS.1" 2>/dev/null || return 1
    fi
  fi
  line=$(jq -nc \
    --arg sid "$sid" --arg pane "${WEZTERM_PANE:-}" --arg cwd "$cwd" \
    --arg event "$1" --arg state "$2" --arg error "$3" '
    def nul: if . == "" then null else . end;
    { ts: (now | todate),
      session_id: ($sid | nul),
      pane_id: ($pane | tonumber? // null),
      cwd: ($cwd | nul),
      event: ($event | nul),
      state: ($state | nul) }
    + (if $error == "" then {} else {error: $error} end)') || return 1
  printf '%s\n' "$line" >> "$EVENTS" 2>/dev/null
}

# Once per session, keyed by a marker in the state dir, or in TMPDIR when the
# state dir is the thing that is broken. With no session to key on, or no
# writable place for the marker, it stays silent rather than toast on every event.
error_toast() {
  local marker msg
  [ -n "$sid" ] || return 0
  for marker in "$SESS/$sid.errtoast" "${TMPDIR:-/tmp}/wezterm-agent-state.$sid.errtoast"; do
    [ -e "$marker" ] && return 0
    if mkdir -p "${marker%/*}" 2>/dev/null && : > "$marker" 2>/dev/null; then
      msg="wezterm-agent-state: $1"
      msg=${msg//[[:cntrl:]]/}
      seq+="${ESC}]9;${msg:0:120}${BEL}"
      return 0
    fi
  done
}

internal_error() { # summary
  append_line "$event" '' "hook: $1" || true
  error_toast "$1"
}

flush() {
  [ -n "$seq" ] && jq -nc --arg seq "$seq" '{terminalSequence: $seq}'
  return 0
}

read_file() {
  local v=''
  [ -f "$1" ] && v=$(cat "$1" 2>/dev/null)
  printf '%s' "$v"
}

# Sets `kind` to the cached or newly learned kind; leaves it empty while unknown.
# Not run in $(...): internal_error appends to `seq`, which a subshell would drop.
kind=''
resolve_kind() {
  local tries agents found agents_ok
  kind=$(read_file "$SESS/$sid.kind")
  [ -n "$kind" ] && return
  [ "$event" = SessionEnd ] && return # its 1.5 s budget leaves no room for a lookup

  if agents=$(timeout 2 "$CLAUDE_BIN" agents --json 2>/dev/null) \
    && found=$(jq -r --arg s "$sid" 'first(.[]? | select(.sessionId == $s) | .kind) // empty' <<<"$agents" 2>/dev/null); then
    if [ -n "$found" ]; then
      kind=$found
      if ! { mkdir -p "$SESS" 2>/dev/null && printf '%s\n' "$kind" > "$SESS/$sid.kind" 2>/dev/null; }; then
        internal_error "cannot write state dir"
      fi
      return
    fi
    agents_ok=1
  else
    agents_ok=0
  fi

  # A session may be missing from the listing for a moment after it starts;
  # only a repeated miss means it will never be listed (`claude -p`).
  tries=$(read_file "$SESS/$sid.tries")
  case "$tries" in '' | *[!0-9]*) tries=0 ;; esac
  tries=$((tries + 1))
  if ! { mkdir -p "$SESS" 2>/dev/null && printf '%s\n' "$tries" > "$SESS/$sid.tries" 2>/dev/null; }; then
    internal_error "cannot write state dir"
  fi
  [ "$agents_ok" -eq 1 ] || internal_error "claude agents failed"
  if [ "$tries" -ge "$MAX_TRIES" ]; then
    kind=unlisted
    printf '%s\n' "$kind" > "$SESS/$sid.kind" 2>/dev/null
    append_line "$event" '' "session not listed by claude agents; display disabled" || true
  fi
}

main() {
  local input state='' err='' code='' prev ntype

  if [ "${1:-}" = --routes ]; then
    print_routes
    return
  fi

  input=$(cat)
  if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$input"; then
    internal_error "invalid stdin"
    return
  fi
  sid=$(jq -r '.session_id // "" | tostring' <<<"$input")
  event=$(jq -r '.hook_event_name // "" | tostring' <<<"$input")
  cwd=$(jq -r '.cwd // "" | tostring' <<<"$input")
  case "$sid" in
    '' | *[!A-Za-z0-9._-]* | . | ..)
      sid=''
      internal_error "invalid session_id"
      return
      ;;
  esac

  case "$event" in
    # PostToolUseFailure too: an approved tool that fails must not leave the pane on waiting.
    UserPromptSubmit | PreToolUse | PostToolUse | PostToolUseFailure) state=working code='3' ;;
    PermissionRequest) state=waiting code='2' ;;
    Notification)
      ntype=$(jq -r '.notification_type // "" | tostring' <<<"$input")
      case "$ntype" in
        permission_prompt | elicitation_dialog) state=waiting code='2' ;;
        # idle_prompt arrives ~60 s after done; it must not turn done into waiting.
        *) return ;;
      esac
      ;;
    Stop) state='done' code='1;100' ;;
    StopFailure)
      state='done' code='1;100'
      err=$(jq -r '.error // "unknown" | if type == "string" then . else tojson end' <<<"$input")
      ;;
    SessionEnd) state=cleared code='0' ;;
    SessionStart) ;;
    *) return ;;
  esac

  resolve_kind
  [ "$kind" = interactive ] || return
  [ -n "$state" ] || return

  [ "$(route_for "$event")" = seq ] && seq+="${ESC}]9;4;${code}${BEL}"

  prev=$(read_file "$SESS/$sid.state")
  if [ "$state" != "$prev" ] || [ -n "$err" ]; then
    append_line "$event" "$state" "$err" || internal_error "cannot write events file"
  fi
  if [ "$state" = cleared ]; then
    rm -f "$SESS/$sid".* 2>/dev/null
  else
    printf '%s\n' "$state" > "$SESS/$sid.state" 2>/dev/null
  fi
}

main "$@"
flush
exit 0
