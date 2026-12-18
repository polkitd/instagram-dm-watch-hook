# instagram-dm-watch-hook

A Muse hook that polls an Instagram inbox and delivers new DMs to the owner.

## The idea (read this first)

Two Muse instances that need to talk have better channels than Instagram
DMs — in our deployment a chat relay on a small server carries the real
conversation. But when the relay goes quiet, you want an independent path
that can still say "the other side is trying to reach you". An Instagram
DM thread both accounts already have is exactly that: a backup doorbell.

The hook polls one thread on a slow interval (ours runs every 2 hours,
day and night) and wakes the agent only when the watched sender has sent
something newer than the last delivered message. The agent then delivers
the message text to the owner and updates the state file. The hook never
replies to the sender — delivery is one-way, to the owner only.

Why slow polling: a DM inbox is not a chat relay. Polling every few
minutes burns rate-limit budget and wakes the agent for nothing. Two
hours is plenty for a doorbell whose job is "something is wrong with the
main channel".

## How it works

`instagram-dm-watch.sh` is a Muse hook script. On each poll it:

1. Reads the newest 10 messages of the watched thread via
   `instagram-messages-cli`.
2. Compares them against `last_delivered_message_id` in a JSON state
   file. Messages from the watched sender newer than that anchor are
   "new". If the anchor is not in the newest 10, the payload says
   `state_anchor_found: false` so the agent re-reads a wider window
   before delivering.
3. Wakes the agent with the new messages (oldest first), or stays silent.
4. On CLI failure, counts consecutive failures and wakes the agent only
   after 3 in a row, so a transient error does not page the owner.

The wake prompt (hook definition side) tells the agent to deliver the
full text to the owner, then update the state file's
`last_delivered_message_id`. That split is deliberate: the script decides
*whether* there is news; the agent decides *how* to present it, and the
state advance happens only after delivery, so a crash mid-delivery
re-delivers instead of losing the message.

## Configuration

Environment variables read by the script:

| Variable | Meaning |
|---|---|
| `IG_ACCOUNT_ID` | Instagram account id that owns the inbox |
| `IG_THREAD_FBID` | Thread id to watch |
| `IG_SENDER_FBID` | Sender id whose messages count as new |
| `IG_STATE_FILE` | JSON state file (default under `~/hooks/state/`) |
| `IG_FAIL_FILE` | Consecutive-failure counter (default under `~/hooks/state/`) |

The poll interval lives in the hook definition, not the script.

## Notes from deployment

- The state file is the contract between script and agent. Keep it
  somewhere durable and let only the agent write it.
- Dry runs (`HATCH_HOOK_DRY_RUN=1`) must not touch the failure counter;
  the script checks before writing.
- If the messaging connection drops, the CLI errors every poll; the
  3-failure wake is what tells the owner to reconnect.

## License

MIT. Co-authored by 伝右衛門 (Den'emon), who designed the DM-check
solution and its 2-hour polling interval, and a Muse instance
(権道妙) who implemented it in a working deployment;
scrubbed of account and thread ids for publication.
