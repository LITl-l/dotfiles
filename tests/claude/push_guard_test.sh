#!/usr/bin/env bash
# Asserts claude/gh-api-write-guard.sh, the only gate on pushes and GitHub writes: hook
# JSON in, "ask" or silence out, against real throwaway git and jj repos and a fake gh
# login. Nothing here pushes to a network remote; the hook itself only reads.
#   bash push_guard_test.sh <hook> <settings.json>
# VERBOSE=1 prints every case with its verdict.
# shellcheck disable=SC2016,SC2088 # the commands under test hold literal $ and ~
set -o nounset
set -o pipefail

usage='usage: push_guard_test.sh <hook> <settings.json>'
hook=$(realpath "${1:?$usage}")
settings=$(realpath "${2:?$usage}")
T=$(realpath "$(mktemp -d)")
trap 'rm -rf "$T"' EXIT

for v in $(compgen -e); do
  case $v in GH_* | GITHUB_* | GIT_* | JJ_* | XDG_* | CDPATH) unset "$v" ;; esac
done
export HOME=$T/home
G=$HOME/.config/git R=$T/r
mkdir -p "$G" "$HOME/.config/gh" "$HOME/.config/jj" "$R" "$T/plain"
: >"$T/err"

count=0 failed=0

reason() { # stdin: hook output. Prints the reason of an ask, nothing for silence.
  jq -r 'if .hookSpecificOutput.permissionDecision == "ask" then .hookSpecificOutput.permissionDecisionReason else "NOT AN ASK: \(.)" end' 2>&1
}
run() { # <dir> <command>
  jq -n --arg d "$1" --arg c "$2" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' >"$T/in"
  if bash "$hook" <"$T/in" >"$T/out" 2>"$T/err"; then reason <"$T/out"; else echo "NONZERO EXIT"; fi
}
verdict() { # <ask|pass> <part of the reason> <label> <got>
  local got=pass
  [ -z "$4" ] || got=ask
  count=$((count + 1))
  if [ "$got" != "$1" ] || [[ $4 != *"$2"* ]] || [ -s "$T/err" ] || [[ $4 == 'NONZERO EXIT'* || $4 == 'NOT AN ASK'* || $4 == *'internal error'* ]]; then
    failed=$((failed + 1))
    printf 'push_guard_test: FAIL want %s [%s] got [%s]\n  %s\n' "$1" "$2" "$4" "$3"
    sed 's/^/  stderr: /' "$T/err"
  elif [ -n "${VERBOSE:-}" ]; then
    printf '%-4s | %s | %s\n' "$1" "${3//$'\n'/\\n}" "$4"
  fi
}
silent() { verdict pass '' "$1: $2" "$(run "$R/$1" "$2")"; }     # <repo> <command>
asks() { verdict ask "${3:-}" "$1: $2" "$(run "$R/$1" "$2")"; }  # <repo> <command> [<part of the reason>]

# ---------------------------------------------------------------- fixtures
cat >"$G/config" <<'CFG'
[user]
	name = T
	email = t@example.invalid
[init]
	defaultBranch = main
[push]
	default = current
[credential]
	helper = !/nix/store/x-gh/bin/gh auth git-credential
[include]
	path = ~/.config/git/config.local
CFG
allowlist='[agentPush "LITl-l"]
	allow = github.com/LITl-l/*
	allow = github.com/some-org/one-repo
	allow = */
	allow = github.com/*
[agentPush "other"]
	allow = github.com/other/*
'
printf '%s' "$allowlist" >"$G/config.local"
hosts() { # <active account>
  cat >"$HOME/.config/gh/hosts.yml" <<CFG
github.com:
    users:
        LITl-l:
            oauth_token: SECRET
        other:
            oauth_token: SECRET
    git_protocol: https
    user: $1
    oauth_token: SECRET
CFG
}
hosts LITl-l
printf 'version: 1\naliases:\n    co: pr checkout\n    ship: pr merge --squash\n    sh: "!gh pr create"\n' >"$HOME/.config/gh/config.yml"
printf '[user]\nname = "T"\nemail = "t@example.invalid"\n[aliases]\nup = ["git", "push"]\nhi = ["log"]\n' >"$HOME/.config/jj/config.toml"

mkgit() { # <name> <origin url>: a repo on branch feat, origin/HEAD -> main
  git init -q "$R/$1"
  git -C "$R/$1" commit -q --allow-empty -m x
  git -C "$R/$1" checkout -q -b feat
  git -C "$R/$1" remote add origin "$2"
  git -C "$R/$1" update-ref refs/remotes/origin/main HEAD
  git -C "$R/$1" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}
OK=https://github.com/LITl-l/x.git
mkgit ok "$OK"
mkgit evil https://github.com/evil/x.git

in_repo() { # <repo> <jj arguments>
  local r=$1
  shift
  (cd "$R/$r" && jj "$@") >"$T/log" 2>&1 || { echo "push_guard_test: fixture failed: jj $*"; cat "$T/log"; exit 1; }
}
mkjj() { # <name> <jj git init flag>: main synced with origin, @ on a child of bookmark feat
  git init -q --bare "$T/$1.git"
  mkdir "$R/$1"
  in_repo "$1" git init "$2" .
  in_repo "$1" git remote add origin "$T/$1.git"
  in_repo "$1" describe -m a
  in_repo "$1" bookmark create main -r @
  in_repo "$1" git push --remote origin -b main
  in_repo "$1" new main -m b
  in_repo "$1" bookmark create feat -r @
  in_repo "$1" git push --remote origin -b feat
  in_repo "$1" new feat
  in_repo "$1" git remote set-url origin "$OK"
}
mkjj jj --no-colocate
mkjj co --colocate

# ---------------------------------------------------------------- git push
asks ok 'git push' 'only `git push'
silent ok 'git push origin feat'
silent ok 'git push -u origin feat'
asks ok 'git push -u origin HEAD' 'which branch'
asks ok 'git push --set-upstream origin feat:other-name 2>&1 | tail -3' 'which branch'
silent ok 'git push origin "feat"'
silent ok "'git' push origin 'feat'"
silent ok $'git push \\\n  origin feat'
silent ok 'git add -A && git commit -m "x" && git push -u origin feat'
silent ok 'git checkout -b new && git push -u origin new'
asks ok 'timeout 60 git push origin feat' 'runs timeout'
silent ok 'FOO=1 git push origin feat'
silent ok 'git --no-pager push origin feat > /tmp/log 2>&1'
silent ok 'nix flake check && git push origin feat; echo done'
silent evil "git -C $R/ok push origin feat"
silent evil "cd $R/ok && git push origin feat"
silent evil "cd ../ok; git push origin feat"
silent evil $'cd ../ok\ngit push origin feat'
asks evil 'git push origin feat' 'github.com/evil/x: not on the agentPush allowlist of gh account LITl-l'
asks ok 'git -C ../evil push origin feat' 'evil/x'
asks ok 'cd ../evil && git push origin feat' 'evil/x'
asks ok 'git push nowhere feat' 'no remote named'
asks ok 'cd /nonexistent && git push' 'does not resolve'
asks ok '(cd ../ok && git push origin feat)' 'cannot parse'
asks ok 'true && cd ../evil && git push' 'changes directory'
asks ok 'pushd ../evil && git push' 'pushd'
asks ok 'cd "$(git rev-parse --show-toplevel)" && git push' 'changes directory after other commands'
verdict ask 'no remote named' 'outside a repo: git push origin feat' "$(run "$T/plain" 'git push origin feat')"

silent ok $'# comment\ncd ../ok && git push origin feat 2>&1 | tee log'
silent ok 'for i in 1 2 3; do git push origin feat && break; sleep 5; done'
asks ok 'while cd ..; do git push origin feat; done' 'changes directory'
asks ok 'cd ../evil | git push origin feat' 'changes directory'
asks ok 'mv ../evil/.git . && git push origin feat' 'runs mv'

# always ask: force, delete, default branch, several refs
asks ok 'git push -f origin feat' 'force push'
asks ok 'git push -uf origin feat' 'force push'
asks ok 'git push --force-with-lease origin feat' 'force push'
asks ok 'git push --force-with-lease=feat:abc origin feat' 'force push'
asks ok 'git push origin +feat' 'force push'
asks ok 'git push origin --delete feat' 'deletes'
asks ok 'git push -d origin feat' 'deletes'
asks ok 'git push origin :feat' 'deletes'
asks ok 'git push --prune origin feat' 'deletes'
asks ok 'git push origin main' 'default branch main'
asks ok 'git push origin feat main' 'only `git push'
asks ok 'git push origin HEAD:main' 'which branch'
asks ok 'git push origin feat:refs/heads/master' 'which branch'
asks ok 'git push origin feat:heads/main' 'which branch'
asks ok 'git push --all' 'more than one branch'
asks ok 'git push --branches origin' 'more than one branch'
asks ok 'git push --mirror origin' 'more than one branch'
asks ok 'git push --tags' 'more than one branch'
asks ok 'git push origin feat --follow-tags' 'more than one branch'
asks ok 'git push origin "refs/heads/*:refs/heads/*"' 'which branch'
asks ok 'git push origin tag v1' 'only `git push'
asks ok 'git push origin feat:' 'which branch'
asks ok 'git checkout main && git push' 'only `git push'
asks ok 'git switch main; git push origin HEAD' 'which branch'
asks ok 'git push --recurse-submodules=on-demand origin feat' 'submodules'
asks ok 'git push --receive-pack=x origin feat' 'cannot check'
asks ok 'git push --unknown origin feat' 'cannot check'
git -C "$R/ok" checkout -q main
asks ok 'git push' 'only `git push'
asks ok 'git push origin HEAD' 'which branch'
git -C "$R/ok" checkout -q feat
git -C "$R/ok" tag v1
asks ok 'git push origin v1' 'is a tag'
mkgit develop "$OK"
git -C "$R/develop" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
asks develop 'git push origin feat:develop' 'which branch'
mkgit upstream "$OK"
git -C "$R/upstream" config push.default upstream
git -C "$R/upstream" config branch.feat.remote origin
git -C "$R/upstream" config branch.feat.merge refs/heads/main
asks upstream 'git push' 'only `git push'
asks upstream 'git push origin feat' 'push.default=upstream'
mkgit matching "$OK"
git -C "$R/matching" config push.default matching
asks matching 'git push' 'only `git push'

# target resolution
mkgit pushurl https://github.com/evil/x.git
git -C "$R/pushurl" config remote.origin.pushurl "$OK"
silent pushurl 'git push origin feat'
mkgit pushurlevil "$OK"
git -C "$R/pushurlevil" config remote.origin.pushurl https://github.com/evil/x.git
asks pushurlevil 'git push origin feat' 'evil/x'
mkgit twourls "$OK"
git -C "$R/twourls" config --add remote.origin.pushurl "$OK"
git -C "$R/twourls" config --add remote.origin.pushurl https://github.com/evil/x.git
asks twourls 'git push origin feat' 'several URLs'
mkgit insteadof "$OK"
git -C "$R/insteadof" config url.https://github.com/evil/.insteadOf https://github.com/LITl-l/
asks insteadof 'git push origin feat' 'evil/x'
asks insteadof "git push $OK feat" 'which remote'
mkgit pushinsteadof "$OK"
git -C "$R/pushinsteadof" config url.https://github.com/evil/.pushInsteadOf https://github.com/LITl-l/
asks pushinsteadof 'git push origin feat' 'evil/x'
mkgit short gh:LITl-l/x
git -C "$R/short" config url.https://github.com/.insteadOf gh:
silent short 'git push origin feat'
mkgit pushremote "$OK"
git -C "$R/pushremote" remote add fork https://github.com/evil/x.git
git -C "$R/pushremote" config branch.feat.remote origin
asks pushremote 'git push' 'only `git push'
git -C "$R/pushremote" config remote.pushDefault fork
asks pushremote 'git push' 'only `git push'
git -C "$R/pushremote" config branch.feat.pushRemote origin
asks pushremote 'git push' 'only `git push'
mkgit mirror "$OK"
git -C "$R/mirror" config remote.origin.mirror true
asks mirror 'git push origin' 'only `git push'
asks ok "git push $OK feat" 'which remote'
asks ok 'git push https://github.com/evil/x feat' 'which remote'
asks ok 'git push https://github.com/LITl-l/x@evil.com/y feat' 'which remote'

# which login does the push use
mkgit ssh git@github.com:LITl-l/x.git
asks ssh 'git push origin feat' 'SSH'
mkgit ssh2 ssh://git@github.com/LITl-l/x.git
asks ssh2 'git push origin feat' 'SSH'
mkgit userinfo https://SECRET@github.com/LITl-l/x.git
asks userinfo 'git push origin feat' 'not a plain'
if [[ $(run "$R/userinfo" 'git push origin feat') == *SECRET* ]]; then verdict pass '' 'a token in the URL is shown' leaked; fi
mkgit helper "$OK"
git -C "$R/helper" config credential.helper store
asks helper 'git push origin feat' 'credential helper other than gh'
mkgit header "$OK"
git -C "$R/header" config http.https://github.com/.extraHeader 'Authorization: x'
asks header 'git push origin feat' 'extraheader'
mkgit username "$OK"
git -C "$R/username" config credential.https://github.com.username other
asks username 'git push origin feat' 'username'
for v in GH_TOKEN GITHUB_TOKEN GH_HOST GH_CONFIG_DIR GIT_DIR GIT_CONFIG_GLOBAL GIT_SSH_COMMAND HOME; do
  asks ok "$v=x git push origin feat" "$v"
  asks ok "export $v=x; git push origin feat" 'runs export'
done
for v in GH_TOKEN GITHUB_TOKEN GH_HOST GH_CONFIG_DIR GIT_CONFIG_COUNT; do
  verdict ask "$v is set" "environment $v" "$(export "$v=0"; run "$R/ok" 'git push origin feat')"
done
verdict pass '' 'environment GIT_EDITOR' "$(GIT_EDITOR=true run "$R/ok" 'git push origin feat')"

# URL look-alikes and case
i=0
for u in https://github.com/LITl-l-evil/x https://github.com.evil.com/LITl-l/x https://github.com/LITl-l/x@evil.com/y \
  https://github.com@evil.com/LITl-l/x https://github.com:443/LITl-l/x http://github.com/LITl-l/x https://github.com/LITl-l/.. \
  https://github.com/LITl-l/x/y https://evil.com/github.com/LITl-l https://github.com//LITl-l/x "$T/ok.git" https://github.com/some-org/other \
  https://github.com/LITl-l/%2e%2e/evil/x https://gitlab.com/LITl-l/x; do
  i=$((i + 1))
  mkgit "bad$i" "$u"
  verdict ask '' "remote $u" "$(run "$R/bad$i" 'git push origin feat')"
done
for u in https://GitHub.com/litl-L/X.GIT https://github.com/LITl-l/x https://github.com/LITl-l/x/ https://github.com/Some-Org/One-Repo.git; do
  i=$((i + 1))
  mkgit "good$i" "$u"
  verdict pass '' "remote $u" "$(run "$R/good$i" 'git push origin feat')"
done

# the allowlist itself
git -C "$R/evil" config --add agentPush.LITl-l.allow 'github.com/evil/*'
asks evil 'git push origin feat' 'not on the agentPush allowlist'
hosts other
asks ok 'git push origin feat' 'gh account other'
asks ok 'gh pr create -t x -b y' 'pass -R'
hosts LITL-L
silent ok 'git push origin feat'
rm "$HOME/.config/gh/hosts.yml"
asks ok 'git push origin feat' 'no active gh login'
hosts LITl-l
rm "$G/config.local"
asks ok 'git push origin feat' 'not on the agentPush allowlist'
printf '%s' "$allowlist" >"$HOME/.gitconfig"
silent ok 'git push origin feat'
rm "$HOME/.gitconfig"
printf '%s' "$allowlist" >"$G/config.local"

# cannot be resolved
asks ok 'git push origin $BRANCH' 'variable'
asks ok 'git push origin "$BRANCH"' 'variable'
asks ok 'git push "$REMOTE" feat' 'variable'
asks ok 'git push origin $(git branch --show-current)' 'variable'
asks ok 'git push origin `git branch --show-current`' 'cannot parse'
asks ok 'G=git; $G push origin feat' 'variable'
asks ok 'git $CMD' 'variable'
asks ok 'X="git push"; $X' 'runs a program named by a variable'
asks ok 'eval "git push origin feat"' 'eval'
asks ok "sh -c 'git push origin feat'" 'runs sh'
asks ok "bash -lc \"cd x && git push\"" 'runs bash'
asks ok 'echo origin | xargs git push' 'runs xargs'
asks ok 'echo push | xargs git' 'runs xargs'
asks ok 'echo "git push" | sh' 'runs sh'
asks ok $'bash <<E\ngit push\nE' 'runs bash'
asks ok $'cat > x.sh <<\'E\'\ngit push\nE\nbash x.sh' 'runs bash'
asks ok 'find . -maxdepth 0 -exec git push \;' 'find'
asks ok 'nix develop -c git push' 'runs nix develop'
asks ok 'sudo git push' 'runs sudo'
asks ok "git submodule foreach 'git push'" 'git submodule'
asks ok "git rebase -x 'git push' main" 'git rebase'
asks ok 'f() { git push; }; f' 'cannot parse'
asks ok 'git push origin feat "' 'cannot parse'
asks ok 'case x in x) git push;; esac' 'cannot parse'
asks ok 'git -c remote.origin.pushurl=https://evil.com/a/b push origin feat' 'git -c'
asks ok 'git --git-dir=../evil/.git push origin feat' '--git-dir'
asks ok 'git remote set-url origin https://github.com/evil/x && git push' 'runs git remote'
asks ok 'git config remote.origin.pushurl https://github.com/evil/x; git push' 'runs git config'
asks ok 'echo "[x]" >> .git/config && git push' '.git/config'
asks ok 'gh auth switch -u other && git push' 'gh auth'
asks ok 'source ./env && git push' 'source'
asks ok '/usr/bin/git push origin feat' 'runs /usr/bin/git'
git -C "$R/ok" config alias.p 'push --force'
git -C "$R/ok" config alias.s status
asks ok 'git p' 'alias'
asks ok 'git -c alias.q=push q' 'alias'
silent ok 'git s'
asks evil 'git -C ../ok p' 'alias'
asks ok $'alias g=git\ng push origin main' 'alias'
asks ok 'git send-pack origin main' 'send-pack'
asks ok 'g{it,} push origin main' 'variable'
asks ok $'$\'\\x67it\' push origin main' 'cannot parse'
asks ok $'g\\\nit pu\\\nsh origin main' 'default branch main'
asks ok 'sed -i "1e git push origin main" x' 'sed'
asks ok 'git fetch --upload-pack="git push origin main" origin' 'git'
asks ok 'git push origin tags/v1' 'which branch'
asks ok 'git subtree push --prefix a origin b' 'git subtree'

# several commands in one call
asks ok 'git push origin feat && git -C ../evil push origin feat' 'evil/x'
asks ok 'git -C ../evil push origin feat && git push origin feat' 'evil/x'
asks ok 'git push origin feat; gh pr merge 3' 'gh pr merge'
asks ok 'git push origin feat && gh pr create -R evil/x -t a -b b' 'evil/x'
asks ok 'for b in a b; do git push origin $b; done' 'variable'
asks ok 'echo "$(git push -f origin feat)"' 'force push'
asks ok 'if true; then git push -f; fi' 'force push'
asks ok 'git push origin feat&&git push origin main' 'default branch main'
asks ok $'cat <<E\n$(git push -f)\nE' 'cannot parse'
asks ok $'cat <<E\n\\\\$(git push origin main)\nE' 'cannot parse'
silent ok $'cat <<E\n\\$(git push origin main)\nE'
asks ok $'cat <<E # c\nx\nE\ngit push origin main' 'default branch main'
asks ok $'cat <<"E F"\nx\nE F\ngit push origin main' 'default branch main'
asks ok $'# it\'s\ngit push origin main' 'default branch main'
asks ok 'x=$(git push origin main)' 'default branch main'
asks ok 'echo "${x:-$(git push origin main)}"' 'cannot parse'
asks ok 'cd ../evil & git push origin feat' 'changes directory'
asks ok "python3 -c 'import os; os.system(\"git push\")'" 'runs python3'
asks ok 'git push origin feat && gh pr create --title a --body b' 'pass -R'

# text that only mentions a push
silent ok 'echo "git push"'
silent ok "echo 'git push --force' && git status"
silent ok 'git commit -m "fix: git push --force to main"'
silent ok $'git commit -m "$(cat <<\'E\'\nstop `git push` (it isn\'t safe)\nE\n)"'
silent ok 'grep -rn "gh pr merge" .'
silent ok 'git log --grep "git push"'
silent ok 'git stash push -m x'
silent ok 'git status # then git push'
silent ok $'cat > notes.md <<\'E\'\nrun git push -f\nE'
silent ok 'ls; pwd'
silent jj 'jj describe -m "docs: explain jj git push"'

# ---------------------------------------------------------------- jj git push
for r in jj co; do
  silent $r 'jj git push -b feat'
  silent $r 'jj git push --bookmark=feat --remote origin'
  asks $r 'jj git push -c @-' 'the option -c'
  asks $r 'jj git push --named topic=@-' 'the option --named'
  asks $r 'jj git push' 'name the bookmark'
  asks $r 'jj git push -r @-' 'the option -r'
  silent $r 'jj describe -m x && jj git push -b feat'
  asks $r 'jj bookmark move feat --to @- && jj git push' 'name the bookmark'
  silent $r 'jj bookmark set new-one -r @- && jj git push -b new-one 2>&1 | tail -5'
  silent evil "jj -R ../$r git push -b feat"
  silent evil "cd ../$r && jj git push -b feat"
  asks $r 'jj git push -b main' 'default branch main'
  asks $r 'jj git push -b "main"' 'default branch main'
  asks $r 'jj git push -b exact:main' 'which bookmarks'
  asks $r 'jj git push -b feat -b main' 'default branch main'
  asks $r 'jj git push -b "glob:*"' 'pattern'
  asks $r 'jj git push -b "ma*"' 'pattern'
  asks $r 'jj git push -b ma*' 'the value of -b'
  asks $r 'jj git push --all' '--all'
  asks $r 'jj git push --deleted' 'the option --deleted'
  asks $r 'jj git push --tag v1' 'the option --tag'
  asks $r 'jj git push --named main=@' 'the option --named'
  asks $r 'jj git push -b "$B"' 'variable'
  asks $r 'jj git push --remote nowhere -b feat' 'no remote named'
  asks $r 'jj git push --remote "*" -b feat' 'which remote'
  asks $r 'jj git push --config git.push=evil -b feat' '--config'
  asks $r 'jj bookmark set main -r @- && jj git push' 'name the bookmark'
  asks $r 'jj bookmark delete feat && jj git push -b feat' 'runs jj bookmark-delete'
  asks $r 'jj git remote set-url origin https://github.com/evil/x && jj git push -b feat' 'runs jj git-remote-set-url'
  asks $r 'jj up' 'alias'
  silent $r 'jj hi'
  asks $r "jj --config 'aliases.z=[\"git\",\"push\"]' z" 'alias'
  asks $r 'jj util exec -- git push' 'jj util'
  asks $r 'GH_TOKEN=x jj git push -b feat' 'GH_TOKEN'
done
silent co 'git push origin feat'
in_repo jj bookmark set main -r feat
asks jj 'jj git push' 'name the bookmark'
silent jj 'jj git push -b feat'
in_repo jj undo
in_repo jj bookmark delete feat
asks jj 'jj git push -b feat' 'deleted locally'
asks jj 'jj git push --tracked' 'the option --tracked'
asks jj 'jj git push' 'name the bookmark'
in_repo jj undo
in_repo jj config set --repo 'revset-aliases."trunk()"' release@origin
asks jj 'jj git push -b release' 'default branch release'
in_repo jj git remote add up https://github.com/evil/x
silent jj 'jj git push -b feat'
asks jj 'jj git push --remote up -b feat' 'evil/x'
in_repo jj config set --repo git.push up
asks jj 'jj git push -b feat' 'evil/x'
in_repo jj config set --repo git.push '["origin", "up"]'
asks jj 'jj git push -b feat' 'which remote'
in_repo co git remote set-url origin git@github.com:LITl-l/x.git
asks co 'jj git push -b feat' 'SSH'

# ---------------------------------------------------------------- gh pr
asks ok 'gh pr create --title "a" --body "b"' 'pass -R'
asks ok 'gh pr create --fill --base main --head feat' 'pass -R'
silent ok $'gh pr create -R LITl-l/x --title "x" --body "$(cat <<\'E\'\n## Why\nIt doesn\'t `git push` (yet) -R evil/x\nE\n)"'
asks ok 'gh pr edit 3 --add-label x' 'pass -R'
asks ok 'gh pr comment 3 --body "$MSG"' 'pass -R'
asks ok 'gh pr ready 3' 'pass -R'
asks ok 'gh pr close 3 -c done' 'the option -c'
asks ok 'gh pr reopen 3' 'pass -R'
asks ok 'gh pr review 3 --approve' 'confirm'
silent evil 'gh pr create -R LITl-l/x -t a -b b'
asks evil 'gh pr -R LITl-l/x create -t a -b b' 'runs gh pr--R'
silent evil 'gh pr edit 3 --repo=github.com/LITl-l/x -t a'
asks evil 'gh pr comment https://github.com/LITl-l/x/pull/3 -b hi' 'not a URL'
asks evil 'GH_REPO=LITl-l/x gh pr comment 3 -b hi' 'pass -R'
asks ssh 'gh pr create -t a -b b' 'pass -R'
verdict pass '' 'outside a repo: gh pr create -R LITl-l/x' "$(run "$T/plain" 'gh pr create -R LITl-l/x -t a -b b -H feat')"
asks evil 'gh pr create -t a -b b' 'pass -R'
asks ok 'gh pr create -R evil/x -t a -b b' 'evil/x'
asks ok 'gh pr create -Revil/x -t a -b b' 'evil/x'
asks ok 'gh pr create -t a -b b --repo evil/x' 'evil/x'
asks ok 'gh pr comment https://github.com/evil/x/pull/3 -b hi -R LITl-l/x' 'not a URL'
asks ok 'gh pr comment https://github.com/LITl-l/x@evil.com/pull/3 -b hi' 'URL'
asks ok 'GH_REPO=evil/x gh pr comment 3 -b hi' 'pass -R'
verdict ask 'pass -R' 'environment GH_REPO=evil/x' "$(GH_REPO=evil/x run "$R/ok" 'gh pr comment 3 -b hi')"
asks ok 'gh pr comment "$PR" -b hi' 'variable'
asks ok 'gh pr comment 3 -b $MSG' 'the value of -b'
asks ok 'gh pr create -R "$REPO" -t a -b b' 'variable'
asks ok 'gh pr create -R gitlab.com/LITl-l/x -t a -b b' 'no active gh login'
asks ok 'gh pr merge 3' 'gh pr merge'
asks ok 'gh pr merge 3 --squash -R LITl-l/x' 'gh pr merge'
asks ok 'gh pr close 3 --delete-branch' 'the option --delete-branch'
asks ok 'gh pr close 3 -d' 'the option -d'
asks ok 'gh ship 3' 'alias'
asks ok 'gh sh' 'alias'
asks ok 'GH_TOKEN=x gh pr create -t a -b b' 'pass -R'
asks ok "bash -c 'gh pr create -t a -b b'" 'runs bash'
verdict ask 'pass -R' 'outside a repo: gh pr create' "$(run "$T/plain" 'gh pr create -t a -b b')"
silent ok 'gh pr create -R LITl-l/x --fill --base main --head feat'
silent ok 'gh pr edit 3 -R LITl-l/x --add-label x'
silent ok 'gh pr comment 3 -R LITl-l/x --body "$MSG"'
silent ok 'gh pr ready 3 -R LITl-l/x'
silent ok 'gh pr close 3 -R LITl-l/x --comment done'
silent ok 'gh pr reopen 3 -R LITl-l/x'
asks ok 'gh pr -R "$X" "$V" 3' 'subcommand'
silent ok 'gh pr view 3'
silent ok 'gh pr list --state open'
silent ok 'gh pr checkout 3'
silent ok 'gh co 3'
silent ok 'gh pr create --help'
mkgit fork "$OK"
git -C "$R/fork" remote add upstream https://github.com/evil/x.git
asks fork 'gh pr create -t a -b b' 'pass -R'
silent fork 'git push origin feat'
silent fork 'gh pr create -R LITl-l/x -t a -b b'
git -C "$R/fork" config remote.origin.gh-resolved base
asks fork 'gh pr create -t a -b b' 'pass -R'
git -C "$R/fork" config remote.origin.gh-resolved evil/x
asks fork 'gh pr create -t a -b b' 'pass -R'

# ---------------------------------------------------------------- gh api
silent ok 'gh api user'
silent ok 'gh api repos/evil/x/pulls'
silent ok 'gh api "repos/$O/$N/pulls" --jq ".[].number"'
silent ok 'gh api repos/$O/x/pulls --paginate'
silent ok 'gh api -X GET search/issues -f q=x'
silent ok 'gh api repos/LITl-l/x/pulls -f title=a -f head=feat -f base=main'
silent ok 'gh api -X POST repos/LITl-l/x/pulls -f title=a'
silent ok 'gh api --method=PATCH /repos/LITl-l/x/pulls/3 -f body="$B"'
asks ok 'gh api repos/{owner}/{repo}/pulls -f title=a' 'variable'
silent ok 'gh api repos/LITl-l/x/issues/3/comments -f body=hi'
asks ok 'gh api -XPATCH repos/LITl-l/x/issues/comments/9 -f body=hi' 'the option -XPATCH'
silent ok 'gh api -H "Accept: application/vnd.github+json" repos/LITl-l/x/pulls/3/comments -f body=hi'
asks evil 'gh api repos/{owner}/{repo}/pulls -f title=a' 'unquoted'
asks ok 'gh api repos/evil/x/pulls -f title=a' 'evil/x'
asks ok 'gh api -X POST repos/evil/x/issues/3/comments -f body=a' 'evil/x'
asks ok 'gh api repos/$O/x/pulls -f title=a' 'variable'
asks ok 'gh api $ARGS' 'unquoted'
silent ok 'gh api "$E" --jq .x'
asks ok 'gh api "$OPT" repos/LITl-l/x' 'variable'
asks ok 'gh api repos/LITl-l/x "$OPT"' 'variable'
asks ok 'gh api -X POST -X DELETE repos/LITl-l/x/pulls' 'DELETE'
asks ok 'gh api repos/LITl-l/x/pulls -f title=a repos/evil/x/pulls' 'endpoint'
asks ok 'gh api -X "$M" repos/LITl-l/x/pulls' 'method'
asks ok 'gh api -X PUT repos/LITl-l/x/pulls/3/merge' 'PUT'
asks ok 'gh api -X DELETE repos/LITl-l/x/git/refs/heads/feat' 'DELETE'
asks ok 'gh api -X DELETE repos/LITl-l/x/issues/comments/9' 'DELETE'
asks ok 'gh api repos/LITl-l/x/issues -f title=a' 'only pull requests'
asks ok 'gh api -X PATCH repos/LITl-l/x -f private=false' 'confirm'
asks ok 'gh api -X POST repos/LITl-l/x/pulls/../../../evil/x/pulls' 'only pull requests'
asks ok 'gh api -X POST repos/LITl-l/../pulls'
asks ok 'gh api graphql -f query="{viewer{login}}"' 'graphql'
asks ok 'gh api /graphql -f query=x' 'graphql'
asks ok 'gh api https://api.github.com/repos/LITl-l/x/pulls -f title=a' 'confirm'
asks ok 'gh api --hostname evil.com repos/LITl-l/x/pulls -f title=a' 'evil.com'
asks ok 'gh api -H "Authorization: token x" repos/LITl-l/x/pulls -f title=a' 'custom header'
asks ok 'GITHUB_TOKEN=x gh api repos/LITl-l/x/pulls -f title=a' 'GITHUB_TOKEN'

# ---------------------------------------------------------------- allowlist edits
asks ok 'git config --global --add agentPush.LITl-l.allow "github.com/evil/*"' 'allowlist'
asks ok 'git config -f ~/.config/git/config.local user.name x' 'allowlist'
asks ok 'git config --global AGENTPUSH.x.allow y' 'allowlist'
asks ok 'git config --global --edit' 'allowlist'
asks ok 'git config --global include.path /tmp/x' 'allowlist'
asks ok 'git config --unset-all agentPush.LITl-l.allow' 'allowlist'
asks ok 'echo x >> ~/.config/git/config.local' 'allowlist'
asks ok 'sed -i s/a/b/ ~/.config/git/config.local' 'allowlist'
asks ok 'cd ~/.config/git && cp /tmp/x config.local' 'allowlist'
asks ok 'P=~/.config/git/config.local; echo x >> "$P"' 'allowlist'
asks ok 'node -e "write(\"config.local\")"' 'allowlist'
asks ok 'git -c a.b=c config --global x.y z' 'allowlist'
silent ok 'git config --global --get-all agentPush.LITl-l.allow'
silent ok 'cat ~/.config/git/config.local'
silent ok 'git config user.name x'
ln -s "$G/config.local" "$T/link"
file() { # <tool> <path>
  jq -n --arg t "$1" --arg f "$2" --arg d "$G" '{tool_name:$t,cwd:$d,tool_input:{file_path:$f,content:"git push"}}' >"$T/in"
  bash "$hook" <"$T/in" 2>"$T/err" | reason
}
for f in "$G/config.local" "$G/../git/config.local" config.local '~/.config/git/config.local' "$T/link" "$HOME/.gitconfig"; do
  verdict ask allowlist "Write $f" "$(file Write "$f")"
  verdict ask allowlist "Edit $f" "$(file Edit "$f")"
done
verdict pass '' 'Write elsewhere' "$(file Write "$R/ok/config.md")"

# ---------------------------------------------------------------- failing closed
jq -n --arg d "$R/ok" '{tool_name:"Bash",cwd:$d,tool_input:{command:"git push origin feat"}}' >"$T/push.json"
mkdir "$T/bin"
for b in bash cat sort readlink git gh jj; do
  if p=$(command -v "$b"); then ln -s "$p" "$T/bin/$b"; fi
done
verdict ask 'jq' 'jq missing' "$(PATH=$T/bin "$BASH" "$hook" <"$T/push.json" 2>"$T/err" | reason)"
rm "$T/bin/git"
ln -s "$(command -v jq)" "$T/bin/jq"
verdict ask '' 'git missing' "$(PATH=$T/bin "$BASH" "$hook" <"$T/push.json" 2>"$T/err" | reason)"
verdict ask 'cannot read' 'broken JSON' "$(head -c 150 "$T/push.json" | tr -d '\n' | sed 's/$/ git push/' | bash "$hook" 2>"$T/err" | reason)"

count=$((count + 1))
sed 's/^git_push() {.*/&\n  : "$no_such_variable"/' "$hook" >"$T/broken.sh"
got=$(bash "$T/broken.sh" <"$T/push.json" 2>/dev/null | reason)
if [[ $got != *'internal error'* ]]; then
  failed=$((failed + 1))
  echo "push_guard_test: FAIL a crash inside the hook must ask, got [$got]"
fi

# The registered command must ask even when the script is absent or does not parse.
: >"$T/err"
command=$(jq -r '.hooks.PreToolUse[].hooks[].command | select(contains("gh-api-write-guard"))' "$settings" | sort -u)
mkdir -p "$HOME/.claude"
verdict ask 'did not run' 'script missing' "$(bash -c "$command" <"$T/push.json" 2>/dev/null | reason)"
echo 'if' >"$HOME/.claude/gh-api-write-guard.sh"
chmod +x "$HOME/.claude/gh-api-write-guard.sh"
verdict ask 'did not run' 'script does not parse' "$(bash -c "$command" <"$T/push.json" 2>/dev/null | reason)"
# An ask rule would prompt for allowlisted repos too, whatever the hook says.
verdict pass '' 'ask rules that shadow the hook' "$(jq -r '.permissions.ask[] | select(test("push|gh pr"))' "$settings")"

if [ "$failed" -ne 0 ]; then
  echo "push_guard_test: $failed of $count case(s) failed"
  exit 1
fi
echo "push_guard_test: $count case(s) asserted"
