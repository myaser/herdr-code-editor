#!/bin/sh
# Report Claude Code's status to Herdr (OSC 7501) on the terminal Claude runs in,
# and remember which session runs in which Herdr terminal so it can be resumed.
# Usage: herdr-status.sh idle|working|done|blocked|end
state=${1:-idle}
dir="$HOME/.claude/herdr-sessions"
input=$(cat 2>/dev/null)
sid=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\([0-9A-Za-z-]*\)".*/\1/p' | head -n 1)
# A background session (claude --bg / fork) runs under the Claude daemon, whose
# environment holds the HC_TERMINAL_ID of whichever terminal started the daemon.
# Its hooks belong to the terminal that has it attached (`claude attach <id>`),
# or to nobody while it is detached.
is_bg=
pid=$$
while [ "$pid" -gt 1 ]; do
  case "$(ps -o args= -p "$pid" 2>/dev/null)" in *bg-pty-host*|*"claude daemon"*) is_bg=1; break ;; esac
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  [ -n "$pid" ] || break
done
attach_tty=
if [ -n "$is_bg" ]; then
  HC_TERMINAL_ID=
  for p in $(pgrep -u "$(id -u)" -f 'claude attach' 2>/dev/null); do
    pref=$(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | sed -n 's/.*claude attach \([0-9A-Za-z-]*\).*/\1/p')
    [ -n "$pref" ] && [ -n "$sid" ] || continue
    case "$sid" in "$pref"*) ;; *) continue ;; esac
    t=$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^HC_TERMINAL_ID=//p' | head -n 1)
    tty=$(readlink "/proc/$p/fd/0" 2>/dev/null)
    case "$tty" in /dev/pts/*) HC_TERMINAL_ID=$t; attach_tty=$tty; break ;; esac
  done
fi
[ -n "$HC_TERMINAL_ID" ] || exit 0
file="$dir/$HC_TERMINAL_ID.json"
mkdir -p "$dir"
reason=$(printf '%s' "$input" | sed -n 's/.*"reason" *: *"\([^"]*\)".*/\1/p' | head -n 1)
ntype=$(printf '%s' "$input" | sed -n 's/.*"notification_type" *: *"\([^"]*\)".*/\1/p' | head -n 1)
printf '%s %s %s state=%s reason=%s ntype=%s\n' "$(date +%FT%T)" "$HC_TERMINAL_ID" "$sid" "$state" "$reason" "$ntype" >> "$dir/hook.log"
# Claude's idle reminder ("waiting for your input", ~60s after it finished) is not a request for the user: keep done/idle.
[ "$state" = blocked ] && [ "$ntype" = idle_prompt ] && exit 0
if [ "$state" = end ]; then
  # Only an explicit end (/exit, /clear, logout) clears the record. A shutdown or
  # crash keeps it, so the session can be resumed.
  case "$reason" in prompt_input_exit|clear|logout) rm -f "$file" ;; esac
  exit 0
fi
if [ -n "$sid" ]; then
  printf '{"session":"%s","cwd":"%s"}\n' "$sid" "$(printf '%s' "$PWD" | sed 's/["\\]/\\&/g')" > "$file"
fi
if [ -n "$attach_tty" ]; then
  printf '\033]7501;state=%s:app=claude-code\033\\' "$state" > "$attach_tty" 2>/dev/null
  exit 0
fi
pid=$$
while [ "$pid" -gt 1 ]; do
  tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
  case "$tty" in pts/*) printf '\033]7501;state=%s:app=claude-code\033\\' "$state" > "/dev/$tty" 2>/dev/null; exit 0 ;; esac
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  [ -n "$pid" ] || exit 0
done
exit 0
