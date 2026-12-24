#!/usr/bin/env bash
# PreToolUse hook (matchers: Bash; Edit|Write|NotebookEdit): the only gate on pushes and
# GitHub writes. It asks unless it can prove that the target repo is on the allowlist of
# the gh account that is active right now. claude/README.md ("Push allowlist") has the
# user's side of this.
#
# A hook and not permissions.ask, because an ask rule prompts even when a hook returns
# "allow", so it cannot have exceptions. SILENCE and not "allow" for a listed repo, because
# "allow" would approve every other command of the call too and skip auto mode's classifier.
#
# It knows the shapes that Claude's commands really have and asks about the rest: an
# unneeded prompt is cheap, a wrong silence is not. Count how often a shape occurs before
# adding it. It reads text, so a script that pushes is invisible to it.
#
# Silence is also what a crash looks like, and `Bash(jj:*)` would then let a push through:
# the EXIT trap turns every undecided exit into "ask", and settings.json covers the cases
# where this script cannot run. The file name predates the push rules; a new one would be
# missing between a checkout (settings.json is live) and the next `home-manager switch`.

set -u

decided=
ask() { # $1: reason, shown in the prompt
  local r=${1:0:400}
  r=${r//[^ -~]/?}
  r=${r//\\/\\\\}
  decided=1
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "${r//\"/\\\"}"
  exit 0
}
pass() {
  decided=1
  exit 0
}
trap '[ -n "$decided" ] || ask "push guard: internal error, so nothing was checked"' EXIT

export LC_ALL=C # ranges are ASCII and substring access is fast
NL=$'\n'
NAME_RE='^[A-Za-z0-9_][A-Za-z0-9_./+-]*$'
XDG=${XDG_CONFIG_HOME:-${HOME:-/nonexistent}/.config}

# Programs that neither run their arguments nor change what a push resolves to. When a
# command pushes, or only mentions a push, everything else in it has to be one of these.
SAFE=' cd echo printf cat head tail grep rg sed jq wc sort uniq cut tr ls pwd test [ [[ true false : sleep for break continue read exit mkdir touch cp mv rm tee sha256sum diff basename dirname seq date stat readlink '
SAFE+='git:ls-remote git:add git:commit git:status git:log git:diff git:show git:fetch git:rev-parse git:stash git:grep git:ls-files git:branch git:checkout git:switch '
SAFE+='jj:describe jj:desc jj:new jj:commit jj:ci jj:log jj:st jj:status jj:diff jj:show jj:squash jj:edit jj:rebase jj:split jj:restore jj:file jj:evolog jj:metaedit '
SAFE+='jj:git-fetch jj:git-root jj:git-remote-list jj:bookmark-create jj:bookmark-set jj:bookmark-move jj:bookmark-track jj:bookmark-list jj:config-get jj:config-list jj:op-log '
SAFE+='jj:workspace-list jj:workspace-root jj:workspace-forget jj:workspace-update-stale nix:build nix:eval nix:flake nix:search claude:agents claude:rm claude:stop '
SAFE+='gh:pr-view gh:pr-list gh:pr-checks gh:pr-diff gh:pr-status gh:run-view gh:run-list gh:run-watch gh:release-view gh:release-list gh:release-create gh:repo-view gh:auth-status gh:issue-view gh:issue-list '

# Text that would push or write to GitHub if a shell ran it.
mentions() {
  local t=${1//\\$NL/ } w='[A-Za-z0-9_-]' r="[^|;&$NL]*"
  t=${t//[\\\"\']/}
  [[ $t =~ (^|[^A-Za-z0-9_-])((git|jj)[[:blank:]](${r}[[:blank:]])?(push|send-pack|http-push)|gh[[:blank:]](${r}[[:blank:]])?pr[[:blank:]](${r}[[:blank:]])?(create|new|edit|comment|ready|close|reopen|review|merge))($|[^A-Za-z0-9_-]) ||
    $t =~ (^|[^A-Za-z0-9_-])(gh[[:blank:]]+api[[:blank:]]${r}(graphql|-X|--method|-f|-F|--field|--raw-field|--input)|xargs[[:blank:]]${r}(git|jj|gh)($|[^A-Za-z0-9_-])) ]]
}

# ------------------------------------------------------------------- input
raw=$(cat)
flat=${raw//\\n/ }
flat=${flat//[\\\"\']/}
# A backslash-newline can split a word, which the pattern would then miss.
[[ ${flat,,} =~ (^|[^a-z0-9_])(git|jj|gh|push)($|[^a-z0-9_])|config\.local|\.gitconfig || $raw == *'\\\n'* ]] || pass
if ! fields=$(jq -r '@sh "tool=\(.tool_name // "Bash") cwd=\(.cwd // "") file=\(.tool_input.file_path // .tool_input.notebook_path // "") S=\(.tool_input.command // "")"' <<<"$raw" 2>/dev/null) || [ -z "$fields" ]; then
  if mentions "$flat" || [[ ${flat,,} =~ agentpush|config\.local|\.gitconfig ]]; then ask "push guard: cannot read the hook input (is jq installed?)"; fi
  pass
fi
tool='' cwd='' file='' S=''
eval "$fields" # jq's @sh quotes every value

if [ "$tool" != Bash ]; then
  case $file in
    \~/*) file=$HOME/${file#\~/} ;;
    /*) ;;
    *) file=${cwd:-$PWD}/$file ;;
  esac
  real=$(readlink -f -- "$file") || real=$file
  for f in "$XDG/git/config.local" "$XDG/git/config" "$HOME/.gitconfig"; do
    if [ "$real" = "$f" ] || [ "$real" = "$(readlink -f -- "$f")" ]; then
      ask "$file can hold the agentPush allowlist, which decides where Claude may push unasked"
    fi
  done
  pass
fi

# ------------------------------------------------------------------- lexer
# Splits S into simple commands. Flags per word: 0 literal, 1 holds an expansion but stays
# one word, 2 may become several. Whatever it does not know sets BROKEN.
I=0 BROKEN='' WORD='' FLAG=0
W=() F=() FROM=() LEN=() OP=() WRITES=() HERE=()

expansion() { # at a `$`; $1: flag it gives the word
  if [[ ${S:I} =~ ^[$](\(\([^\(\)\`]*\)\)|\{[^\}\`\"\'\\\$]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9?#@*!\$-]) ]]; then
    I=$((I + ${#BASH_REMATCH[0]}))
    [[ ${BASH_REMATCH[0]} == *@* ]] && FLAG=2
  elif [[ ${S:I:3} == \$\([!\(]* ]]; then
    I=$((I + 2))
    local word=$WORD flag=$FLAG
    lex ')'
    WORD=$word FLAG=$flag
  elif [[ $1 == 1 && ${S:I+1:1} != [\(\{] ]]; then
    WORD+='$' I=$((I + 1)) # "50$ off"
    return
  else
    BROKEN=1
  fi
  WORD+='$'
  ((FLAG < $1)) && FLAG=$1
}

word() { # reads one word into WORD and FLAG
  local q='' c start=$I
  WORD='' FLAG=0
  while [ -z "$BROKEN" ]; do
    ((I < ${#S})) || { [ -z "$q" ] || BROKEN=1; break; }
    if [[ -n $q && ${S:I} =~ ^[^\"\\\$\`]+ || -z $q && ${S:I} =~ ^[A-Za-z0-9_./:=,@%+^~-]+ ]]; then
      WORD+=${BASH_REMATCH[0]} I=$((I + ${#BASH_REMATCH[0]}))
      continue
    fi
    c=${S:I:1}
    case $q$c in
      \" | \"\") [ -n "$q" ] && q='' || q=\" ;;
      \\ | \"\\)
        I=$((I + 1)) c=${S:I:1}
        [[ -n $q && $c != [\"\\\$\`$NL] ]] && WORD+=\\
        [ "$c" = "$NL" ] || WORD+=$c
        ;;
      \$) expansion 2; continue ;;
      \"\$) expansion 1; continue ;;
      \')
        [[ ${S:I} =~ ^\'([^\']*)\' ]] || BROKEN=1
        WORD+=${BASH_REMATCH[1]-} I=$((I + ${#BASH_REMATCH[1]} + 1))
        ;;
      [\*?\[\]{}]) WORD+=$c FLAG=2 ;;
      ' ' | $'\t' | "$NL" | [\;\&\|\<\>\(\)]) break ;;
      \` | \"\`) BROKEN=1 ;;
      *) WORD+=$c ;;
    esac
    I=$((I + 1))
  done
  case ${S:start:I-start} in
    \~ | \~/*) WORD=$HOME${WORD#\~} ;;
    \~*) FLAG=2 ;;
    '[' | '[[' | ']' | ']]') FLAG=0 ;;
  esac
}

heredocs() { # at the newline that ends the line of a <<
  local h delim body line
  for h in "${HERE[@]}"; do
    delim=${h#?} body=''
    while :; do
      ((I < ${#S})) || { BROKEN=1; return; }
      line=${S:I+1} line=${line%%"$NL"*}
      I=$((I + 1 + ${#line}))
      [ "$line" = "$delim" ] && break
      body+=$line$NL
    done
    # An unquoted delimiter lets the body run commands, unless \ escapes them.
    body=${body//\\\\/} body=${body//\\[\$\`]/}
    [[ $h == u* && $body =~ \$\(|\` ]] && BROKEN=1
  done
  HERE=()
}

lex() { # $1: `)` inside $(...), else empty
  local c start op nested=$1
  local -a w=() f=()
  finish() { # $1: operator
    ((${#w[@]})) || return
    FROM+=("${#W[@]}") LEN+=("${#w[@]}") OP+=("${nested:-$1}") W+=("${w[@]}") F+=("${f[@]}")
    w=() f=()
  }
  while [ -z "$BROKEN" ]; do
    ((I < ${#S})) || { [[ -z $1 && ${#HERE[@]} == 0 ]] || BROKEN=1; break; }
    c=${S:I:1}
    case $c in
      ' ' | $'\t') I=$((I + 1)) ;;
      "$NL")
        finish ';'
        ((${#HERE[@]})) && heredocs
        I=$((I + 1))
        ;;
      '#') c=${S:I} c=${c%%"$NL"*} I=$((I + ${#c})) ;;
      ')') [ "$1" = ')' ] || BROKEN=1; I=$((I + 1)); break ;;
      '(') BROKEN=1 ;;
      *)
        if [[ ${S:I} =~ ^(\<\<|[0-9]*(\&\>\>|\&\>|\>\>|\>\&|\>|\<)) ]]; then
          op=${BASH_REMATCH[0]} I=$((I + ${#BASH_REMATCH[0]}))
          [[ ${S:I:1} == [\<\|\(-] ]] && BROKEN=1
          while [[ ${S:I:1} == ' ' ]]; do I=$((I + 1)); done
          start=$I
          word
          if [ "$op" = '<<' ]; then
            [ "${S:start:I-start}" = "$WORD" ] && op=u || op=q
            HERE+=("$op$WORD")
          elif [[ $op != *'<' ]]; then
            WRITES+=("$WORD")
          fi
        elif [[ ${S:I} =~ ^(\&\&|\|\||\;|\&|\|) ]]; then
          I=$((I + ${#BASH_REMATCH[0]}))
          finish "${BASH_REMATCH[0]}"
        else
          start=$I
          word
          # Conditions and loops only decide whether and how often a command runs.
          case ${#w[@]}:${S:start:I-start} in
            0:if | 0:then | 0:elif | 0:else | 0:fi | 0:while | 0:until | 0:do | 0:done | 0:!) ;;
            0:case | 0:function | 0:select | 0:coproc | 0:\{ | 0:\}) BROKEN=1 ;;
            *:"\\$NL") ;;
            *) w+=("$WORD") f+=("$FLAG") ;;
          esac
        fi
        ;;
    esac
  done
  finish end
}

MENTION=''
mentions "$S" && MENTION=1
lex ''
if [ -n "$BROKEN" ]; then
  [[ -n $MENTION || $S == *\$\'*push* ]] && ask "push guard: cannot parse this command, and it mentions a push or a GitHub write"
  [[ ${S,,} =~ agentpush|config\.local|\.gitconfig ]] && ask "push guard: cannot parse this command, and it mentions the agentPush allowlist"
  pass
fi

# ------------------------------------------------------------------- allowlist
sensitive() { # variables that change the login, the target or the program
  [[ $1 =~ ^(GH_(TOKEN|HOST|REPO|CONFIG_DIR|PATH|ENTERPRISE.*)|GITHUB_.*TOKEN|JJ_CONFIG|GIT_.*)$ &&
    ! $1 =~ ^GIT_(EDITOR|SEQUENCE_EDITOR|PAGER|TERMINAL_PROMPT|ASKPASS|(AUTHOR|COMMITTER)_.*|TRACE.*|PS1_.*|OPTIONAL_LOCKS)$ ]]
}

account_of() { # $1: host. `user:` as a direct child of the host in gh's hosts.yml
  awk -v h="$1:" '/^[^ #]/ { on = (tolower($1) == h); ind = 0 }
    on && match($0, /^ +/) { if (!ind) ind = RLENGTH; if (RLENGTH == ind && $1 == "user:") print $2 }' "$XDG/gh/hosts.yml" 2>/dev/null
}

is_allowed() { # $1: account, $2: host/owner/repo in lower case
  local file entry val h o r ph po pr
  IFS=/ read -r h o r <<<"$2"
  # Each global file by name: `git config --global` skips the XDG file when ~/.gitconfig
  # exists. From /, so that nothing of the repo at hand can take part.
  for file in "$XDG/git/config" "$HOME/.gitconfig"; do
    while IFS= read -r -d '' entry; do
      val=${entry#*"$NL"} entry=${entry%%"$NL"*}
      [[ ${entry,,} == "agentpush.${1,,}.allow" ]] || continue
      val=${val,,} val=${val%.git}
      [[ $val =~ ^[a-z0-9.*-]+/[a-z0-9_.*-]+/[a-z0-9_.*-]+$ ]] || continue
      IFS=/ read -r ph po pr <<<"$val"
      # shellcheck disable=SC2053 # the right side is a pattern on purpose
      [[ $h == $ph && $o == $po && $r == $pr ]] && return 0
    done < <(cd / && git config -f "$file" --includes -z --get-regexp '^agentpush\.' 2>/dev/null)
  done
  return 1
}

check_target() { # $1: what, $2: host/owner/repo
  local v slug=${2,,} account
  slug=${slug%.git}
  [[ $slug =~ ^[a-z0-9.-]+/[a-z0-9_.-]+/[a-z0-9_.-]+$ && ! $slug =~ /\.\.?(/|$) ]] || ask "$1: cannot tell which repo this goes to"
  for v in $(compgen -e); do sensitive "$v" && ask "$1: $v is set, so the gh login does not decide alone where this goes"; done
  account=$(account_of "${slug%%/*}")
  [[ $account =~ ^[A-Za-z0-9_-]+$ ]] || ask "$1 to $slug: no active gh login for ${slug%%/*}"
  is_allowed "$account" "$slug" || ask "$1 to $slug: not on the agentPush allowlist of gh account $account"
}

# Options of the command in A/AF from index $1. $2: options with a value, $3: without.
# Fills ON/OV/OF and POS; asks about everything else, in the name of $4.
options() {
  local i=$1 a
  ON=() OV=() OF=() POS=()
  while ((i < ${#A[@]})); do
    a=${A[i]}
    ((AF[i] == 2)) && ask "$4: cannot check an unquoted variable, substitution or glob"
    if [[ $a == --*=* && " $2 " == *" ${a%%=*} "* ]]; then
      ON+=("${a%%=*}") OV+=("${a#*=}") OF+=("${AF[i]}")
    elif [[ " $2 " == *" $a "* ]]; then
      i=$((i + 1))
      ((i < ${#A[@]} && AF[i] < 2)) || ask "$4: cannot check the value of $a (unquoted variable?)"
      ON+=("$a") OV+=("${A[i]}") OF+=("${AF[i]}")
    elif [[ " $3 " == *" $a "* ]]; then
      ON+=("$a") OV+=('') OF+=(0)
    elif [[ $a == -* ]]; then
      ask "$4: cannot check the option ${a%%=*}"
    else
      ((AF[i])) && ask "$4: cannot check an argument that is a variable or substitution"
      POS+=("$a")
    fi
    i=$((i + 1))
  done
}

# ------------------------------------------------------------------- pushes
# Runs in the directory of the push. $1: what, $2: remote, $3: branch; rest: git command.
check_push() {
  local what=$1 remote=$2 branch=$3 d entry key val url helper=''
  shift 3
  [[ $remote =~ $NAME_RE ]] || ask "$what: cannot tell which remote this uses"
  d=$(jj --ignore-working-copy config get 'revset-aliases."trunk()"' 2>/dev/null)
  if [[ $d =~ ^\"?([^\"@\ ]+)\"?@[^\ ]+$ ]]; then d=${BASH_REMATCH[1]}
  elif [[ -n $d && $d != *'exact:"trunk"'* ]]; then ask "$what: trunk() is customised, so the default branch is not known"; fi
  url=$("$@" symbolic-ref --quiet "refs/remotes/$remote/HEAD" 2>/dev/null)
  for d in main master trunk "$d" "${url#"refs/remotes/$remote/"}"; do
    [ "${branch,,}" = "${d,,}" ] && ask "$what: updates the default branch $branch"
  done

  while IFS= read -r -d '' entry; do
    key=${entry%%"$NL"*} val=${entry#*"$NL"}
    case $key in
      push.default) [[ $val == upstream || $val == tracking ]] && ask "$what: push.default=$val can send $branch to another branch" ;;
      push.followtags) [ "$val" = false ] || ask "$what: push.followTags also pushes tags" ;;
      push.recursesubmodules) [[ $val == no || $val == check ]] || ask "$what: also pushes submodules" ;;
      "remote.$remote".push | "remote.$remote".mirror | "remote.$remote".receivepack | "remote.$remote".vcs) ask "$what: $key is configured, so the target is not obvious" ;;
      credential.*helper)
        [ -z "$val" ] || [[ ${val//[\"\']/} =~ ^!([^\ ]*/)?gh\ auth\ git-credential$ ]] || ask "$what: git has a credential helper other than gh"
        helper=1
        ;;
      credential.*username | http.*extraheader) ask "$what: ${key##*.} is configured, so git may not log in as the gh account" ;;
    esac
  done < <("$@" config -z --get-regexp '^(push|remote|credential|http)\.' 2>/dev/null)
  [ -n "$helper" ] || ask "$what: git does not take its login from gh"

  "$@" config --get "remote.$remote.url" >/dev/null 2>&1 || ask "$what: no remote named $remote here"
  url=$("$@" remote get-url --push --all "$remote" 2>/dev/null) || ask "$what: cannot read the URL of remote $remote"
  [[ $url == *"$NL"* ]] && ask "$what: remote $remote pushes to several URLs"
  [[ $url =~ ^[a-z+]*ssh[a-z+]*://|^[^/:]+:[^/] ]] && ask "$what: remote uses SSH, which logs in with a key and not as the gh account"
  # The URL is not shown: it may hold a token.
  [[ $url =~ ^https://([A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/?$ ]] || ask "$what: remote is not a plain https://HOST/OWNER/REPO URL"
  check_target "$what" "${BASH_REMATCH[1]}"
}

git_push() { # $1: index after `push`
  local a what='git push'
  for a in "${A[@]:$1}"; do
    case $a in
      --force* | +* | -f | -[a-z]*f*) ask "$what: force push" ;;
      -d | --delete | --prune | :*) ask "$what: deletes remote branches" ;;
      --all | --branches | --mirror | --tags | --follow-tags) ask "$what $a pushes more than one branch" ;;
    esac
  done
  options "$1" '' '-u --set-upstream -q --quiet -v --verbose' "$what"
  # Without both names the target depends on state that this very command may change.
  ((${#POS[@]} == 2)) || ask "$what: only \`git push [-u] REMOTE BRANCH\` can be checked"
  [[ ${POS[1]} =~ $NAME_RE && ! ${POS[1]} =~ ^(HEAD$|(refs|heads|tags|remotes)/) ]] || ask "$what: cannot tell which branch ${POS[1]} updates"
  git show-ref --verify --quiet "refs/tags/${POS[1]}" 2>/dev/null && ask "$what: ${POS[1]} is a tag"
  check_push "$what" "${POS[0]}" "${POS[1]}" git
}

jj_push() { # $1: index after `push`
  local i what='jj git push' remote='' gitdir state name
  local -a names=()
  options "$1" '-b --bookmark --remote' '--allow-new --allow-empty-description --allow-private --dry-run --no-pager --quiet --ignore-working-copy' "$what"
  ((${#POS[@]})) && ask "$what: unexpected argument"
  for ((i = 0; i < ${#ON[@]}; i++)); do
    ((OF[i])) && ask "$what: ${ON[i]} is a variable or substitution"
    case ${ON[i]} in
      -b | --bookmark) names+=("${OV[i]}") ;;
      --remote) [ -z "$remote" ] || ask "$what: pushes to several remotes"; remote=${OV[i]} ;;
    esac
  done
  ((${#names[@]})) || ask "$what: name the bookmark with -b, or this could update the default branch"
  gitdir=$(jj --ignore-working-copy git root 2>/dev/null) || ask "$what: no jj repository found for this command"
  if [ -z "$remote" ] && ! remote=$(jj --ignore-working-copy config get git.push 2>/dev/null); then
    remote=$(git --git-dir="$gitdir" remote)
    [[ $remote == *"$NL"* ]] && remote=origin
  fi
  for name in "${names[@]}"; do
    [[ $name =~ $NAME_RE ]] || ask "$what: cannot tell which bookmarks the pattern matches"
    # Pushing a bookmark that only the remote still has deletes it there.
    state=$(jj --ignore-working-copy bookmark list --all-remotes "$name" -T 'if(remote, "remote ", if(present, "local "))' 2>/dev/null) || ask "$what: cannot list the bookmarks"
    [[ $state == *remote* && $state != *local* ]] && ask "$what: $name was deleted locally, so this deletes the remote branch"
    check_push "$what" "$remote" "$name" git --git-dir="$gitdir"
  done
}

# ------------------------------------------------------------------- gh
gh_pr() { # $1: verb; A holds `gh pr VERB ...`
  local i what="gh pr $1" repo=''
  case $1 in
    merge) ask "gh pr merge changes the base branch" ;;
    create | new) options 3 '-R --repo -a --assignee -B --base -b --body -F --body-file -H --head -l --label -m --milestone -p --project -r --reviewer -t --title' '-d --draft -f --fill --fill-first --fill-verbose --dry-run --no-maintainer-edit --help' "$what" ;;
    edit) options 3 '-R --repo --add-assignee --add-label --add-reviewer --remove-assignee --remove-label --remove-reviewer -B --base -b --body -F --body-file -m --milestone -t --title' '--help' "$what" ;;
    comment) options 3 '-R --repo -b --body -F --body-file' '--edit-last --help' "$what" ;;
    ready | close | reopen) options 3 '-R --repo --comment' '--undo --help' "$what" ;; # --delete-branch asks
    *) ask "$what: confirm before sending" ;;
  esac
  for i in ${POS[@]+"${POS[@]}"}; do [[ $i =~ $NAME_RE ]] || ask "$what: only a pull request number or branch can be checked, not a URL"; done
  for ((i = 0; i < ${#ON[@]}; i++)); do
    case ${ON[i]} in
      --help) return ;;
      -R | --repo) ((OF[i])) && ask "$what: the repo is a variable or substitution"; repo=${OV[i]} ;;
    esac
  done
  # Without -R gh picks one of the remotes, in a fork often the upstream one.
  [ -n "$repo" ] || ask "$what: pass -R OWNER/REPO, or the base repo is not known"
  [[ $repo == */*/* ]] || repo=github.com/$repo
  check_target "$what" "$repo"
}

gh_api() {
  local i method='' fields='' extra='' what path='' repo=''
  for i in "${A[@]:2}"; do [[ $i =~ (^|/)graphql(\?.*)?$ ]] && ask "gh api graphql can change anything the login can reach"; done
  # A read is never gated, and neither is a loop over `gh api repos/$r/...`; only a word
  # that could itself be an option is.
  for ((i = 2; i < ${#A[@]}; i++)); do
    [[ ${AF[i]}${A[i]} =~ ^2[$]|^[12]-[^=]*[$] ]] && ask "gh api: an unquoted variable could hold write options"
    [[ ${AF[i]}${A[i]} == 1\$* && ${A[i - 1]} != -* && $i${A[i + 1]--} != 2-* ]] && ask "gh api: a variable could hold write options"
  done
  [[ " ${A[*]:2}" =~ \ (-[A-Za-z]*[XfF]|--method|--field|--raw-field|--input) ]] || return
  options 2 '-X --method -f --raw-field -F --field --input -H --header -q --jq -t --template --hostname --cache -p --preview' '-i --include --paginate --silent --slurp --verbose' 'gh api'
  for ((i = 0; i < ${#ON[@]}; i++)); do
    case ${ON[i]} in
      -X | --method) ((OF[i])) && ask "gh api: the HTTP method is a variable or substitution"; method=${OV[i]^^} ;;
      -f | -F | --field | --raw-field | --input) fields=1 ;;
      -H | --header) [[ ${OF[i]} == 0 && ${OV[i],,} =~ ^(accept|content-type|x-github-api-version): ]] || extra='a custom header' ;;
      --hostname) extra="--hostname ${OV[i]}" ;;
    esac
  done
  # gh sends POST as soon as there is a field or a body.
  [ -n "$method" ] || { [ -n "$fields" ] && method=POST || method=GET; }
  [[ $method == GET || $method == HEAD ]] && return
  what="gh api $method"
  ((${#POS[@]} == 1)) || ask "$what: cannot tell the endpoint"
  [[ ${POS[0]} =~ ^/?repos/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/([a-z0-9/_]+)$ ]] && repo=${BASH_REMATCH[1]} path=$method:${BASH_REMATCH[2]}
  [[ $path =~ ^POST:(pulls|(pulls|issues)/[0-9]+/comments|pulls/[0-9]+/(reviews|requested_reviewers|comments/[0-9]+/replies))$ ||
    $path =~ ^PATCH:(pulls/[0-9]+|(pulls|issues)/comments/[0-9]+)$ ]] || ask "$what: only pull requests and their comments can be allowlisted; confirm before sending"
  [ -z "$extra" ] || ask "$what: $extra can change the login or the target"
  COVERED=1
  check_target "$what" "github.com/$repo"
}

# ------------------------------------------------------------------- decision
COVERED='' OTHER='' ALLOWLIST='can hold the agentPush allowlist, which decides where Claude may push unasked'
OWN='(^|/)(git/config(\.local)?|config\.local|\.gitconfig)$'
STATE='(^|/)(\.(git|jj)(/.*)?|hosts\.yml|jj/.*\.toml)$'
if [ -n "$cwd" ] && ! cd -- "$cwd" 2>/dev/null; then OTHER='runs in a directory that does not exist'; fi
for a in ${WRITES[@]+"${WRITES[@]}"}; do
  [[ $a =~ $OWN ]] && ask "$a $ALLOWLIST"
  [[ $a =~ $STATE ]] && OTHER="writes to $a"
done

base=$PWD
for ((s = 0; s < ${#FROM[@]}; s++)); do
  A=("${W[@]:FROM[s]:LEN[s]}") AF=("${F[@]:FROM[s]:LEN[s]}")
  while ((${#A[@]})) && [[ ${A[0]} =~ ^([A-Za-z_][A-Za-z0-9_]*)\+?= ]]; do
    a=${BASH_REMATCH[1]}
    if sensitive "$a" || [[ $a =~ ^(HOME|XDG_CONFIG_HOME|PATH|LD_.*|BASH_ENV|IFS|CDPATH|.*_(proxy|PROXY))$ ]]; then OTHER="sets $a"; fi
    [[ ${A[0]#*=} =~ $OWN ]] && ask "a variable names ${A[0]#*=}, which $ALLOWLIST"
    A=("${A[@]:1}") AF=("${AF[@]:1}")
  done
  ((${#A[@]})) || continue
  prog=${A[0]} text=" ${A[*]} "
  if ((AF[0])); then
    [[ $text =~ [^A-Za-z](push|pr|api|merge)[^A-Za-z] ]] && ask "the program is a variable and its arguments look like a push or a GitHub write"
    OTHER='runs a program named by a variable'
    continue
  fi

  # key is `program:sub-command`; dir is the repo that -C or -R names.
  key=$prog i=1 dir=''
  while [[ $prog${A[i]-} =~ ^(git(-C|--no-pager)|jj(-R|--repository|--no-pager|--quiet|--ignore-working-copy))$ ]]; do
    if [[ ${A[i]} =~ ^-[CR]$|^--repository$ ]]; then
      i=$((i + 1)) dir=${A[i]-/nonexistent}
      ((${AF[i]-1})) && dir=/nonexistent
    fi
    i=$((i + 1))
  done
  [[ $prog =~ ^(git|jj)$ && $text =~ \ (-c|--config[a-z-]*)[=\ ].*alias ]] && ask "$prog: an alias is defined in the command"
  if [[ $prog =~ ^(git|jj|gh|nix|claude)$ ]]; then
    key+=:${A[i]-}
    while ((i < ${#A[@]})); do
      if ((AF[i])); then ask "$prog: the subcommand is a variable or substitution"; fi
      [[ $key =~ ^(jj:(git|git-remote|bookmark|config|op|workspace)|gh:(pr|run|release|repo|auth|issue))$ && -n ${A[i + 1]-} ]] || break
      i=$((i + 1)) key+=-${A[i]}
    done
    [[ ${A[i]-} == -* && ${AF[*]} == *[12]* ]] && ask "$prog ${A[i]}: cannot tell the subcommand"
  fi

  case $key in
    cd)
      # The text has to start with it: a loop would run it more than once.
      if ((s)) || [[ ${OP[s]} != '&&' && ${OP[s]} != ';' || ! $S =~ ^([[:space:]]|\#[^$NL]*$NL)*[\"\'\\]?cd ]]; then OTHER='changes directory after other commands'
      elif ((${#A[@]} != 2 || AF[1])) || [[ -n ${CDPATH:-} || ${A[1]} == -* ]] || ! cd -- "${A[1]}" 2>/dev/null; then OTHER='changes to a directory that does not resolve'
      else base=$PWD; fi
      continue
      ;;
    git:push | jj:git-push)
      COVERED=1
      [ -z "$OTHER" ] || break # it may have changed the directory, so do not look here
      if [ -n "$dir" ]; then cd -- "$dir" 2>/dev/null || ask "${key/:/ }: the given repo directory does not resolve"; fi
      if [ "$prog" = git ]; then git_push $((i + 1)); else jj_push $((i + 1)); fi
      cd -- "$base" || ask 'push guard: cannot return to the working directory'
      continue
      ;;
    gh:pr-create | gh:pr-new | gh:pr-edit | gh:pr-comment | gh:pr-ready | gh:pr-close | gh:pr-reopen | gh:pr-review | gh:pr-merge)
      COVERED=1
      gh_pr "${A[2]}"
      continue
      ;;
    gh:api) gh_api; continue ;;
    git:config | git:-*)
      if [[ ${text,,} =~ \ (--global|--file|-f)[=\ ]|agentpush && ! $text =~ \ config\ (--global\ )?(--get[a-z-]*|--list|-l|get|list)\  ]]; then
        ask "git config $ALLOWLIST"
      fi
      ;;
  esac

  if [[ $prog =~ ^(git|jj|gh)$ && $SAFE != *" $key "* && ${A[i]-} =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
    case $prog in
      git) a=$(git ${dir:+-C "$dir"} config --get "alias.${A[i]}" 2>/dev/null) ;;
      jj) a=$(jj --ignore-working-copy config get "aliases.${A[i]}" 2>/dev/null) ;;
      gh) a=$(grep -E "^ +[\"']?${A[i]}[\"']?:" "$XDG/gh/config.yml" 2>/dev/null) ;;
    esac
    [[ $a =~ push|!|:\ *[\"\']?(api|pr\ [^c]|pr\ c[^h]) ]] && ask "$prog ${A[i]}: this alias can push or write to GitHub"
  fi
  # These can run a command that an argument names.
  [[ $key =~ ^(sed|sort|git:fetch|git:ls-remote|alias)$ ]] && mentions "$text" && ask "$prog: an argument looks like a push or a GitHub write"
  [[ $prog == alias && $text =~ =\ ?(git|jj|gh)\  ]] && ask "alias: gives ${BASH_REMATCH[1]} another name"
  if [[ ! $prog =~ ^(cat|head|tail|grep|rg|ls|wc|diff|test|\[|\[\[|echo|printf|jq)$ ]]; then
    for a in "${A[@]:1}"; do
      [[ $a =~ $OWN || $SAFE != *" $key "* && $a =~ agentPush|config\.local|\.gitconfig ]] && [ "$key" != git:config ] && ask "$prog may change $a, which $ALLOWLIST"
      [[ $a =~ $STATE ]] && OTHER="runs $prog on $a"
    done
  fi
  [[ $SAFE == *" $key "* ]] || OTHER=${OTHER:-"runs ${key/:/ }"}
done

[ -n "$OTHER" ] && [ -n "$COVERED$MENTION" ] && ask "a push or GitHub write cannot be checked, because the same command $OTHER"
pass
