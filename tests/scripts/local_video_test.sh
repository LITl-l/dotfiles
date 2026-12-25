#!/usr/bin/env bash
# Drives scripts/local-video with a stubbed GPU, llama-server and engine.
set -uo pipefail

bin=${1:?usage: local_video_test.sh PATH_TO_LOCAL_VIDEO}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

ok() { printf 'local-video-selftest: ok %s\n' "$1"; }
bad() {
  printf 'local-video-selftest: FAIL %s\n' "$1"
  fails=$((fails + 1))
}
check() { # check NAME CONDITION...
  local name=$1
  shift
  if "$@"; then ok "$name"; else bad "$name"; fi
}
has() { grep -qF -- "$2" <<<"$1"; }
lacks() { ! has "$1" "$2"; }

mkdir -p "$tmp/fake" "$tmp/state"
export TMP_STATE=$tmp/state PATH="$tmp/fake:$PATH" GPU_LIBS=$tmp/fake MEMINFO=$tmp/meminfo
export LOCAL_VIDEO_DATA=$tmp/data LOCAL_VIDEO_CLIPS=$tmp/clips SD_CLI=$tmp/fake/sd-cli
echo 'MemAvailable: 16000000 kB' >"$MEMINFO"

# llama-server: $TMP_STATE/llama holds the status of its one model, busy marks a
# running answer. The model holds the VRAM until it is unloaded.
cat >"$tmp/fake/curl" <<'STUB'
#!/usr/bin/env bash
status=$(cat "$TMP_STATE/llama")
echo "$*" >>"$TMP_STATE/curl.log"
case "$*" in
  */models/unload*) echo unloaded >"$TMP_STATE/llama" ;;
  */slots*) if [[ -e $TMP_STATE/busy ]]; then echo '[{"is_processing":true}]'; else echo '[{"is_processing":false}]'; fi ;;
  */models*) printf '{"data":[{"id":"glimmer","status":{"value":"%s"}},{"id":"other","status":{"value":"unloaded"}}]}' "$status" ;;
esac
STUB
cat >"$tmp/fake/nvidia-smi" <<'STUB'
#!/usr/bin/env bash
if [[ -e $TMP_STATE/game ]]; then echo 9000
elif [[ $(cat "$TMP_STATE/llama") == loaded ]]; then echo 12500
else echo 700; fi
STUB
cat >"$tmp/fake/systemd-run" <<'STUB'
#!/usr/bin/env bash
while [[ $1 != setpriv ]]; do shift; done
exec "$@"
STUB
printf '#!/usr/bin/env bash\n' >"$tmp/fake/systemctl"
cat >"$tmp/fake/sd-cli" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$TMP_STATE/engine.args"
echo $$ >"$TMP_STATE/engine.pid"
printf '  |=>   | 8/8 -  21.00MB/s\r'
printf '  |==>  | 1/8 -  1.03s/it - ETA 00:07\r  |===> | 2/8 -  1.01s/it - ETA 00:06\r'
[[ -e $TMP_STATE/slow ]] && exec sleep 60
[[ -e $TMP_STATE/broken ]] && exit 3
sleep 2.5
exec ffmpeg -v error -y -f lavfi -i testsrc=s=64x64:r=24:d=0.5 -f lavfi -i sine=d=0.5 "${@: -1}"
STUB
# A Nix build has no /usr/bin/env.
sed -i "1s|.*|#!$(command -v bash)|" "$tmp"/fake/*
chmod +x "$tmp"/fake/*

reset() { rm -f "$tmp"/state/*; echo "${1:-loaded}" >"$tmp/state/llama"; }
run() { "$bin" make "$@" 2>&1; }
record() { jq -r "$2" "$tmp/clips/$(basename "$1" .mp4).json"; }

# --- models
reset
out=$(run --scene 'A cat')
check "without the models it names the fetch command" has "$out" "local-video fetch"
check "and leaves llama-server alone" test "$(cat "$tmp/state/llama")" = loaded

mkdir -p "$tmp/wrong" "$tmp/data/models"
echo wrong >"$tmp/wrong/minimax_h3_audio_vae_fp32.safetensors"
"$bin" fetch "$tmp/wrong" >/dev/null 2>&1
check "a file with another checksum is not taken over" test ! -e "$tmp/data/models/minimax_h3_audio_vae_fp32.safetensors"

# The real files are 31 GB: list them as verified.
while read -r sha _ _ path; do
  echo x >"$tmp/data/models/${path##*/}"
  echo "$sha  ${path##*/}" >>"$tmp/data/models/SHA256SUMS"
done < <(sed -n '/^DIT=/,/^LORA=/p; /^FILES=/,/"$/p' "$bin" >"$tmp/files.sh"; bash -c '. "$1"; echo "$FILES"' _ "$tmp/files.sh")

# --- a clip, and changes to it
reset
first=$(run --scene 'A cat <lora:evil:1> sits' --say 'おはよう' --voice 'The old man' --seed 7)
check "a clip is made" test -s "$first"
streams=$(ffprobe -v error -show_entries stream=codec_name:format_tags=comment -of csv=p=0 "$first")
check "as H.264" has "$streams" h264
check "with AAC" has "$streams" aac
check "marked as AI-generated" has "$streams" AI-generated
check "llama-server's model was unloaded" test "$(cat "$tmp/state/llama")" = unloaded
args=$(cat "$tmp/state/engine.args")
check "speech is marked as Japanese" has "$args" "The old man (S1) says: <d>[Japanese] おはよう</d>"
check "a request cannot load a LoRA" lacks "$args" "<lora:evil"
check "a full clip by default" test "$(record "$first" '"\(.width)x\(.height)"')" = 1280x704

sleep 1 # clip ids have a resolution of one second
second=$(run --from "$(basename "$first" .mp4)" --scene 'A cat at dusk.' --draft)
check "a change takes the new scene" test "$(record "$second" .scene)" = "A cat at dusk."
check "and keeps seed and speech" test "$(record "$second" '"\(.seed) \(.speech[0].text)"')" = "7 おはよう"
check "and takes the draft size" test "$(record "$second" .width)" = 704
check "and names its source" test "$(record "$second" .source)" = "$(basename "$first" .mp4)"

sleep 1
events=$(echo '{"from":"last","speech":[],"music":null}' | "$bin" make --json 2>&1)
check "JSON mode reports steps" has "$events" '"step":2,"steps":8'
clip=$(tail -n 1 <<<"$events")
check "an omitted quality is kept" test "$(jq -r .clip.quality <<<"$clip")" = draft
check "speech can be removed" lacks "$(jq -r .clip.prompt <<<"$clip")" "<d>"

# --- the look
settings() { "$bin" make --json 2>&1 | tail -n 1; }
look() { # look REQUEST JQ
  sleep 1
  echo "$1" | settings | jq -r ".clip | $2"
}
prompt=$(look '{"scene":"Cinematic photorealistic shot of a harbour at sunset in the rain. A fisherman waves."}' .prompt)
check "live action is described as plain footage" has "$prompt" "documentary footage"
check "with the skin of a person" has "$prompt" "Skin is"
check "without the shine that the model adds" lacks "${prompt,,}" cinematic
check "but with the light and weather asked for" has "$prompt" "at sunset in the rain"
prompt=$(look '{"scene":"An empty street at noon with no people. A bus passes."}' .prompt)
check "without people there is no word about skin" lacks "$prompt" "Skin is"
anime='{"scene":"2D anime style. A girl rides a bicycle.","look":"natural"}'
check "a drawn style is never documentary footage" test "$(look "$anime" '"\(.look) \(.prompt | test("documentary"))"')" = "none false"
film=$(look '{"scene":"A man on a platform.","look":"cinematic"}' '"\(.id) \(.prompt)"')
check "a film look can be asked for" has "$film" "cinematic film footage"
check "and is kept by a change" test "$(look "{\"from\":\"${film%% *}\",\"scene\":\"A man at dawn.\"}" .look)" = cinematic
check "an unknown look is an error" has "$(run --scene x --look shiny)" "look must be"
sleep 1
old=$(basename "$(run --scene 'Cinematic harbour.' --look none)" .mp4)
jq 'del(.look) | .model = "an older LoRA"' "$tmp/clips/$old.json" >"$tmp/old.json" && mv "$tmp/old.json" "$tmp/clips/$old.json"
check "a clip from before the look keeps its prompt" \
  test "$(look "{\"from\":\"$old\"}" .prompt)" = "$(jq -r .prompt "$tmp/clips/$old.json")"
same='"\(.scene) \(.seed) \(.width)"'
check "and its scene, seed and size" \
  test "$(look "{\"from\":\"$old\"}" "$same")" = "$(jq -r "$same" "$tmp/clips/$old.json")"
check "but is made with the present LoRA" has "$(look "{\"from\":\"$old\"}" .model)" "v1.1 768p"
args=$(cat "$tmp/state/engine.args")
check "which the engine loads" has "$args" "<lora:minimax_h3_fl2v_turbo_8step_v1.1_768p_comfyui_bf16:1>"
check "with the shift it was trained with" has "$args" "1.000000,0.976744,"

# --- a full clip of a draft
sleep 1
draft=$(basename "$(run --scene 'A cat walks.' --say 'Hi' --draft)" .mp4)
images() { grep -cxF -- -i "$tmp/state/engine.args"; }
check "a draft starts from no picture" test "$(images)" = 0
full=$(look "{\"from\":\"$draft\",\"quality\":\"full\"}" '"\(.id) \(.first_frame) \(.width)"')
check "its full clip starts from its first frame" test "${full#* } $(images)" = "$draft 1280 1"
check "also with other words" test "$(look "{\"from\":\"$draft\",\"quality\":\"full\",\"speech\":[]}" .first_frame)" = "$draft"
check "and when the full clip gets other words" test "$(look "{\"from\":\"${full%% *}\",\"speech\":[]}" .first_frame)" = "$draft"
for change in '"scene":"A dog walks."' '"look":"cinematic"' '"seed":5' '"width":704,"height":1280'; do
  check "but not with another ${change%%:*}" test \
    "$(look "{\"from\":\"$draft\",\"quality\":\"full\",$change}" .first_frame) $(images)" = "null 0"
done
rm "$tmp/clips/$draft.mp4"
check "a draft without its video is reported, and made anew" has \
  "$(look "{\"from\":\"$draft\",\"quality\":\"full\"}" '"\(.first_frame) \(.note)"') $(images)" "null The video file of draft $draft is missing"

check "an unknown clip is an error" has "$(run --from nope --scene x)" 'no earlier clip "nope"'
check "a missing scene is an error" has "$(run --draft)" "scene is missing"
check "errors are JSON in JSON mode" test "$(echo '{}' | "$bin" make --json | jq -r .error)" = "scene is missing"

# --- sharing the GPU
count=$(find "$tmp/clips" -name '*.mp4' | wc -l)
reset
touch "$tmp/state/busy"
out=$(run --scene 'A cat')
check "a running answer is reported" has "$out" "answering another program"
check "and not cut off" lacks "$(cat "$tmp/state/curl.log")" /unload
reset loading
check "a loading model is left alone" has "$(run --scene 'A cat')" "loading for another program"
reset sleeping
touch "$tmp/state/broken"
run --scene 'A cat' >/dev/null
check "a sleeping model is not woken" lacks "$(cat "$tmp/state/curl.log")" /slots
reset unloaded
touch "$tmp/state/game"
check "a game on the GPU is reported" has "$(VRAM_WAIT_S=1 run --scene 'A cat')" "another program uses 9000 MB"
reset
touch "$tmp/state/broken"
check "an engine failure is reported" has "$(run --scene 'A cat')" "the engine failed (exit 3)"
echo 'MemAvailable: 2000000 kB' >"$MEMINFO"
check "too little memory is reported" has "$(run --scene 'A cat')" "memory is free"
echo 'MemAvailable: 16000000 kB' >"$MEMINFO"

wait_engine() {
  for _ in $(seq 100); do
    [[ -s $tmp/state/engine.pid ]] && return
    sleep 0.1
  done
}
gone() {
  for _ in $(seq 50); do
    kill -0 "$1" 2>/dev/null || return 0
    sleep 0.1
  done
  return 1
}

reset
touch "$tmp/state/slow"
"$bin" make --scene 'A cat' >/dev/null 2>&1 &
job=$!
wait_engine
check "a second clip has to wait" has "$(run --scene 'A cat')" "one at a time"
kill -TERM "$job"
wait "$job"
check "cancelling stops the engine" gone "$(cat "$tmp/state/engine.pid")"

reset
touch "$tmp/state/slow"
"$bin" make --scene 'A cat' >/dev/null 2>&1 &
job=$!
wait_engine
kill -KILL "$job"
wait "$job" 2>/dev/null
check "killing the command stops the engine too" gone "$(cat "$tmp/state/engine.pid")"
sleep 1 # its last child holds the lock until then

reset
touch "$tmp/state/slow"
echo '{"scene":"A cat"}' | "$bin" make --json | head -n 1 >/dev/null
check "a run ends when pi is gone" gone "$(cat "$tmp/state/engine.pid")"
sleep 1

reset
touch "$tmp/state/slow"
"$bin" make --scene 'A cat' >"$tmp/out" 2>&1 &
job=$!
wait_engine
echo loading >"$tmp/state/llama"
wait "$job"
check "a run gives way to another user of llama-server" has "$(cat "$tmp/out")" "started using the local model"
check "failed runs leave no clip" test "$(find "$tmp/clips" -name '*.mp4' | wc -l)" = "$count"
check "and no work directory" test -z "$(find "$tmp/data" -name 'run.*' ! -newer "$tmp/state/llama")"

((fails == 0)) || exit 1
