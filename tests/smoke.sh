#!/usr/bin/env bash
# Smoke test for ccs against whatever tmux is installed.
# Runs on a private tmux server in a temp dir, so it never touches your sessions.
# Usage: tests/smoke.sh [path/to/ccs]

set -u
CCS="${1:-$(dirname "$0")/../ccs}"
CCS="$(cd "$(dirname "$CCS")" && pwd)/$(basename "$CCS")"
T="$(mktemp -d)"
export TMUX_TMPDIR="$T" CCS_STATE_DIR="$T/state" CCS_CLAUDE="sleep 600 #"
unset TMUX TMUX_PANE CCS_NOTIFY CCS_NOTIFY_VIA SSH_CONNECTION SSH_TTY
# Notifications go to a file instead of the desktop.
# shellcheck disable=SC2016  # expanded by the shell ccs runs it in
export CCS_NOTIFY_CMD='printf "%s|%s|%s\n" "$CCS_NOTIFY_STATE" "$CCS_NOTIFY_TITLE" "$CCS_NOTIFY_BODY" >>"$CCS_STATE_DIR/notes"'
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

# --- notifications -------------------------------------------------------------

# hook_a STATE JSON: run the hook in window a as Claude Code would.
hook_a() {
  TMUX="$(tmux display-message -p '#{socket_path}'),0,0" \
    TMUX_PANE="$(tmux list-panes -t '=claude:=a' -F '#{pane_id}')" "$CCS" hook "$1" <<<"$2"
}
notes() { cat "$CCS_STATE_DIR/notes" 2>/dev/null; }
# wait_notes N: wait up to 3s for N notifications (they're sent in the background).
wait_notes() { local _; for _ in $(seq 30); do [[ "$(notes | wc -l)" -ge "$1" ]] && return 0; sleep 0.1; done; return 1; }

hook_a running '{}'; hook_a idle '{"hook_event_name":"Stop","last_assistant_message":"hi"}'; sleep 0.5
check "no notifications until turned on" test -z "$(notes)"

"$CCS" notify all >/dev/null
hook_a running '{}'
hook_a idle '{"hook_event_name":"Stop","last_assistant_message":"All done.\n\nTests \u001b[31mpass."}'
wait_notes 1
check "notifies when a turn finishes" test "$(notes)" = 'idle|a finished|All done. Tests [31mpass.'
hook_a idle '{"hook_event_name":"Stop"}'; sleep 0.5
check "notifies once per change of state" test "$(notes | wc -l)" = 1

hook_a running '{}'
hook_a waiting '{"hook_event_name":"Notification","message":"Claude needs your permission to use Bash"}'
wait_notes 2
check "notifies when waiting for you" test "$(notes | tail -1)" = 'waiting|a needs you|Claude needs your permission to use Bash'

hook_a running '{}'
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"from the transcript"}]}}' 'not json' >"$T/transcript.jsonl"
hook_a idle "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$T/transcript.jsonl\"}"
wait_notes 3
check "falls back to the transcript for the last reply" test "$(notes | tail -1)" = 'idle|a finished|from the transcript'

"$CCS" notify waiting >/dev/null
hook_a running '{}'; hook_a idle '{"hook_event_name":"Stop","last_assistant_message":"x"}'; sleep 0.5
check "notify waiting skips finished turns" test "$(notes | wc -l)" = 3
"$CCS" notify off >/dev/null

# --- restart -----------------------------------------------------------------

tmux kill-server; sleep 0.5
mkdir -p "$T/bin" "$T/rhome/.claude/sessions" "$T/rhome/.claude/projects/x"
# A stand-in claude. Not "env bash", which would name the process "bash".
cat >"$T/bin/claude" <<'EOF'
#!/bin/bash
[[ "${1:-}" == --version ]] && { echo "2.0.0 (Claude Code)"; exit 0; }
trap 'kill $!; exit "${FAKE_EXIT:-143}"' TERM
sleep 600 & wait
EOF
chmod +x "$T/bin/claude"

# rccs ARGS...: ccs with the stand-in claude and its own home and restore list.
rccs() { HOME="$T/rhome" CCS_STATE_DIR="$T/rstate" CCS_CLAUDE="$T/bin/claude" "$CCS" "$@"; }
pane_claude() { pgrep -P "$(tmux display-message -p -t "=claude:=$1" '#{pane_pid}')" -x claude; }
meta() { # window status version
  local pid; pid="$(pane_claude "$1")"
  echo "{\"sessionId\":\"R-$1\",\"cwd\":\"$T/$1\",\"status\":\"$2\",\"version\":\"$3\"}" >"$T/rhome/.claude/sessions/$pid.json"
  echo '{}' >"$T/rhome/.claude/projects/x/R-$1.jsonl"
}
mkdir -p "$T/old" "$T/zero" "$T/busy" "$T/new"
for w in old busy new; do rccs -d "$T/$w" >/dev/null; done
tmux set-environment -g FAKE_EXIT 0   # zero: claude that exits cleanly on SIGTERM
rccs -d "$T/zero" >/dev/null
tmux set-environment -gu FAKE_EXIT
sleep 1
meta old idle 1.0.0; meta zero idle 1.0.0; meta busy busy 1.0.0; meta new idle 2.0.0
old="$(pane_claude old)"; zero="$(pane_claude zero)"; busy="$(pane_claude busy)"; new="$(pane_claude new)"
check "restart test sessions are running" test -n "$old" -a -n "$zero" -a -n "$busy" -a -n "$new"
before="$(tmux list-windows -t claude -F '#{window_id} #{window_name}')"

out="$(rccs restart -n)"
check "restart -n lists only idle, outdated sessions" test "$(grep -c '^would restart' <<<"$out")" = 2
check "restart -n stops nothing" kill -0 "$old" "$zero" "$busy" "$new"

rccs restart >/dev/null; sleep 1
check "restart replaces outdated sessions" test "$(pane_claude old)" != "$old" -a "$(pane_claude zero)" != "$zero"
check "restart resumes the same conversation" grep -q -- "--resume R-old" <<<"$(ps -o args= -p "$(pane_claude old)")"
check "restart leaves busy and current sessions alone" test "$(pane_claude busy) $(pane_claude new)" = "$busy $new"
check "restart keeps every window in place" test "$(tmux list-windows -t claude -F '#{window_id} #{window_name}')" = "$before"
check "restart keeps sessions on the restore list" grep -q R-zero "$T/rstate/sessions.tsv"
rccs restart "$new" >/dev/null; sleep 1
check "restart PID ignores the version" test "$(pane_claude new)" != "$new"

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
