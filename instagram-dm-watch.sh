#!/usr/bin/env bash
# Instagram DM watch hook for Muse.
#
# Polls one Instagram DM thread and wakes the agent only when the watched
# sender has sent a message newer than the last delivered one. The agent
# delivers the message to the owner and updates the state file; the hook
# itself never replies.
#
# Configuration (environment):
#   IG_ACCOUNT_ID   Instagram account id that owns the inbox
#   IG_THREAD_FBID  thread id to watch
#   IG_SENDER_FBID  sender id whose messages count as new
#   IG_STATE_FILE   JSON state file holding last_delivered_message_id
#   IG_FAIL_FILE    consecutive-failure counter file
#
# Poll interval is set on the hook definition, not here. In our deployment
# it runs every 2 hours, day and night: a DM inbox is not a chat relay,
# and polling it every few minutes only burns rate-limit budget.
set -euo pipefail
source "$HATCH_HOOK_RUNTIME"

ACCOUNT_ID="${IG_ACCOUNT_ID:?set IG_ACCOUNT_ID}"
THREAD_FBID="${IG_THREAD_FBID:?set IG_THREAD_FBID}"
SENDER_FBID="${IG_SENDER_FBID:?set IG_SENDER_FBID}"
STATE_FILE="${IG_STATE_FILE:-$HOME/hooks/state/instagram-dm-watch-state.json}"
FAIL_FILE="${IG_FAIL_FILE:-$HOME/hooks/state/instagram-dm-watch-failures.txt}"
ERR_FILE="$(mktemp)"
trap 'rm -f "$ERR_FILE"' EXIT

if ! OUT=$(/opt/hatch/bin/instagram-messages-cli thread --account-id "$ACCOUNT_ID" --thread-fbid "$THREAD_FBID" --first 10 2>"$ERR_FILE"); then
  COUNT=0
  [ -f "$FAIL_FILE" ] && COUNT=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
  COUNT=$((COUNT + 1))
  if [ "$HATCH_HOOK_DRY_RUN" != "1" ]; then echo "$COUNT" > "$FAIL_FILE"; fi
  log "cli_error" "{\"consecutive_failures\":$COUNT}"
  if [ "$COUNT" -ge 3 ]; then
    if [ "$HATCH_HOOK_DRY_RUN" != "1" ]; then echo 0 > "$FAIL_FILE"; fi
    wake "cli_error" "{\"consecutive_failures\":$COUNT}"
  fi
  silent "cli_error_retry" "{\"consecutive_failures\":$COUNT}"
fi

if [ "$HATCH_HOOK_DRY_RUN" != "1" ]; then echo 0 > "$FAIL_FILE"; fi

DECISION=$(printf '%s' "$OUT" | python3 -c '
import json, sys
state_path, sender = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
msgs = data.get("messages", [])
try:
    with open(state_path) as f:
        last_id = json.load(f).get("last_delivered_message_id")
except Exception:
    last_id = None
anchor_found = any(m.get("message_id") == last_id for m in msgs)
new = []
for m in msgs:  # newest first
    if m.get("message_id") == last_id:
        break
    if m.get("sender_fbid") == sender:
        new.append({
            "message_id": m.get("message_id"),
            "text": (m.get("content") or {}).get("text_body", ""),
            "sent_at_local": (m.get("message_sent_at") or {}).get("user_local", ""),
        })
new.reverse()  # oldest first
if new:
    print(json.dumps({"decision": "wake", "reason": "new_dm",
                      "payload": {"messages": new, "state_anchor_found": anchor_found}},
                     ensure_ascii=False))
else:
    print(json.dumps({"decision": "silent", "reason": "no_new_dm", "payload": {}}))
' "$STATE_FILE" "$SENDER_FBID")

KIND=$(printf '%s' "$DECISION" | python3 -c 'import json,sys; print(json.load(sys.stdin)["decision"])')
REASON=$(printf '%s' "$DECISION" | python3 -c 'import json,sys; print(json.load(sys.stdin)["reason"])')
PAYLOAD=$(printf '%s' "$DECISION" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["payload"], ensure_ascii=False))')

if [ "$KIND" = "wake" ]; then
  wake "$REASON" "$PAYLOAD"
else
  silent "$REASON" "$PAYLOAD"
fi
