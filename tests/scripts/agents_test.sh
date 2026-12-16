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
cat "$D/agents.json"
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

# run [args...]: run the CLI with only the seams set; sets rc.
run() {
  rc=0
  env -i PATH="$PATH" HOME="$D/home" \
    WEZTERM_AGENTS_STATE_DIR="$D/state" \
    WEZTERM_AGENTS_CLAUDE="$D/bin/claude" \
    WEZTERM_AGENTS_WEZTERM="$D/bin/wezterm" \
    WEZTERM_AGENTS_SETTLE="$SETTLE" \
    WEZTERM_AGENTS_POLL="$POLL" \
    bash "$script" "$@" > "$D/stdout" 2> "$D/stderr" < "${STDIN:-/dev/null}" || rc=$?
}

# run_bg [args...]: run in the background; collect with collect_bg.
run_bg() {
  ( run "$@"; echo "$rc" > "$D/rc" ) &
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

# ---------------------------------------------------------------- end

# Zero cases means the harness stopped running them, not that the CLI works.
if [ "$count" -eq 0 ]; then
  echo "agents_test: no cases ran"
  exit 1
fi
echo "agents_test: $count case(s) passed"
