#!/usr/bin/env bash
# ============================================================
# Push notification (ntfy) for the factory's outcomes: the one channel the factory itself sends on (ADR-0066 point 2).
#   notify.sh <event> <detail> [<stage>] [<url>]
#     e.g. notify.sh needs-human 0-25 review https://github.com/o/r/pull/713 · notify.sh pr-ready 713 - <url>
#          notify.sh stopped nothing-to-do · notify.sh blocked 0-25        ("-" for a part not given)
# Only identifiers travel: an event name, an item or PR number, the stage, a link. Never a reason's text: it can hold an
# agent's words, and the topic is readable by anyone who knows it. The reason is in the draft PR the link opens.
#
# Backlog #0-328 (ADR-0066, the owner works the factory from the phone):
# - <url>, when it is a pull request of this repository (https://github.com/<owner>/<repo>/pull/<n>, <owner>/<repo> read
#   from `git remote get-url origin`), becomes ntfy's Click header, so a tap opens the PR (in GitHub Mobile, if
#   installed). Any other value is dropped, the message still sent: a pull request of another repository included, so
#   a shipper's answer steered by text in a diff cannot make the owner's tap open someone else's page (review round 1
#   of #0-328, security). With no origin of github.com, no link is ever kept.
# - Each event has a priority (ntfy 1-5) and a tag, by how much it needs the owner: needs-human 5 (only the owner can
#   unblock it); blocked, pr-ready, ship-error 4 (the factory waits for the owner); stopped and any other event 3 (the
#   session ended, an audit report); pr-auto-merge, follow-up-proposed, merged 2 (for information; merged: the
#   merge was seen and the next item named, `merged <pr> next-0-N`, backlog #0-326).
#
# No-op unless FACTORY_NTFY_TOPIC is set (a long random topic name; anyone who knows it can read it). FACTORY_NTFY_SERVER
# names the server, with no default since backlog #0-283: the devcontainer's firewall opens only the server the image was
# built with (the Dockerfile's FACTORY_NTFY_SERVER build argument, from the host's variable), so a default here would name
# a host the firewall has not opened, and https://ntfy.sh, a publishing service, is opened only on purpose.
# Tests: plugins/autopilot/tests/test-notify.sh
# ============================================================
set -uo pipefail
event=${1:-event}; detail=${2:--}; stage=${3:--}; url=${4:--}
repo=$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")
msg="$event $detail"
[ "$stage" = "-" ] || msg="$msg ($stage)"
msg="$msg - $repo"
case $event in
    needs-human)                        priority=5; tags=raising_hand ;;
    blocked)                            priority=4; tags=no_entry ;;
    pr-ready)                           priority=4; tags=white_check_mark ;;
    ship-error)                         priority=4; tags=warning ;;
    pr-auto-merge | follow-up-proposed | merged) priority=2; tags=information_source ;;
    *)                                  priority=3; tags=stop_sign ;;
esac
headers=(-H "Title: Autopilot: $event" -H "Priority: $priority" -H "Tags: $tags")
# This repository's <owner>/<repo> on github.com, from origin in its https, ssh or scp-like form; empty when there is none.
slug=$(git remote get-url origin 2>/dev/null \
    | sed -nE 's#^(https://|ssh://git@|git@)github\.com[:/]([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)$#\2#p' | sed -E 's#\.git$##')
if [ -n "$slug" ] && [[ $url =~ ^https://github\.com/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/pull/[0-9]+$ ]] \
    && [ "${BASH_REMATCH[1]}" = "$slug" ]; then
    headers+=(-H "Click: $url")
fi
if [ -z "${FACTORY_NTFY_TOPIC:-}" ]; then echo '{"sent":false,"reason":"FACTORY_NTFY_TOPIC not set"}'; exit 0; fi
if [ -z "${FACTORY_NTFY_SERVER:-}" ]; then
    echo '{"sent":false,"reason":"FACTORY_NTFY_SERVER not set: export it on the host (e.g. https://ntfy.sh) and rebuild the devcontainer, which opens that host (docs/ai-factory.md, Setup 5)"}'
    exit 0
fi
server=$FACTORY_NTFY_SERVER
if curl -fsS --max-time 10 "${headers[@]}" -d "$msg" "$server/$FACTORY_NTFY_TOPIC" >/dev/null; then
    echo '{"sent":true}'
else
    echo '{"sent":false,"reason":"curl failed"}'
fi
