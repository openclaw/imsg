---
title: Bridge command reference
description: "CLI commands and IPC details for imsg's optional injected IMCore bridge."
---

This page is the command reference for `imsg` features that run through the injected IMCore bridge. Read [Advanced IMCore](advanced-imcore.md) first for the SIP, library-validation, entitlement, and privacy boundaries.

Most commands take `--chat <guid>`, where a direct chat looks like `iMessage;-;+15551234567` and a group looks like `iMessage;+;chat0000`. Get the exact GUID from `imsg chats --json`, and run `imsg status --json` to inspect the selectors and RPC methods available on the current macOS version.

`imsg launch` verifies readiness through the same v2 queue used by sends, and replaces a helper whose queue does not respond even if its legacy timer is still alive.

`imsg status` probes the running helper before reporting advanced features as available. If the probe times out, text and JSON report the bridge as unresponsive and recommend `imsg launch`. A missing helper, enabled SIP, or a bridge that has not been injected retains its setup diagnostic; a reply error from an older helper is not treated as a timeout.

## Messaging

Send an Apple URL preview. URL mode cannot be combined with text, effects, replies, or files.

```bash
imsg send-rich --chat 'iMessage;-;+15551234567' --url https://imsg.sh
```

Text, attachment, and multipart replies resolve the parent with chat context even when its transcript is not loaded in a Messages window. If the helper cannot derive a native thread for an explicit `--reply-to` / RPC `reply_to`, the send returns `not_started` before dispatch instead of silently sending outside the thread.

Send rich text, a reply, or an attachment:

```bash
imsg send-rich --chat 'iMessage;-;+15551234567' --text "boom" \
  --effect com.apple.MobileSMS.expressivesend.impact \
  --reply-to <message-guid>

imsg send-rich --chat 'iMessage;-;+15551234567' \
  --reply-to <message-guid> --text "here it is" --file ~/Pictures/image.jpg

imsg send-rich --chat 'iMessage;-;+15551234567' --text 'hello world' \
  --format '[{"start":0,"length":5,"styles":["bold"]}]'
```

`--effect` also takes a short name. The bubble effects are `impact` (Slam), `loud`, `gentle`, and `invisibleink`. The screen effects are `echo`, `spotlight`, `balloons`, `confetti`, `love`, `lasers`, `fireworks`, `shootingstar`, and `celebration` or `sparkles` (Celebration). A value that starts with `com.apple.` is sent unchanged.

A format range can also animate its words with one text effect: `big`, `small`, `shake`, `nod`, `explode`, `ripple`, `bloom` and `jitter` are the effects in the Messages picker, and `stretch`, `squish` and `somersault` play on the recipient's device although the picker does not offer them. Effects combine with the other styles; give each animated span its own range, since a range carries one effect. An unknown name leaves the range plain.

```bash
imsg send-rich --chat 'iMessage;-;+15551234567' --text 'that went well' \
  --format '[{"start":10,"length":4,"styles":["bloom","bold"]}]'
```

Formatting and text effects require macOS 15 or newer on the sending Mac, and the recipient sees the animation on iOS 18, iPadOS 18 or macOS 15 and later.

Hand a text to Messages' own Send Later with `--send-at` and an ISO 8601 time up to 14 days ahead. Messages holds the message and delivers it at that time even if `imsg` is no longer running; `imsg scheduled` lists what is waiting. Send Later takes text, formatting and a subject; replies, bubble or screen effects, attachments and rich links are refused before anything is sent. It needs macOS 15 or newer and an iMessage chat. Non-finite dates and helpers that cannot retain the scheduled state are refused before dispatch. Scheduling requires an updated injected helper; restart the helper after upgrading. Older helpers reject the scheduling request instead of sending immediately.

```bash
imsg send-rich --chat 'iMessage;-;+15551234567' --text 'see you at nine' \
  --send-at 2026-01-02T08:30:00-08:00
```

Multipart messages accept a JSON array of text parts:

```bash
imsg send-multipart --chat 'iMessage;+;chat0000' \
  --parts '[{"text":"hi"},{"text":"there"}]'
```

Send regular or audio attachments:

```bash
imsg send-attachment --chat 'iMessage;-;+15551234567' \
  --file ~/Pictures/image.jpg --transport auto
imsg send-attachment --chat 'iMessage;-;+15551234567' \
  --reply-to <message-guid> --file ~/Pictures/image.jpg
imsg send-attachment --chat 'iMessage;-;+15551234567' \
  --file ~/Desktop/audio.caf --audio
```

With `--transport auto`, a normal file can fall back to AppleScript only when
the bridge is unavailable or proves the request was `not_started`. It never
falls back after publication has an uncertain outcome, including timeout,
cancellation, a vanished or claimed request, or a malformed response.
`--audio` and `--reply-to` remain bridge-only.

Send a validated sticker on its own, attach it to an existing bubble part, or place it on that bubble:

```bash
imsg send-sticker --chat 'iMessage;-;+15551234567' \
  --file ~/Pictures/sticker.png
imsg send-sticker --chat 'iMessage;-;+15551234567' \
  --file ~/Pictures/sticker.png --attach-to <message-guid> --target-part 0
imsg send-sticker --chat 'iMessage;-;+15551234567' \
  --file ~/Pictures/sticker.png --attach-to <message-guid> \
  --x 0.9 --y 0.1 --scale 0.5 --rotation 15
```

Stickers are iMessage-only. They accept PNG/APNG, GIF, or JPEG images up to 500 KiB, 618×618 pixels, 100 frames, and 25 million decoded pixels. Standalone sends require `selectors.stickerSend`; attached stickers also require `selectors.stickerAttach`.

`--x` and `--y` place an attached sticker's center as a fraction of the bubble's width and height from its top-left corner, so `0 0` is the top-left corner and `1 1` the bottom-right; values from `-3` to `3` let it hang past the edge. `--scale` multiplies its size from `0.1` to `4`, and `--rotation` turns it clockwise from `-180` to `180` degrees. Each defaults to a centered sticker at its natural size with no rotation. Placement requires `selectors.stickerPlacement`; imsg refuses it against an older helper, which would center the sticker.

For stickers and rich-link images, the bridge rejects pipes, symlinks, and files with extra hard links before reading them. If an image changes during the read, the command reports an error; finish writing the image before retrying.

Bridge tapbacks send and remove the six standard reaction kinds, or any single emoji as a custom emoji reaction. Emoji with a standard kind, such as 👍, send that kind. Custom emoji reactions require `selectors.emojiTapbackMessage`. Use `--part 1` to target the second part of a multipart message, or pass `p:1/<message-guid>` as the message target:

Classic emoji ❤️, 👍, 👎, 😂, ‼️, and ❓ (including presentation-selector variants) send the matching classic tapback for older-device compatibility. Other emoji, including 🤣 and skin-tone variants such as 👍🏽, send as custom emoji tapbacks. Named classic kinds and their text aliases remain supported.

```bash
imsg tapback --chat 'iMessage;-;+15551234567' \
  --message <message-guid> --kind love
imsg tapback --chat 'iMessage;-;+15551234567' \
  --message <message-guid> --kind love --remove
imsg tapback --chat 'iMessage;-;+15551234567' \
  --message <message-guid> --kind 🎉
```

### Editing and unsending self-chat messages

A self-chat can contain both your sent message (`is_from_me: true`) and a received echo (`is_from_me: false`), each with its own GUID. Use the sent copy's GUID for `edit` and `unsend`. The bridge rejects received messages before dispatch, including self-chat echoes, because Messages can silently ignore mutations of those rows. It also rejects a target whose sender ownership cannot be verified.

Bridge send responses identify the newly constructed message even when dispatch is queued. A returned GUID is an acknowledgment, not proof of delivery; an unavailable GUID is returned as an empty string.

## Native polls

Create a poll with a visible caption:

```bash
imsg poll send --chat 'iMessage;-;+15551234567' \
  --question 'Dinner?' --option 'Pizza' --option 'Sushi'
```

Messages does not render the payload title on the poll balloon, so `poll send` follows it with a best-effort caption. Use `--comment` to choose different visible text or `--no-comment` when the caller already sent the context.

The caption *is* the question as far as recipients are concerned, so `poll send` reports whether it landed under `comment` rather than leaving a failure on stderr:

```json
{"messageGuid":"...","comment":{"requested":true,"sent":true,"verified":true}}
{"messageGuid":"...","comment":{"requested":true,"sent":null,"verified":false,"error":"The bridge accepted the caption, but delivery was not confirmed before the verification deadline.","disposition":"may_have_completed","retry_safe":false}}
{"messageGuid":"...","comment":{"requested":true,"sent":false,"error":"...","disposition":"not_started","retry_safe":true}}
{"messageGuid":"...","comment":{"requested":true,"sent":null,"error":"...","disposition":"still_in_flight","retry_safe":false}}
{"messageGuid":"...","comment":{"requested":true,"sent":null}}
{"messageGuid":"...","comment":{"requested":false,"sent":false}}
```

`requested` is false when the caption was suppressed. `sent` is tri-state: `true` means confirmed delivery, `false` means confirmed non-delivery, and `null` means delivery is unknown. The command still exits 0 when only the caption fails or remains unknown because the poll itself did land.

A bridge acknowledgement only proves the transport accepted the send, so `poll send` also looks for the caption's row in the target chat before claiming delivery:

- `sent: true, verified: true`: Messages recorded the row as delivered. The question reached the recipient.
- `sent: false, verified: false`: Messages recorded the caption row as failed. This is confirmed non-delivery, but retry safety is not inferred from the database.
- `sent: null, verified: false`: the row was absent, pending, or only locally sent at the verification deadline. Delivery is unknown because the caption may still arrive or fail later.
- `sent: null` with no `verified` key: the check could not run because there was no readable database or caption GUID. Transport acknowledgement alone is not a delivery claim.
- `sent: false, retry_safe: true`: the transport proved the caption operation did not start. Re-send only the caption text, never the poll.
- `sent: null, retry_safe: false`: the transport reported an uncertain or still-running operation. Do not retry automatically.

When the bridge returns a caption GUID, `comment.message_guid` identifies that separate message. Use RPC `message.send_status` with this GUID to check an unresolved caption later; do not use the poll GUID or assume the caption is a threaded reply.

CLI output waits for the caption send attempt (the existing bridge send timeout is 150 seconds), then polls delivery for up to eight seconds. These are separate waits, not an end-to-end deadline. A slow or offline recipient can leave delivery unknown at the deadline.

Only `retry_safe: true` authorizes a caption retry. Never infer retry safety from `sent`, `verified`, or human-readable `error` text.

Vote or remove a vote with one option selector:

```bash
imsg poll vote --chat-id 42 --poll <poll-guid> --option-index 2
imsg poll unvote --chat-id 42 --poll <poll-guid> --option-index 2
```

Poll creation requires `selectors.pollPayloadMessage`. Voting requires `selectors.pollVoteMessage` and the matching RPC capability reported by `imsg status --json`.

## Extension balloons

Send a balloon for a third-party iMessage app extension:

```bash
imsg send-balloon --chat-id 42 \
  --balloon-id com.apple.messages.MSMessageExtensionBalloonPlugin:ABCDE12345:com.example.app.messages \
  --url-file payload.url --app-name Example --summary 'Approve the import?'
```

The extension reads `--url` (`data:` or `https:`) from `MSMessage.url`. Recipients without the extension see `--summary`. `--chat` takes a chat GUID or identifier; use `--chat-id` for a rowid.

To update the balloon in place, send again with the `--session` printed by the first send and `--replace <guid>`; Messages collapses the update into the original bubble. The replaced balloon must be in the chat, sent by you, and from the same extension. The session is not checked, so a wrong `--session` can leave a stray bubble.

Apple's system extensions and `com.apple.` bundles are refused, but imsg cannot check that you own the extension: this can deliver a URL to any third-party extension the recipient has installed, and the app name, caption and summary can imitate any app. Sending requires `selectors.extensionBalloonMessage`.

## Message and chat mutation

Mutate an existing message:

```bash
imsg edit --chat 'iMessage;-;+15551234567' \
  --message <message-guid> --new-text "actually..."
imsg unsend --chat 'iMessage;-;+15551234567' --message <message-guid>
imsg delete-message --chat 'iMessage;-;+15551234567' --message <message-guid>
imsg notify-anyways --chat 'iMessage;-;+15551234567' --message <message-guid>
```

`delete-message` moves the message to Recently Deleted, including messages older than the loaded
transcript. Tapbacks and unsent messages can't be deleted and return an error. If the
requested message has no transcript entry of its own, deletion is refused; a containing
thread or parent message is never used as its replacement.

Manage chats and participants:

```bash
imsg chat-create --addresses '+15551111111,+15552222222' --name 'Crew' --text 'gm'
imsg chat-name --chat 'iMessage;+;chat0000' --name 'Renamed'
imsg chat-photo --chat 'iMessage;+;chat0000' --file ~/Pictures/group.jpg
imsg chat-add-member --chat 'iMessage;+;chat0000' --address +15553333333
imsg chat-remove-member --chat 'iMessage;+;chat0000' --address +15553333333
imsg chat-leave --chat 'iMessage;+;chat0000'
imsg chat-delete --chat 'iMessage;+;chat0000'
imsg chat-mark --chat 'iMessage;+;chat0000' --read
```

Leaving a group supports both the older `leaveChat` and current `leave` IMCore
selectors. The helper refuses conversations that Messages identifies as a direct
chat or does not allow you to leave.

`chat-photo` clears the photo when `--file` is omitted. `chat-mark` also accepts `--unread`. `chat-create` creates iMessage chats; SMS sending remains available through the standard `imsg send --service sms` path.

Group-photo files use the same secure staging as other attachments. The source must be a regular file reached without symlink components, and the calling process needs write access to `~/Library/Messages/Attachments/imsg/`. If macOS denies staging, grant the caller Full Disk Access as described in [Permissions](permissions.md), then restart it. Clearing a photo does not stage a file.

`chat-create` can create handles for previously uncontacted phone numbers and email addresses through the active iMessage account. Every recipient is IDS-checked before creating the chat; an unreachable or unresolved address fails the whole request instead of silently creating a smaller group. No Messages.app recipient-field warm-up is needed. See [chat creation](chats.md#create-an-imessage-chat) for errors and optional name/message behavior.

`chat-add-member` uses the same handle creation and IDS check. An unreachable or unresolved recipient is rejected before Messages sends a group invitation.

`chat-delete` prefers Messages' Recently Deleted operation when available. Older
systems retain the legacy deletion paths, which may remove the chat permanently.
The response's `method` identifies the selector used; a failed Recently Deleted
operation is reported without retrying through a permanent-removal path.

### Guarded exact actions

For callers that must never act on the wrong chat or act twice, the v2 queue
also accepts seven guarded actions: `mark-chat-read-exact`,
`mark-chat-unread-exact`, `delete-chat-recoverable-exact`,
`delete-message-exact`, `tapback-exact`, `send-reply-exact` and
`edit-message-exact`. They take the parameters of their ordinary counterparts
plus:

- `helperInstanceId`: the `helper_instance_id` from `status`. It changes
  whenever the helper activates, so a request meant for an earlier helper is
  refused.
- `chatGuid`: the exact service-qualified GUID of an existing chat. Guarded
  actions never resolve a handle or bare identifier and never create a chat.
- `expectedParticipants`: the chat's exact participant handle IDs. Any
  difference refuses the request.

The envelope must contain the integer `"v": 2` for guarded actions. For every
v2 request, the envelope `id` must match the filename stem in `in/<id>.json`.
Guarded actions require a UUID and use that ID to locate the permit.

Message-targeted actions require the target (`messageGuid`, or
`selectedMessageGuid` for `tapback-exact` and `send-reply-exact`) to be stored
in that chat. `send-reply-exact` requires a plain reply. It refuses `sendAt`,
`richLinkPreview`, enabled `ddScan`, an unresolved thread, or a built message
that does not carry the resolved thread identifier.
`delete-chat-recoverable-exact` only moves the chat to Recently Deleted and
never falls back to permanent removal.

Check `guarded_actions` and `guarded_action_names` in `status` before publishing.
The guard root and request directory must belong to the helper user, have
exact mode `0700` and have no symlink components. The helper checks the root
again on each status request and both directories before entry. An unsafe
root makes `guarded_actions` false while ordinary v2 requests continue to work.

Before publishing, create one `.imsg-rpc/guard/<id>/permit`. The caller can
cancel by renaming `permit` to `revoked`. The helper renames `permit` to
`entered`. Both use `renamex_np` with `RENAME_EXCL` in the same directory,
so only one can win. Never recreate a permit or reuse an ID.

The successful rename to `entered` determines the failure disposition. The
helper syncs the directory before calling IMCore. On success, `data.method`
and `data.helper_instance_id` identify the selector and helper. On failure,
`delivery_disposition` is at the top level, along with `method` and
`helper_instance_id` if this attempt entered.

- `not_started` means the helper refused before entry and could rule out
  prior entry. The helper leaves any remaining permit untouched.
- `may_have_completed` covers failures after entry, including a directory
  sync failure that prevents dispatch, replay of an entered ID, and inability
  to inspect prior entry. Reconcile the outcome before attempting another action.

## Account and identity

Inspect the active account, local history, and address capabilities:

```bash
imsg account
imsg account --local
imsg whois --address +15551234567 --type phone
imsg whois --address +15551234567 --local
imsg nickname --address +15551234567
imsg nickname --address +15551234567 --local
```

`nickname --json` reads the correspondent's shared Messages Name & Photo through
the bridge. Its result includes `address`, `has_nickname`, and the existing
`description`. When available, it also includes `first_name`, `last_name`, and
`display_name`. A downloaded avatar adds `avatar_path` and, when supported,
`avatar_is_sensitive`. Missing or unavailable fields are omitted; `avatar_path`
is a local Messages cache path, not an image download. `--local` continues to
return your AddressBook label instead.

Inspect or explicitly share the local Messages Name & Photo:

```bash
imsg name-photo status --chat 'iMessage;-;+15551234567'
imsg name-photo share --chat 'iMessage;-;+15551234567'
imsg name-photo set --first-name Ada --photo ~/Pictures/ada.jpg --sharing on
```

`status` reports whether Messages would offer its native sharing action; it is not a durable record of prior sharing. `share` discloses the local profile to every chat participant and reports a request, not a delivery receipt. Call it only after explicit user confirmation of the destination. `set` replaces that local profile and reports `stored: true` once Messages holds the new record; use `share` to push it into a chat.

## Messages in iCloud

Check the Messages in iCloud sync state, or start a sync:

```bash
imsg icloud status
imsg icloud sync
```

`sync` starts a user-initiated Messages in iCloud sync, which pulls down messages and deletions made on your other devices. It returns as soon as Messages accepts the request; run `status` until `syncing` is false and `last_sync_at` has advanced to see when it finishes. Messages refuses these calls from outside Messages.app, so they always go through the bridge. `status` requires `selectors.icloudSyncStatus` and `sync` requires `selectors.icloudSync`; without them the command fails instead of reporting a sync that never started.

## Live bridge events

Merge bridge-pushed typing and alias events into the normal watch stream:

```bash
imsg watch --bb-events --json
```

This combines two independently ordered best-effort sources on serialized
stdout. Bridge events begin at the current event-log EOF and are non-resumable;
there is no ordering guarantee relative to database messages. RPC clients can
subscribe separately with `bridge.events.subscribe` and cancel its shared
subscription ID with `watch.unsubscribe`.

`started-typing` and `stopped-typing` follow the typing indicator in a chat's
Messages transcript: they report other participants, not the local account,
and carry only `data.chatGuid`.

## IPC layout

The bridge uses a UUID-keyed request queue so concurrent CLI invocations cannot overwrite one another:

```text
~/Library/Containers/com.apple.MobileSMS/Data/
  .imsg-bridge-ready          PID lock set while injection is live
  .imsg-rpc/in/<uuid>.json    atomically published requests
  .imsg-rpc/out/<uuid>.json   per-request responses
  .imsg-rpc/guard/<uuid>/     single-use permits for guarded actions
  .imsg-events.jsonl          inbound asynchronous events
```

Set `IMSG_BRIDGE_LEGACY_IPC=1` only when debugging against an older, unrebuilt helper that still uses the single-file IPC path.

## Delivery outcomes and retry safety

The v2 client classifies failed mutations from queue ownership, using monotonic
deadlines:

- An unpublished request, or an unclaimed request that the client atomically
  owns and removes before a final empty response check, is `not_started` and
  retry-safe.
- A `.processing.<pid>` claim or an unreadable inbox is `still_in_flight`.
  Files are preserved.
- A published request that vanished without a response is
  `may_have_completed`.

The bridge accepts string response IDs and legacy integer IDs; fractional,
non-finite, or out-of-range numeric IDs are rejected as malformed responses.

Malformed or unreadable responses after publication are also uncertain. The
legacy single-file command timeout is always `still_in_flight` because it has
no per-request claim proof. Never automatically retry a bridge mutation unless
the typed disposition is `not_started`; human-readable error wording is not a
retry contract.
