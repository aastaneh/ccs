#!/usr/bin/env bash
# Smoke test for ccs against whatever tmux is installed.
# Runs on a private tmux server in a temp dir, so it never touches your sessions.
# Usage: tests/smoke.sh [path/to/ccs]

set -u
CCS="${1:-$(dirname "$0")/../ccs}"
CCS="$(cd "$(dirname "$CCS")" && pwd)/$(basename "$CCS")"
T="$(mktemp -d)"
export TMUX_TMPDIR="$T" CCS_STATE_DIR="$T/state" CCS_CLAUDE="sleep 600 #"
unset TMUX TMUX_PANE
trap 'tmux kill-server 2>/dev/null; rm -rf "$T"' EXIT

fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
windows() { tmux list-windows -t claude 2>/dev/null | wc -l; }
reg() { cat "$CCS_STATE_DIR/sessions.tsv" 2>/dev/null; }

echo "$(tmux -V), testing $CCS"
mkdir -p "$T/a" "$T/b" "$T/c d"

"$CCS" -d "$T/a" >/dev/null; "$CCS" -d "$T/b" >/dev/null; "$CCS" -d "$T/c d" >/dev/null
"$CCS" -d "$T/a" >/dev/null
check "open -d creates one window per directory" test "$(windows)" = 3

pane="$(tmux list-panes -t '=claude:=b' -F '#{pane_id}')"
echo '{"session_id":"S-B","hook_event_name":"Notification"}' |
  TMUX="$(tmux display-message -p '#{socket_path}'),0,0" TMUX_PANE="$pane" "$CCS" hook waiting
check "hook sets the window status" test "$(tmux show-options -wv -t '=claude:=b' @ccs_state)" = waiting
check "hook records the conversation" grep -q $'\tb\t'"$T/b"$'\tS-B' "$CCS_STATE_DIR/sessions.tsv"

check "ls lists waiting windows first" bash -c "'$CCS' ls | head -1 | grep -q 'waiting.*b '"
check "ls handles paths with spaces" bash -c "'$CCS' ls | grep -q 'c d'"
check "picker rows start with a window id" bash -c "'$CCS' __rows | cut -f1 | grep -qx '@[0-9]*'"

"$CCS" "done" b
check "done closes the window" test "$(windows)" = 2
check "done forgets the conversation" bash -c "! grep -q S-B '$CCS_STATE_DIR/sessions.tsv'"

for w in $(tmux list-windows -t claude -F '#{window_id}'); do tmux set-option -w -t "$w" @ccs_session "S-$w"; done
"$CCS" save >/dev/null
check "save records every open window" test "$(reg | wc -l)" = 2

tmux kill-server; sleep 0.5
"$CCS" restore >/dev/null
check "restore reopens windows after the server dies" test "$(windows)" = 2
check "restore is idempotent" bash -c "'$CCS' restore | grep -q 'nothing to restore'"

# --- missing or too-old dependencies ------------------------------------------

# PATH with every directory that holds $1 replaced by a copy without it.
path_without() {
  local tool="$1" dir out="$T/without-$1" newpath=""
  IFS=: read -ra dirs <<<"$PATH"
  for dir in "${dirs[@]}"; do
    if [[ -e "$dir/$tool" ]]; then
      mkdir -p "$out$dir"
      for f in "$dir"/*; do [[ "${f##*/}" == "$tool" ]] || ln -sf "$f" "$out$dir/"; done
      newpath+=":$out$dir"
    else
      newpath+=":$dir"
    fi
  done
  printf '%s' "${newpath#:}"
}

out="$(PATH="$(path_without tmux)" "$CCS" ls 2>&1)"
check "missing tmux gives a clear message" grep -q "ccs needs tmux" <<<"$out"

mkdir -p "$T/oldtmux"
# shellcheck disable=SC2016  # $1 and $@ belong to the generated script
printf '#!/bin/sh\n[ "$1" = -V ] && { echo "tmux 3.1"; exit 0; }\nexec "%s" "$@"\n' "$(command -v tmux)" >"$T/oldtmux/tmux"
chmod +x "$T/oldtmux/tmux"
out="$(PATH="$T/oldtmux:$PATH" "$CCS" ls 2>&1)"
check "tmux older than 3.2 is refused" grep -q "needs tmux 3.2 or later (found: tmux 3.1)" <<<"$out"

mkdir -p "$T/home/.claude"; echo '{"model":"x"}' >"$T/home/.claude/settings.json"
out="$(HOME="$T/home" PATH="$(path_without jq)" "$CCS" install --bin-dir "$T/home/bin" 2>&1)"; rc=$?
check "install refuses without jq" test "$rc" -ne 0
check "install without jq names the problem" grep -q "ccs needs jq" <<<"$out"
check "install without jq leaves settings alone" test "$(cat "$T/home/.claude/settings.json")" = '{"model":"x"}'

out="$(HOME="$T/home" PATH="$(path_without jq)" "$CCS" doctor 2>&1)"; rc=$?
check "doctor fails when jq is missing" test "$rc" -ne 0
check "doctor reports the missing jq" grep -q "FAIL.*jq not found" <<<"$out"

echo
if (( fails )); then echo "$fails check(s) failed"; exit 1; fi
echo "all checks passed"
