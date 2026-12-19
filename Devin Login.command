#!/bin/bash
set -eu

devin="$HOME/.local/bin/devin"
auth="$HOME/.devin/worker/outposts_auth.json"

if [[ ! -x "$devin" ]]; then
    printf 'The Devin CLI is unavailable at %s.\n' "$devin" >&2
    exit 1
fi

cd "$HOME"
"$devin" auth login

if [[ -e "$auth" ]]; then
    printf 'Devin sign-in completed. Return to the Devin Outpost menu.\n'
    exit 0
fi

if /usr/bin/pgrep -u "$(id -u)" -f '^(.*[/])?devin worker start([[:space:]]|$)' >/dev/null; then
    printf 'A Devin Outpost worker is already running.\n'
    exit 0
else
    result=$?
    if [[ "$result" != 1 ]]; then
        printf 'Could not check for an existing Devin Outpost worker.\n' >&2
        exit "$result"
    fi
fi

printf 'Continue in Terminal to set up the Outpost.\n'
exec "$devin" worker start
