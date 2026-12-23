---
title: Watch
description: "Stream new messages, edits, and unsends with filesystem-event triggers and a poll-based fallback."
---

`imsg watch` follows `chat.db` and emits each new message after Messages writes it. It's the right primitive for agents, dashboards, notifiers, and anything that wants near-real-time inbound.

Human-readable output follows the [history formatting rules](history.md). Message bodies keep tabs and line breaks, while names and attachment labels stay on one line. Use `--json` for the original values.

## Stream all chats

```bash
imsg watch --json
```

You'll see every new inbound and outbound message across every chat the database covers.
Each new physical message is emitted once; later edits and unsends are separate updates that reuse its ID/GUID. If Messages links a row to multiple chats, an all-chat watch uses its lowest linked chat ID; `--chat-id` preserves the requested chat's context.

## Stream one chat

```bash
imsg watch --chat-id 42 --json
```

`--chat-id` is the simplest filter. For more advanced filtering use `--participants`, `--start`, `--end`, all of which mirror [`history`](history.md).

## Resuming from a cursor

For long-lived consumers — agents, sync jobs — store the highest `id` (rowid) from successfully processed new-message events (where `type` is absent) and resume. Edited/unsent updates can refer to older IDs and must not move this cursor backward:

```bash
imsg watch --chat-id 42 --since-rowid 9000 --json
```

`--since-rowid` is exclusive: `9000` means "everything strictly after rowid 9000."

If you omit `--since-rowid` or pass `0`, watch starts at the newest message at the moment of launch. Messages written before then are not replayed; use [`history`](history.md) for that.

ROWID cursors belong to one database generation. After replacing or restoring
`chat.db`, discard cursors from the previous file and choose a starting cursor
for the replacement.

The watcher keeps a bounded queue of 256 eligible messages per stream. Date and
participant filters are applied before queue admission, while the physical scan
cursor still advances across filtered rows. This prevents excluded traffic from
consuming a subscriber's capacity.

## Edited and unsent messages

The database watcher also observes edits and unsends to existing rows. In JSON,
these use the normal message payload with `type: "edited"` or `type: "unsent"`,
plus `edited_at` / `unsent_at` when available. Update the original `id` or `guid`;
these events do not represent newly inserted messages. Human output labels
these rows `[edited]` or `[unsent]`.

Existing mutations are a baseline when watching starts, and ROWID replay does
not replay historical mutations. Refresh `history` after reconnecting or a
buffer overflow. Multiple edits between polls may appear as only the latest
state. See the [JSON contract](json.md#edits-and-unsends).

## Stored edit history

Pass `--edit-history` to include stored per-part versions and withdrawn indices.
Historical text from withdrawn parts is suppressed. The default output omits
this metadata. See [Opt-in edit history](json.md#opt-in-edit-history) for ordering
and missing-timestamp semantics.

## Reactions

By default, tapback events are excluded so the stream stays focused on actual messages. Opt in with `--reactions`:

```bash
imsg watch --chat-id 42 --reactions --json
```

Reaction events extend the message object with:

- `is_reaction` — `true` for tapback events.
- `reaction_type` — `love`, `like`, `dislike`, `laugh`, `emphasis`, `question`, or a custom emoji string.
- `reaction_emoji` — for custom emoji tapbacks.
- `is_reaction_add` — `true` when added, `false` when removed.
- `reacted_to_guid` — the message guid this tapback targets.

## Attachments

```bash
imsg watch --chat-id 42 --attachments --json
imsg watch --chat-id 42 --attachments --convert-attachments --json
```

JSON output and `--attachments` wait up to 15 seconds for a new message's attachment files to appear. This covers downloads that finish after the database row arrives. Later messages stay in row order during that wait. If a file is still unavailable at the deadline, the message is emitted once with `missing: true`; refresh its history later if needed. Text-only human output does not wait.

Attachment metadata is reported the same way as [`history`](history.md). `--convert-attachments` requires `ffmpeg` on `PATH`; see [Attachments](attachments.md).

## Native polls

Native Apple Messages poll creation and vote updates are emitted without a separate flag. Poll vote rows are not tapbacks, so they do not require `--reactions`. When a native created poll has no payload title, watch output uses the same caption backfill as history so `poll.question` can still contain the visible poll question.

```bash
imsg watch --chat-id 42 --json \
  | jq -c 'select(.poll != null) | {id, guid, poll}'
```

Poll rows carry `poll.event` values suitable for routing:

- `imessage.poll.created`
- `imessage.poll.voted`
- `imessage.poll.unknown`

## Debounce

```bash
imsg watch --chat-id 42 --debounce 250ms --json
```

When Messages writes a message, it often follows up with WAL flushes, attachment metadata updates, and `is_from_me` corrections within a few milliseconds. The debouncer collapses those into one stable initial emission per row; later edits and unsends remain separate updates.
If a row appears before its chat metadata resolves, watch retries it briefly and
then drops it fail-closed instead of emitting an empty `chat_id=0` payload that
could look like a direct message.

- CLI default: `250ms`.
- RPC default: `500ms` (RPC's typical caller is an agent more sensitive to outbound echo races).

Lower the debounce if you need lower latency; raise it to give Messages more time to finish related database updates. Debounce controls event-triggered reads, not the rate at which a backlog is delivered.

`--debounce` accepts non-negative durations in `ms`, `s`, `m`, and `h`, including compounds such as `2s500ms`. Bare numbers are seconds. Invalid, non-finite, and out-of-range values are rejected.

## RPC backpressure and overflow

JSON-RPC subscribers can set `buffer_limit` from 1 through 4096 (default 256).
When the first eligible message cannot enter a full buffer, the watcher stops
its file sources and polling. Messages already accepted into the buffer drain,
then RPC emits a terminal `watch.overflow` notification containing
`resume_after_rowid` and reason `buffer_limit_exceeded`.

Resume with that value as the exclusive `since_rowid` for `messages.after` or a
new `watch.subscribe`. The cursor is deliberately conservative: replaying an
inserted message is possible, but skipping the first dropped eligible insertion is not.
Also refresh history to reconcile edits and unsends; a ROWID cursor cannot replay updates.
Cancellation and explicit unsubscribe do not report overflow or a generic
error. Once `watch.unsubscribe` responds, no later notification for that
subscription can appear.

## How it knows when to read

The watcher listens for `kqueue` filesystem events on:

- `~/Library/Messages/chat.db`
- `~/Library/Messages/chat.db-wal`
- `~/Library/Messages/chat.db-shm`
- `~/Library/Messages/`

Whenever any of those files change, the watcher checks for new rows past the cursor and changed mutation stamps on existing rows.
The directory watch lets it detect WAL sidecar creation, deletion, and replacement after
SQLite checkpoints.

## Polling fallback

macOS sometimes drops or coalesces filesystem events — especially under heavy I/O, after sleep/wake, or when Messages rotates the WAL sidecars. Without intervention, a watch session can go silent while the database keeps changing.

`imsg watch` runs a low-frequency poll alongside the event watcher. If the cursor falls behind the actual rowid, the poller catches up and emits the missed rows. You don't configure this — it's always on.
Each fallback poll also refreshes the file watches, so a rotated `chat.db-wal` or
`chat.db-shm` is reopened without needing an external `touch chat.db`.
Once a read advances the cursor, watch continues draining the backlog in bounded batches without waiting for another filesystem event or fallback interval.

Contact names are best-effort metadata in both CLI and RPC watches. The watcher
uses the last available Contacts catalog while a single background refresh runs;
before the first catalog loads, names may be absent. A stalled Contacts read does
not hold up message delivery or unsubscribe. Raw sender handles, message IDs,
original timestamps, and replay cursors are preserved.

This is the fix for the long-standing "watch goes silent after a while" class of bug. See `CHANGELOG.md` 0.6.0 entry.

## URL preview deduplication

When you send a link, Messages writes a "balloon" placeholder row first, then later replaces it once the preview metadata is fetched. Without dedup, watch would emit both. `imsg watch` deduplicates these without dropping unrelated messages from other chats — the dedup is keyed precisely on the balloon update path, not on text similarity.

## Output schema

Each line is a complete JSON object. See [JSON output → Message](json.md#message) for the full field list. For tapback events also see the reaction fields above. For native polls, see [JSON output → Native poll extension](json.md#native-poll-extension).

Lines are flushed immediately when stdout is buffered (e.g. piped through `jq -c`), so downstream consumers don't experience batching artifacts.

## Bridge events

On macOS, `--bb-events` adds typing and alias-removal events written by an
injected bridge:

```bash
imsg watch --bb-events --json
```

Database messages and bridge events are two independently ordered,
best-effort streams sharing serialized stdout. Each source preserves its own
order, but their relative output order has no meaning. Database insertions remain
resumable with `--since-rowid`; reconcile edits and unsends with history. Bridge events start at the event log's current
EOF, have no replay cursor, and are not resumable. The CLI securely provisions
a private empty event log when needed, so it can start before bridge injection
and receive later events. If the log cannot be created or opened, overflows,
fails while reading, or ends, database watching continues normally. RPC
subscriptions never provision this path and remain gated on an active bridge
with an existing readable regular event log. When the database stream ends or
fails, `watch` cancels and awaits the bridge stream before exiting.

Group naming/removal rows are emitted like other new transcript rows, with
`item_type: 2` and a `group_title` string or explicit JSON `null` for removal.
See [Group names](json.md#group-names); `chat_name` describes the current chat
and can lag behind the event.
