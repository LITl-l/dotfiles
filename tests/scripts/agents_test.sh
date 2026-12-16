#!/usr/bin/env bash
# Asserts scripts/agents against stubbed `claude` and `wezterm`, so every promise
# the CLI makes is checked inside the flake check without a live mux or session.
#   bash agents_test.sh <agents-script>
set -o nounset
set -o pipefail

script=${1:?usage: agents_test.sh <agents-script>}
BASH_BIN=$(command -v bash)
ROOT=${TMPDIR:-/tmp}/agents_test
US=$'\x1f'
count=0
name=
D=
rc=0
SETTLE=4
POLL=1

fail() {
  echo "agents_test: FAIL $name: $*"
  if [ -s "$D/stderr" ]; then sed 's/^/  stderr: /' "$D/stderr"; fi
  exit 1
}

ok() {
  echo "agents_test: ok $name"
  count=$((count + 1))
}

# setup <name>: a fresh case directory with stubs that read their answers from it.
setup() {
  name=$1
  D=$ROOT/$name
  mkdir -p "$D/bin" "$D/home" "$D/state"
  echo '[]' > "$D/agents.json"
  echo '[]' > "$D/list.json"
  cat > "$D/bin/claude" <<EOF
#!$BASH_BIN
[ "\${1:-} \${2:-}" = "agents --json" ] || exit 1
[ -e "$D/agents.fail" ] && exit 1
# Like the real CLI: a stopped background session is listed only with --all.
if [ "\${3:-}" = --all ]; then cat "$D/agents.json"; else jq 'map(select(.state != "stopped"))' "$D/agents.json"; fi
EOF
  cat > "$D/bin/wezterm" <<EOF
#!$BASH_BIN
( IFS=\$'\x1f'; printf '%s\n' "\$*" ) >> "$D/wezterm.argv"
case "\${1:-} \${2:-}" in
  "cli list") [ -e "$D/list.fail" ] && exit 1; cat "$D/list.json" ;;
  "cli spawn") echo 7 ;;
esac
EOF
  chmod +x "$D/bin/claude" "$D/bin/wezterm"
}

# ev <age_s> <sid> <state|null> [pane] [file]: one hook event line, ts <age_s> ago.
ev() {
  local ts now pane=${4:-null} f=${5:-$D/state/events.jsonl}
  now=$(date +%s)
  ts=$(date -u -d "@$((now - $1))" +%Y-%m-%dT%H:%M:%SZ)
  jq -nc --arg ts "$ts" --arg sid "$2" --arg st "$3" --argjson pane "$pane" \
    '{ts: $ts, session_id: $sid, pane_id: $pane, cwd: "/w/\($sid)", event: "Test",
      state: (if $st == "null" then null else $st end)}' >> "$f"
}

# invoke <cmd...>: run a command with only the seams in its environment; sets rc.
invoke() {
  rc=0
  env -i PATH="$PATH" HOME="$D/home" \
    WEZTERM_AGENTS_STATE_DIR="$D/state" \
    WEZTERM_AGENTS_CLAUDE="$D/bin/claude" \
    WEZTERM_AGENTS_WEZTERM="$D/bin/wezterm" \
    WEZTERM_AGENTS_SETTLE="$SETTLE" \
    WEZTERM_AGENTS_POLL="$POLL" \
    "$@" > "$D/stdout" 2> "$D/stderr" < "${STDIN:-/dev/null}" || rc=$?
}

# run [args...]: run the CLI; sets rc.
run() {
  invoke bash "$script" "$@"
}

# run_bg [args...]: run in the background; collect with collect_bg.
run_bg() {
  ( run "$@"; echo "$rc" > "$D/rc" ) &
  bg_pid=$!
}

# run_watch <secs> [args...]: run in the background under `timeout`, as a watcher
# only ends on a signal.
run_watch() {
  local secs=$1
  shift
  ( invoke timeout "$secs" bash "$script" "$@"; echo "$rc" > "$D/rc" ) &
  bg_pid=$!
}

collect_bg() {
  wait "$bg_pid"
  rc=$(cat "$D/rc")
}

want_rc() {
  [ "$rc" -eq "$1" ] || fail "exit $rc, wanted $1; stdout: $(cat -v "$D/stdout")"
}

# want_jq <filter>: the stdout, read as JSON, satisfies the filter.
want_jq() {
  jq -e "$1" "$D/stdout" > /dev/null 2>&1 || fail "stdout fails $1: $(cat -v "$D/stdout")"
}

want_stderr() {
  grep -q -- "$1" "$D/stderr" || fail "stderr lacks '$1': $(cat -v "$D/stderr")"
}

# want_argv <line-number> <arg>...: the wezterm stub's Nth call had exactly these args.
want_argv() {
  local n=$1 want got
  shift
  want=$(IFS=$US; printf '%s' "$*")
  got=$(sed -n "${n}p" "$D/wezterm.argv" 2>/dev/null)
  [ "$got" = "$want" ] || fail "wezterm call $n wanted $(cat -v <<<"$want"), got $(cat -v <<<"$got")"
}

# elapsed_us <start EPOCHREALTIME>: microseconds since then.
elapsed_us() {
  local now=${EPOCHREALTIME/./} start=${1/./}
  echo $((now - start))
}

ROW_KEYS='["cwd","kind","name","pane_id","session_id","state","title"]'

# ---------------------------------------------------------------- ls

join_input() {
  ev 5 s-int working 3
  ev 60 s-stale 'done'
  echo '[{"kind":"interactive","sessionId":"s-int","name":"i","cwd":"/w/s-int","status":"busy"},
         {"kind":"background","id":"b1","sessionId":"b1","name":"w1","state":"blocked"}]' > "$D/agents.json"
  echo '[{"pane_id":3,"tab_id":1,"window_id":0,"title":"T","cwd":"file://h/w"}]' > "$D/list.json"
}

setup ls-join
join_input
run ls --json
want_rc 0
want_jq "length == 2
  and (.[0] | keys) == $ROW_KEYS
  and .[0].session_id == \"b1\" and .[0].kind == \"background\"
  and .[0].state == \"waiting\" and .[0].pane_id == null and .[0].name == \"w1\"
  and .[1].session_id == \"s-int\" and .[1].state == \"working\"
  and .[1].pane_id == 3 and .[1].title == \"T\""
ok

setup ls-unsettled-done
ev 10 s1 working
ev 1 s1 'done'
echo '[{"kind":"interactive","sessionId":"s1","status":"idle"}]' > "$D/agents.json"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].state == "working"'
ok

setup ls-settled-done
ev 20 s1 working
ev 10 s1 'done'
echo '[{"kind":"interactive","sessionId":"s1","status":"idle"}]' > "$D/agents.json"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].state == "done"'
ok

setup ls-cleared
ev 10 s1 working
ev 5 s1 cleared
run ls --json
want_rc 0
want_jq '. == []'
ok

setup ls-agents-fail
ev 5 s1 working 2
touch "$D/agents.fail"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].session_id == "s1" and .[0].kind == "interactive"
  and .[0].state == "working" and .[0].cwd == "/w/s1"'
want_stderr 'claude agents failed'
ok

setup ls-wezterm-fail
join_input
touch "$D/list.fail"
run ls --json
want_rc 0
want_jq 'length == 2 and .[1].session_id == "s-int" and .[1].pane_id == 3 and .[1].title == null'
want_stderr 'wezterm'
ok

setup ls-rotated
ev 5 s1 working null "$D/state/events.jsonl.1"
echo '[{"kind":"interactive","sessionId":"s1","status":"idle"}]' > "$D/agents.json"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].state == "working"'
ok

setup ls-garbage-line
ev 10 s1 waiting 4
printf '{"ts":"2026\n\n' >> "$D/state/events.jsonl"
echo 'null' >> "$D/state/events.jsonl"
echo '[{"kind":"interactive","sessionId":"s1","status":"busy"}]' > "$D/agents.json"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].state == "waiting" and .[0].pane_id == 4'
ok

setup ls-int-status
echo '[{"kind":"interactive","sessionId":"s9","status":"busy"}]' > "$D/agents.json"
run ls --json
want_rc 0
want_jq 'length == 1 and .[0].state == "working"'
ok

setup ls-table
join_input
run ls
want_rc 0
[ "$(wc -l < "$D/stdout")" -eq 3 ] || fail "wanted 3 lines, got $(cat -v "$D/stdout")"
head -n 1 "$D/stdout" | grep -q '^STATE' || fail "header: $(head -n 1 "$D/stdout")"
grep -q 'waiting' "$D/stdout" || fail "no waiting row: $(cat "$D/stdout")"
ok

setup ls-empty
run ls
want_rc 0
[ "$(cat "$D/stdout")" = '(no sessions)' ] || fail "stdout: $(cat -v "$D/stdout")"
ok

setup usage
run bogus
want_rc 64
ok

# ---------------------------------------------------------------- wait
#
# Every wait carries a --timeout, so a regression fails the case instead of hanging
# the check.
SETTLE=1
POLL=0.2
S1_AGENT='[{"kind":"interactive","sessionId":"s1","status":"idle"}]'

setup wait-settled-done
ev 10 s1 'done'
echo "$S1_AGENT" > "$D/agents.json"
run wait --timeout 5 s1
want_rc 0
ok

# t0 is taken before the event is written, so the done certainly happened after it:
# returning less than SETTLE after t0 would mean the window was cut short.
setup wait-unsettled-then-done
echo "$S1_AGENT" > "$D/agents.json"
t0=$EPOCHREALTIME
ev 5 s1 working
ev 0 s1 'done'
run wait --timeout 5 s1
want_rc 0
[ "$(elapsed_us "$t0")" -ge 1000000 ] || fail "returned after $(elapsed_us "$t0") us, before the settle window"
ok

# SETTLE=2 leaves about 1.6 s between writing the working line and the done
# settling, so a slow builder does not turn this into a pass-by-accident 0; the
# timeout still lies past the moment the done would settle if work never resumed.
setup wait-stop-then-work
echo "$S1_AGENT" > "$D/agents.json"
ev 0 s1 'done'
SETTLE=2
run_bg wait --timeout 4 s1
sleep 0.4
ev 0 s1 working
collect_bg
SETTLE=1
want_rc 124
ok

setup wait-cleared
echo "$S1_AGENT" > "$D/agents.json"
ev 10 s1 working
ev 5 s1 cleared
run wait --timeout 5 s1
want_rc 0
ok

setup wait-pane
echo "$S1_AGENT" > "$D/agents.json"
echo '[{"pane_id":7,"title":"t"}]' > "$D/list.json"
ev 10 s1 'done' 7
run wait --timeout 5 7
want_rc 0
ok

setup wait-pane-gone
echo "$S1_AGENT" > "$D/agents.json"
ev 5 s1 working 7
run wait --timeout 5 7
want_rc 0
ok

# Pane ids are reused (a mux restart starts again at 0, a pane runs claude twice),
# so an older session's cleared on the same pane must not end a --new wait.
setup wait-new-pane-ignores-old-session
echo '[{"pane_id":3,"title":"t"}]' > "$D/list.json"
ev 20 old working 3
ev 10 old cleared 3
run wait --new --timeout 1 3
want_rc 124
ok

# A gone old session on a reused pane is not the pane's agent ending either.
setup wait-pane-old-session-not-in-agents
echo '[{"pane_id":3,"title":"t"}]' > "$D/list.json"
ev 10 old 'done' 3
run wait --new --timeout 1 3
want_rc 124
ok

setup wait-pane-before-first-event
echo '[{"pane_id":7,"title":"t"}]' > "$D/list.json"
run wait --timeout 1 7
want_rc 124
ok

setup wait-session-gone
ev 5 s1 working
run wait --timeout 5 s1
want_rc 0
ok

setup wait-agents-fail-not-gone
ev 5 s1 working
touch "$D/agents.fail"
run wait --timeout 1 s1
want_rc 124
ok

setup wait-bg-done
echo '[{"kind":"background","id":"b1","sessionId":"b1","state":"stopped"}]' > "$D/agents.json"
run wait --timeout 5 b1
want_rc 0
ok

setup wait-bg-working
echo '[{"kind":"background","id":"b1","sessionId":"b1","state":"working","status":"busy"}]' > "$D/agents.json"
run wait --timeout 1 b1
want_rc 124
ok

setup wait-new-ignores-old-done
echo "$S1_AGENT" > "$D/agents.json"
ev 10 s1 'done'
run wait --new --timeout 1 s1
want_rc 124
ok

setup wait-ambiguous
echo '[{"kind":"background","sessionId":"abcd1111-0000-0000-0000-000000000000","state":"working"},
       {"kind":"background","sessionId":"abcd2222-0000-0000-0000-000000000000","state":"working"}]' > "$D/agents.json"
t0=$EPOCHREALTIME
run wait --timeout 5 abcd
want_rc 2
[ "$(elapsed_us "$t0")" -lt 1000000 ] || fail "took $(elapsed_us "$t0") us to refuse"
want_stderr 'ambiguous target'
ok

setup wait-unknown
run wait --timeout 5 zzz
want_rc 2
ok

setup wait-bad-timeout
run wait --timeout soon s1
want_rc 64
ok

# ---------------------------------------------------------------- watch

# want_lines <jq-filter>: the stdout, slurped as a stream of JSON lines, satisfies it.
want_lines() {
  jq -e -s "$1" "$D/stdout" > /dev/null 2>&1 || fail "stdout fails $1: $(cat -v "$D/stdout")"
}

setup watch-filter
touch "$D/state/events.jsonl"
ev 0 s0 'done'
run_watch 4 watch --state 'done'
sleep 1.5
ev 0 s1 working
ev 0 s1 'done'
ev 0 s2 'done'
collect_bg
want_lines 'map(.session_id) == ["s1", "s2"]'
ok

# The event file does not exist yet: watch must create the directory and pick the
# file up when the hook first writes it.
setup watch-session-prefix
run_watch 4 watch --session s1
sleep 1.5
ev 0 s1x working
ev 0 s2 working
collect_bg
want_lines 'map(.session_id) == ["s1x"]'
ok

setup watch-garbage-line
touch "$D/state/events.jsonl"
run_watch 4 watch
sleep 1.5
printf '{"ts":"2026\n' >> "$D/state/events.jsonl"
ev 0 s1 waiting
collect_bg
want_lines 'map(.session_id) == ["s1"]'
ok

# ---------------------------------------------------------------- send / get / spawn

want_calls() {
  local n=0
  [ -f "$D/wezterm.argv" ] && n=$(wc -l < "$D/wezterm.argv")
  [ "$n" -eq "$1" ] || fail "wanted $1 wezterm call(s), got $n: $(cat -v "$D/wezterm.argv" 2>/dev/null)"
}

setup send-enter
run send 7 hello world
want_rc 0
want_calls 2
want_argv 1 cli send-text --pane-id 7 -- 'hello world'
want_argv 2 cli send-text --pane-id 7 --no-paste $'\r'
ok

setup send-no-enter
run send --no-enter 7 hello
want_rc 0
want_calls 1
want_argv 1 cli send-text --pane-id 7 -- hello
ok

setup send-stdin
echo hi > "$D/stdin"
STDIN=$D/stdin run send 7
want_rc 0
want_argv 1 cli send-text --pane-id 7 -- hi
ok

setup send-bad-pane
run send x hi
want_rc 64
[ ! -e "$D/wezterm.argv" ] || fail "wezterm was called: $(cat -v "$D/wezterm.argv")"
ok

setup get-lines
run get --lines 50 7
want_rc 0
want_argv 1 cli get-text --pane-id 7 --start-line -50
ok

setup spawn-default
run spawn --cwd /w
want_rc 0
want_argv 1 cli spawn --cwd /w -- claude
[ "$(cat "$D/stdout")" = 7 ] || fail "stdout: $(cat -v "$D/stdout")"
ok

setup spawn-prog
run spawn -- bash -l
want_rc 0
want_argv 1 cli spawn -- bash -l
ok

# A Claude Code session spawning a pane must not hand its own session identity on:
# the new claude would run as its child, unlisted and unsaved.
setup spawn-strips-claude-env
invoke env CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s9 KEEP_ME=1 bash "$script" spawn -- claude
want_rc 0
want_argv 1 cli spawn -- env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID -- claude
ok

setup spawn-default-strips-claude-env
invoke env CLAUDE_PID=42 bash "$script" spawn
want_rc 0
want_argv 1 cli spawn -- env -u CLAUDE_PID -- claude
ok

# ---------------------------------------------------------------- end

# Zero cases means the harness stopped running them, not that the CLI works.
if [ "$count" -eq 0 ]; then
  echo "agents_test: no cases ran"
  exit 1
fi
echo "agents_test: $count case(s) passed"
