#!/usr/bin/env bash
# ==============================================================================
# rex-sessions: keyboard session picker
# ==============================================================================
# Rex's built-in picker (Cmd+K) has no key for closing the highlighted session,
# so this fzf picker stands in: Enter switches to the highlighted session,
# Ctrl+X kills it and refreshes the list in place.
#
# fzf calls this same script back with --list / --kill so the list and the
# guard below live in one file.
set -euo pipefail

self=$0

# One line per session: "<id>\t<label>". fzf shows only the label.
list_sessions() {
  rex ls --json | jq -r '.sessions[] | "\(.session_id)\t\(.label // "(unnamed)")"'
}

case "${1:-}" in
  --list)
    list_sessions
    exit 0
    ;;
  --kill)
    # The picker runs inside the current session; killing that session would
    # kill the picker too, so refuse it. Close the current one with Ctrl+Space X.
    if [[ $2 == "${REX_SESSION:-}" ]]; then
      exit 0
    fi
    rex kill "$2" >/dev/null
    exit 0
    ;;
esac

choice=$(list_sessions | fzf \
  --delimiter=$'\t' --with-nth=2 \
  --header='enter: switch   ctrl-x: kill (not the current session)' \
  --bind "ctrl-x:execute-silent($self --kill {1})+reload($self --list)") || exit 0

session_id=${choice%%$'\t'*}
session_label=${choice#*$'\t'}

# ------------------------------------------------------------------------------
# Switch the app to the session
# ------------------------------------------------------------------------------
# When the app's connection drops (sleep/wake, update, relaunch) it reconnects
# as a new client, and the server keeps the old client for a while in case it
# comes back. Without -C, `rex do` then finds two apps, gives up before sending
# the switch, and the picker split closes over the error. So name the live app
# explicitly (kind "app", connected, newest first) and retry briefly, looking
# the app up again each time in case it is mid-reconnect.
log="${TMPDIR:-/tmp}/rex-pickers.log"

live_app_client() {
  rex client ls --json | jq -r '
    [.clients[] | select(.info.kind == "app" and .connection_state == "connected")]
    | sort_by(.connected_at) | last | .client_id // empty' || true
}

for _ in {1..10}; do
  app_client=$(live_app_client)
  # "do" is quoted so shellcheck doesn't read it as the shell keyword.
  if [[ -n $app_client ]] &&
    rex -C "$app_client" "do" session.select session_id="$session_id" 2>>"$log"; then
    exit 0
  fi
  sleep 0.3
done

# Keep the split open so the failure is visible instead of silently vanishing.
printf '%s sessions: could not switch to %s (%s)\n' \
  "$(date '+%F %T')" "$session_label" "$session_id" >>"$log"
printf 'Could not switch to %s; see %s. Press any key.\n' "$session_label" "$log"
read -r -n 1
exit 1
