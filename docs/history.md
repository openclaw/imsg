---
title: History
description: "Read message history from one chat with optional date, participant, and attachment filters."
---

`imsg history` reads messages from a single chat, newest first. Messages with equal timestamps are ordered by descending row ID before applying the limit.

In human-readable output, message bodies keep tabs and line breaks. Names and attachment labels stay on one line. Other control characters appear as printable Unicode codes such as `\u000d`. Use `--json` to read the original values.

## Basic read

```bash
imsg history --chat-id 42 --limit 50
imsg history --chat-id 42 --limit 50 --json | jq -s
```

`--limit` defaults to 50 and applies *after* filters. So `--limit 20 --start ...` returns up to 20 messages from inside the date window, not 20 messages globally then date-filtered.

## Date windows

```bash
imsg history --chat-id 42 \
  --start 2026-05-01T00:00:00Z \
  --end   2026-05-06T00:00:00Z \
  --json
```

Both bounds accept ISO 8601 with explicit timezone. Either bound is optional.

Dates outside the range of Messages' integer timestamps remain valid query bounds. For example, an end date in year 9999 includes all stored dates, while a start date in that year returns no messages.

```bash
# Everything since May 1st.
imsg history --chat-id 42 --start 2026-05-01T00:00:00Z --json

# Everything before May 6th.
imsg history --chat-id 42 --end 2026-05-06T00:00:00Z --json
```

## Participant filters

For group chats, narrow to messages from specific people:

```bash
imsg history --chat-id 42 --participants "+14155551212,jane@example.com" --json
```

Match is on the message's `sender` (raw handle), not the resolved contact name. Pass a comma-separated list.

For both `history` and `watch`, omit `--participants` to include everyone. Each occurrence needs at least one handle. A missing, blank, or comma-only value exits with status 1 before opening the database.

## Attachments

JSON history always includes attachment metadata: filename, UTI, MIME type, byte count, and resolved on-disk path. `--attachments` also displays attachments in human-readable output:

```bash
imsg history --chat-id 42 --attachments --json
```

`--convert-attachments` additionally exposes model-friendly variants when `ffmpeg` is available — CAF audio → M4A, GIF → first-frame PNG. See [Attachments](attachments.md).

## Recovering text from attributed bodies

Some Messages rows store rich text in a binary `attributedBody` column with the plain `text` column empty. `imsg history` decodes the typed-stream payload (including UTF-16LE BOM bodies) and surfaces the recovered text in the standard `text` field. No flag needed; this is on by default.

Typed-stream decoding preserves Unicode and leading line breaks, including long messages. Truncated or malformed typed-stream bodies produce empty text instead of binary archive bytes. Sticker, link-preview, and attachment-only rows may also have no text.

## Reactions in history

Tapback rows (`Liked "..."`, `Loved "..."`, etc.) are hidden from `history` output by design. They'd otherwise duplicate every reacted message. To see tapbacks, use [`imsg watch --reactions`](watch.md#reactions); the live stream surfaces add and remove events with `is_reaction`, `reaction_type`, and `reacted_to_guid`.

Current reaction snapshots use the same add/remove rules in history and watch. Changes are applied in database timestamp order, then row ID order when timestamps tie.

## Native polls

Native Apple Messages polls are decoded when Messages stores them as the Polls extension balloon (`com.apple.messages.Polls`). Creation rows include `poll.kind == "created"` with the question and options when available. Native poll payload titles are often empty because Messages shows the question as a separate caption row; imsg backfills an empty created-poll `question` from the earliest clean caption that replies to the poll. Vote update rows include `poll.kind == "vote"` and `poll.original_guid` pointing back to the poll message. Their `poll.votes` array is the participant's full selected-option snapshot, not necessarily the option that changed.

```bash
imsg history --chat-id 42 --json \
  | jq -c 'select(.poll != null) | {id, guid, poll}'
```

Unknown or changed Polls payload variants are still emitted with `poll.kind == "unknown"` and raw-safe metadata. `imsg` does not emit the private raw payload bytes.

Native poll creation is available through the bridge:

```bash
imsg poll send --chat 'iMessage;-;+15551234567' \
  --question 'Dinner?' \
  --option 'Pizza' \
  --option 'Sushi'
```

You can also use `--chat-id <id>` from `imsg chats`. Because Messages does not
render the poll title on the balloon, `poll send` sends `--question` as a
best-effort plain caption message right after the poll. Use `--comment` to show
different visible text while keeping `--question` as the poll payload title.

Cast a vote using one selector. The index is 1-based; `imsg` resolves it to the
poll's stable option identifier before sending:

```bash
imsg poll vote --chat-id <id> --poll <poll-guid> --option-index 2
```

Option updates remain part of the original poll. Selective unvote reads the newest outbound vote across the original and its update messages, preserving other selected options. An empty newest snapshot means all selections were removed.

On macOS 26.4, use imsg 0.12.2 or later. Earlier builds could create a local
vote row without the Polls payload, so the recipient's poll did not update.

### Manual native poll test plan

1. Create a native poll in Messages from an iPhone or Mac.
2. Run `imsg history --chat-id <chat-id> --json | jq -c 'select(.poll != null) | {id, guid, poll}'` and verify the creation row has `poll.kind == "created"` with decoded question/options.
3. Vote on the poll from another participant/device.
4. Run `imsg watch --chat-id <chat-id> --json | jq -c 'select(.poll != null)'` while the vote happens, or re-run history, and verify the vote row has `poll.kind == "vote"`, `poll.original_guid` set to the original poll GUID, and `poll.votes` containing the participant's current selected options.
5. Send a poll with `imsg poll send --chat-id <id> --question "..." --option "A" --option "B"` and verify it renders as a native Messages poll on iOS/macOS with the question visible as the plain caption below it.
6. Vote with `imsg poll vote --chat-id <id> --poll <poll-guid> --option-index 2`, then verify the new row has `poll.kind == "vote"`, the original GUID, and the selected option.
7. If Apple changes the private Polls payload shape, verify the row still emits `poll.kind == "unknown"` with metadata and no raw payload bytes.

## Stored edit history

Pass `--edit-history` to include stored per-part versions and withdrawn indices.
Historical text from withdrawn parts is suppressed. The default output omits
this metadata. See [Opt-in edit history](json.md#opt-in-edit-history) for ordering
and missing-timestamp semantics.

## Performance

JSON history batches attachment and reaction lookups in one pass per request, so large `--limit` values stay cheap. Reading 1000 messages with `--attachments --json` is bound by SQLite, not by per-row queries.

For very large reads, prefer streaming through `jq` rather than buffering the whole result:

```bash
imsg history --chat-id 42 --limit 5000 --json \
  | jq -c 'select(.is_from_me == false)' \
  > inbound.ndjson
```

## Message object

See [JSON output](json.md#message) for the canonical schema. Core fields include:

`id`, `chat_id`, `chat_identifier`, `chat_guid`, `chat_name`, `participants`, `is_group`, `guid`, `sender`, `is_from_me`, `text`, `created_at`, and `attachments`.

Optional fields such as `reply_to_guid`, `destination_caller_id`, and `sender_name` appear when available. Native polls include `poll`. Standalone reaction events appear in `watch --reactions`; history may include a `reactions` snapshot on the message they target.

## Skip contact lookups

Pass `--no-contacts` to skip loading Contacts when you only need raw phone numbers or email addresses. This avoids the per-process address-book enumeration cost, including for `--json` output. Names stored in the Messages database itself are unchanged.

```bash
imsg history --chat-id 42 --no-contacts --json
```

## Edits and unsends

History returns the current text of edited messages, with optional `edited_at`
and `unsent_at` timestamps in JSON. Retracted messages remain identifiable by
ID/GUID but have empty text, attachments, and reactions. Human output marks them
`[edited]` or `[unsent]`. The source database must expose the mutation columns;
older database schemas keep their existing output. See the [JSON contract](json.md#edits-and-unsends).

Group naming events retain their historical name. Human output shows
`[group named "…"]` or `[group name removed]`; JSON exposes schema-aware
`item_type` and `group_title` fields. See [Group names](json.md#group-names).
