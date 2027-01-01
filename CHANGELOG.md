# Changelog

## Unreleased

- Build imsg without modifying the PhoneNumberKit checkout. On macOS, imsg follows executable symlinks to find the packaged phone number metadata.
- Keep names and attachment labels on one line and show control characters as printable codes. Message bodies retain tabs and line breaks, and decoded JSON values stay the same.

- Report new messages promptly on Macs with a long history. `watch` checked every stored message for edits before it looked for new ones, and `history --json` and RPC `messages.history` read every reaction in full. Edits and unsends of older messages are now checked in the background, so they can arrive after newer messages.

## 0.22.3 - 2026-12-22

**Highlights:** `history` and `watch` showed everyone’s messages when `--participants` was empty (since 0.1.0) or lacked a value (since 0.2.0). Since 0.5.0, `typing --duration ""` started an indicator without a time limit. Both now fail before the command runs.

- Reject missing or blank CLI values before running commands. An empty `--participants` could expose everyone’s messages in history or watch, and an empty typing duration could start an indicator without a time limit. Help takes priority over missing values. Negative numbers and text such as `--text "- milk"` work with a space.

- In scripts, omit optional flags instead of passing empty values. To restrict results, pass at least one participant. To limit typing, pass a duration such as `--duration 5s`. Only `chat-name --name ""` and `name-photo set --last-name ""` still clear their fields (#490).

- Use `--rotation -15` for a negative angle. If the text itself is a flag, use `--text=--help` to send it literally (#491).

- Show the full Homebrew install command on narrow phones (#488). The README banner and sample output first shipped in 0.22.2 (#486).

- Check that changing an attachment’s size invalidates its cached conversion even when the timestamp stays the same. Thanks @vincentkoc (#487).

## 0.22.2 - 2026-12-22

**Highlights:** Listing 500 synthetic chats with contact names over RPC took 53 ms, down from 12.9 s (median of five warm requests on one Mac). Revoking Contacts access still takes effect on the next request.

- Batch Contacts lookups for chat lists, history and search so polling checks authorization once per warm page while still honoring revocation on the next request. Thanks @Vesely (#475).

- Point copied database open failures to path and SQLite snapshot checks, and document how to make a portable backup with committed WAL changes.

- Refresh phone number metadata to 9.0.46 with PhoneNumberKit 5.1.1.

- Keep long field names and notes visible in reference tables on narrow screens.

- CI: wait seven days before Dependabot proposes routine GitHub Actions updates.

## 0.22.1 - 2026-12-21

**Highlights:** Recover deleted direct chats safely when the service has a single account, restore group leave and Name & Photo on macOS 26, and patch Node.js in the build tools for CVE-2026-143945.

- Recover deleted direct chats without a stored account only through the service's sole account, retain that account for receipt verification, and refuse ambiguous recovery before SMS fallback. Fixes #426; thanks @jacketlabs (#427).

- Support current group-leave selectors and the macOS 26 Name & Photo avatar initializer, while refusing non-leavable chats and unknown avatar APIs. Thanks @niXta1 (#429).

- Read long bridge events without repeatedly scanning the unfinished line in watch and RPC subscriptions.

- Shrink Linux release downloads by stripping debug data from the archived executable. Local builds retain their debug information.

- Update phone number metadata with PhoneNumberKit 5.1.0 and use SQLite.swift 0.18.0 with SQLite 3.54.0 on Linux.

- Refresh the docs and CI runtime to Node 26.15.1, setup-node to 7.2.0, and Linux builds to Swift 6.4.4.

- Development: use the small AWS Crabbox class and automatic root disk sizing for routine checks.

Thanks to @vincentkoc for the event reader, Linux archive, and CI improvements (#433, #431, #455) and @joshavant for the Node.js security update (#432).

## 0.22.0 - 2026-12-09

**Highlights:** Send grouped multipart messages and third-party app balloons, schedule Send Later, inspect edit history, and embed the RPC server in Swift hosts.

- Send ordered text and file parts as one grouped iMessage with `send-multipart` / `send.multipart`, preparing all attachments before dispatch and refusing incompatible helpers (#397, thanks @brite-openclaw).

- Send balloons for a third-party iMessage app extension with `send-balloon` or `send.balloon`, and update one in place with `--session` and `--replace`. Apple's system extensions are refused (#415, thanks @srice08).

- Schedule a text with Messages' own Send Later: `imsg send-rich --send-at <ISO 8601>` holds the message in Messages and delivers it at that time, up to 14 days ahead, with verified persistent body data and schedule state, and safe refusal by older helpers (macOS 15+) (thanks @abhaymettu).

- Animate words with Messages text effects: a `--format` range may name `big`, `small`, `shake`, `nod`, `explode`, `ripple`, `bloom` or `jitter`, and also `stretch`, `squish` or `somersault`, which Messages plays but its picker hides (macOS 15+) (thanks @abhaymettu).

- Add opt-in per-part edit history and withdrawn indices to history, watch, and RPC, suppressing historical text from withdrawn parts (#393, thanks @privatenumber).

- Add `imsg icloud status|sync` and the `icloud.status` / `icloud.sync` RPC methods to read and start a Messages in iCloud sync through the bridge, advertised by the `icloudSyncStatus` and `icloudSync` helper selectors (#382) (thanks @thurstonsand).

- Export the in-process `IMsgRPC` library with a one-shot server, injectable output, and unchanged CLI protocol. Thanks @azuretek! (#352, #353)

- Query IDS before deciding whether a first-contact recipient supports iMessage, with bounded waits, exact destination matching, and cache-only compatibility for older systems (#416, thanks @thurstonsand).

- Preserve group naming and name-removal events in history, watch, and RPC with schema-aware `item_type` and `group_title` metadata (#372, thanks @logananderson).

- Allow headless agents to opt into the read-only AddressBook fallback with `IMSG_CONTACTS_SOURCE=addressbook`, while preferring authorized Contacts.framework access (#389, thanks @privatenumber).

- Add `database-check --db /absolute/path` to verify a readable Messages schema without reading conversations, resolving contacts, or probing the bridge (#412, thanks @sivanaharonmicrosoft).

## 0.21.2 - 2026-12-05

**Highlights:** Keep the bridge responsive after unsafe replies, wait for downloading watch attachments, and verify CI tool downloads with a pinned checksum.

- Keep the bridge helper running when a reply targets a retracted message or a poll vote: text replies are refused as retry-safe `not_started` failures, and a request whose handler raises gets an uncertain error so later bridge requests keep running (#408, thanks @veteranbv and @josephcrivello).

- Wait up to 15 seconds for downloading attachment files before emitting new attachment-enabled watch messages, preserving order and a bounded missing-file fallback (#407, thanks @prashantkamani).

- Probe the v2 request queue before reusing an injected helper, so a responsive legacy timer cannot hide a stuck send queue (#408, thanks @josephcrivello).

- Update Commander to 0.3.1 and PhoneNumberKit to 5.0.16, and verify the pinned SwiftLint archive checksum before CI installation.

- Use the shared Crabbox skill for maintainer proof instead of a vendored workflow copy; document installation and preserve repository approval rules.

## 0.21.1 - 2026-11-15

**Highlights:** Restore tracked SMS and RCS delivery, verify recovered attachment receipts, and read custom emoji reactions accurately.

- Require an exact persisted outgoing GUID before `send.tracked` reports success; rewritten or missing identities now remain retry-unsafe uncertainty (#385, thanks @thurstonsand).

- Keep `send.tracked` message GUIDs in Apple's uppercase form, so tracked sends to SMS and RCS chats are delivered instead of staying unsent with error 4 (#390, thanks @thurstonsand).

- Recover stale direct-chat attachment targets and verify receipts in the recovered account-bound conversation without accepting conflicting matches (#388, #394, thanks @lockhartheavyindustries and @sukhdeepjohar).

- Read custom emoji reactions from `message.associated_message_emoji` when the column is present, falling back to the summary text only when it is missing or empty (#392, thanks @tahodev and @privatenumber).

- Report AppleScript send error numbers with an ASCII minus, so delivery results no longer carry U+2212 under locales such as sv_SE (thanks @niXta1).

- Report pre-dispatch rich-link refusals as retry-safe `not_started` failures (#387, thanks @SebTardif).

- Update PhoneNumberKit to 5.0.14 with phone-number metadata 9.0.43, and refresh the pinned CodeQL action.

## 0.21.0 - 2026-11-05

**Highlights:** Mention people in rich messages, position stickers on message bubbles, and explicitly set your Messages Name & Photo, with fixes for typing events, subjects, delivery verification, and recoverable deletion.

Mentions (#365), sticker placement (#366), and Name & Photo setters (#377) are fixture-tested; no live sends or account identity changes were performed to verify these features.

- Explicitly replace the account-wide Messages Name & Photo with `name-photo set` or `contacts.setNamePhoto`, with capability checks and no automatic identity changes (#377, thanks @kilianc).

- Place attached stickers on message bubbles with bounded position, scale, and rotation controls in the CLI and RPC (#366, thanks @kilianc).

- Mention people in RPC `send.rich` and `send.multipart` text with validated UTF-16 ranges and explicit bridge capability checks (#365, thanks @kilianc).

- Update PhoneNumberKit to 5.0.13.

- Prefer recoverable chat deletion through Messages’ Recently Deleted operation, without falling back to permanent removal after a failed recoverable deletion (#381, thanks @thurstonsand).

- Load older messages into the transcript before deleting every part, and refuse unsupported reactions and unsent placeholders before dispatch (#379, thanks @logananderson).

- Emit incoming typing events when the chat transcript's typing indicator appears or disappears (#378, thanks @logananderson).

- Preserve subjects on standalone messages and threaded replies with the current IMCore item setter (#376, thanks @webmasu).

- Allow rich links in unified chats with stale service labels while retaining the helper's live iMessage service check (#375, thanks @webmasu).

- Preserve the configured bridge readiness timeout when installing or replacing the login agent (#374, thanks @webmasu).

- Pin Swift CodeQL tracing to macOS 26 while retaining Xcode 27 for normal build and test jobs.

- Verify sent messages in unified chats with stale service labels while requiring receipts from the effective iMessage or SMS/RCS service (#373, thanks @webmasu).

- Detect complete unsends stored as retracted message parts, keeping watch, history, and RPC content suppression consistent (#371, fixes #370, thanks @logananderson).

- Schedule weekly CodeQL main scans while retaining PR and manual analysis.

## 0.20.0 - 2026-10-26

**Highlights:** Send Shooting Star and the corrected Balloons, Love, and Celebration screen effects, and safely retry attachment or sticker sends refused before dispatch.

- Send Apple's identifiers for the `balloons`, `love`, and `celebration` screen effects, which previously sent identifiers Messages does not recognize and played nothing, and add `shootingstar` for Shooting Star (#368, thanks @kilianc).
- Report `send.sticker` and `send.attachment` refusals before dispatch as retry-safe `not_started` failures instead of unknown delivery outcomes (#367, thanks @kilianc).

## 0.19.1 - 2026-10-22

**Highlights:** Keep the IMCore bridge injected across reboots with an opt-in login agent, report your own account as the sender of outgoing 1:1 messages, and stop the bridge debug log from growing without bound.

- Rotate the injected helper's `.imsg-bridge.log` at 8 MiB to `.imsg-bridge.log.1`, matching the event log, so long-running Messages hosts no longer accumulate gigabytes of handler tracing (#362).
- Report your own account instead of the recipient as `sender` on outgoing 1:1 messages, reactions, and reaction events, and match `--participants` against that same sender (#358, thanks @regaw-leinad).
- Add an opt-in bridge login agent with `imsg launch --install-agent` to restore injection after reboots and periodically repair missing or stale helpers, with configurable intervals and bounded logs (#363).

## 0.19.0 - 2026-10-21

**Highlights:** Send custom emoji tapbacks through capable bridge helpers, and observe edited and unsent messages through the read-only database interface.

- Send and remove custom emoji tapbacks while mapping the six classic emoji, including presentation-selector forms, to classic tapbacks for older-device compatibility; preserve multipart targeting (#348, #332, thanks @logananderson).
- Report edited and unsent messages in `watch`, history, and read RPC payloads with optional mutation timestamps; return current edited text and clear unsent content (#340, thanks @hyprsh).
- Upgrade SQLite.swift to 0.17.0 and require Swift 6.1 for macOS source builds; migrate SQLite error handling and retain macOS 14 compatibility (#359).

## 0.18.0 - 2026-10-20

**Highlights:** Skip contact enumeration with `--no-contacts`, get more accurate SSH contact names and reply metadata, and receive clear errors for unsupported edits and unsends.

- Add `--no-contacts` to `chats` and `history` to skip contact enumeration when raw handles suffice (#342, thanks @theanhgen).
- Reject edits and unsends targeting received messages, including self-chat echoes, instead of reporting a silent no-op; direct callers to the sent copy (#350, thanks @dwalthour).
- Stop reporting ordinary messages as replies to the previous row; keep reply GUIDs aligned with their quoted thread parent (#347, thanks @logananderson).
- Prefer primary contacts over child-delegate sources for duplicate handles in SSH AddressBook lookups while retaining child-only contacts (#328, thanks @taklung).
- Name the rejected `--dylib` path in launch errors instead of listing automatic discovery paths that were not tried (#334, thanks @azuretek).
- Update the Linux CSQLite dependency to 3.53.4.
- Move macOS CI and release preflight to Xcode 27 runners while retaining macOS 14 compatibility and verifying Intel binaries under Rosetta.
- Pin the shared Swift CLI release workflow to 1.11.8 so Linux release builds trust the exact container checkout and retain the dependency-lockfile drift check.

## 0.17.0 - 2026-10-16

**Highlights:** Read structured shared names and avatar metadata with `nickname --json`, and get faster chat unread counts.

- Return structured shared names and downloaded avatar metadata from `nickname --json`, preserving the existing description and omitting unavailable fields (#339, thanks @logananderson).
- Speed up chat unread counts by traversing the unread index before chat membership, while preserving query planning for copied databases without that index (#342, thanks @theanhgen).
- Update the CI and documentation-test Node runtime to 26.12.0 and the GitHub App token action to 3.3.0.
- Add an Actions release dry run that builds both platforms, checks the macOS 14 minimum on every slice, and preflights notarization without creating a tag or publishing.

## 0.16.0 - 2026-10-11

**Highlights:** Read exact chat identity and participants with the new `chats.get` RPC, and preserve attachment caption formatting.

- Add read-only `chats.get` RPC for exact chat identity and participant metadata without enumerating messages or using the bridge (#338, thanks @hannesrudolph).
- Preserve attachment caption text without adding a trailing blank line, keeping formatting and file parts intact (#336, thanks @logananderson).
- Update PhoneNumberKit to 5.0.12 with phone-number metadata 9.0.41 and actions/setup-node to 7.1.0.
- Reject macOS release artifacts whose deployment target exceeds the documented macOS 14 minimum.

## 0.15.10 - 2026-09-30

**Highlights:** Reliable attachment receipts, unloaded reply targets, and exact group sends.

- Wait for attachment-only AppleScript receipts to join the intended chat, match the unique staged file, and preserve retry-unsafe uncertainty when verification times out (#322, thanks @lockhartheavyindustries).
- Materialize unloaded reply parents with chat context, preserve existing thread identifiers without rendered items, and reject unresolved explicit text replies before dispatch (#323, thanks @schjonhaug).
- Resolve bare group identifiers exactly in bridge sends, including database-unavailable sends, and report missing chats as safe pre-dispatch failures (#324, thanks @hyprsh).
- Confirm sent text across canonically equivalent Unicode forms, including accented and mixed-normalization text (#320, #321, thanks @privateloris and @goutamadwant).
- Update PhoneNumberKit to 5.0.11 with phone-number metadata 9.0.40.

## 0.15.9 - 2026-09-24

**Highlights:** Restored standard Tapback navigation on macOS 27 with verified conversation focus and picker controls.

- Fix standard `react` navigation on macOS 27 by opening the chat identifier directly and requiring an enabled Tapback picker button; remove ambiguous name searches and blind number/Return keystrokes (#311, thanks @cryptosmithio).

## 0.15.8 - 2026-09-22

**Highlights:** Fixed phone-input normalization denial of service, truthful Tapback results, and standalone Linux archives.

0.15.7 was not published because its Linux archive failed to link; its frozen tag is retained.

- **Security:** Update PhoneNumberKit to 5.0.10 to fix quadratic phone-input normalization and enforce its input-length limit (GHSA-3q4f-3hg9-9565).
- Stop `react` reporting success for no-op UI automation by confirming a new outgoing tapback in the requested chat; document live-chat and message-targeting limitations (#311, thanks @cryptosmithio).
- Build complete static Linux archives with SwiftPM’s native backend, locate build products through SwiftPM, and verify packaged resources in Ubuntu without Swift installed.

## 0.15.6 - 2026-09-17

**Highlights:** Visible native reply bubbles, responsive message watches, and reliable injected-helper upgrades.

- Keep outgoing native threaded replies visible in Messages, preserve threading through older message constructors, and verify native text/multipart construction in CI (#306, thanks @gennadyclaw).
- Keep CLI/RPC watch delivery and RPC status responsive during stalled Contacts reads by refreshing optional contact names in the background (#307, thanks @KlingMedia).
- Preserve the synchronous and asynchronous no-argument `MessagesLauncher.ensureRunning` function signatures for existing library clients.
- Reject malformed numeric bridge response IDs instead of crashing or truncating them, preserving uncertain delivery errors for sends.
- **Compatibility:** Replace stale injected helpers under the launch lock after an upgrade, report helper versions and mismatches in `status`, and generate matching helper/CLI versions for standalone builds. `imsg launch --force` relaunches unconditionally (#301, thanks @dkattan).

## 0.15.5 - 2026-09-14

**Highlights:** Release executables no longer crash on phone metadata lookups through symlinks, distant date filters no longer crash, and group-photo staging is secure (thanks @SebTardif).

- Fix release executables crashing on phone metadata lookup through symlinks by applying resource patches to each architecture's actual dependency checkout.
- Fix CLI and RPC date filters crashing on valid distant dates such as year 9999; compare out-of-range bounds correctly instead of overflowing the database timestamp representation.
- **Compatibility:** Securely stage group-photo files for CLI `chat-photo` and RPC `group.setIcon`, rejecting symlink paths before transfer; callers need write access to Messages' attachment staging directory, as with other attachments (#288, thanks @SebTardif).
- Build the injected helper for the declared macOS 14 minimum instead of inheriting the build host's deployment target.

## 0.15.4 - 2026-09-11

**Highlights:** Native voice messages that play inline in Messages.

- Prepare native voice attachments as CAF/Opus for CLI `--audio` and RPC `send.attachment`, fixing unplayable `00:00` bubbles while preserving original files and ordinary attachment sends (#278, thanks @coletebou).
- Update PhoneNumberKit to 5.0.9 with phone-number metadata 9.0.39.

## 0.15.3 - 2026-09-07

**Highlights:** Reliable bridge ownership when multiple injected Messages instances overlap.

- Keep one bridge helper active per Messages container, preserve readiness when a standby exits, and automatically take over after the owner stops (#284, thanks @omarshahine).

## 0.15.2 - 2026-09-07

**Highlights:** Safer bridge startup for concurrent callers and slow-starting Macs, with reliable local test runs.

- Serialize Messages bridge launches across processes so waiting callers reuse the ready instance without overlapping startup or shared queue cleanup (#274, thanks @goutamadwant).
- Let slow hosts extend bridge readiness with `IMSG_LAUNCH_READY_TIMEOUT`, recheck readiness at the deadline, and explain startup timeouts while preserving the 15-second default and public error contract (#276, thanks @omarshahine).
- Keep RPC send-result tests independent of an injected bridge by explicitly selecting their fixture transport (#277, thanks @omarshahine).
- Drain CLI test subprocess output while commands run, preventing deadlocks from large output or constrained pipe buffers (#279).

## 0.15.1 - 2026-09-04

### Highlights

- Send results identify the new message and the actual delivery route, including SMS fallback. Tapbacks target the requested message part.
- Watch streams catch up promptly without losing URL previews during retries, and RPC shutdown waits for subscription cleanup.
- Search finds Unicode case variants and audio transcripts, while history preserves long messages, Unicode characters, and leading line breaks.

### Fixes

- Normalize recipients before selecting a conversation, honor explicit iMessage/SMS choices, and verify the successful delivery route after SMS fallback. RPC results no longer identify an unrelated same-text message in the abandoned chat (#269).
- Return the newly constructed message's GUID from native send acknowledgments, including deferred sends, instead of the previous message's GUID (#267).
- Apply tapbacks to the requested message part consistently and reject missing nonzero parts before dispatch (#267).
- Preserve URL previews when watch retries an unresolved row, and drain queued replay batches without waiting for another filesystem event or polling interval (#260).
- Match Unicode text case-insensitively across plain and attributed bodies, and search audio transcripts even when the first attachment has no transcript. Keep exact and contains searches consistent on macOS and Linux (#265).
- Decode attributed bodies using native archive lengths, preserving long text, Unicode, and leading newlines without leaking archive bytes from malformed or truncated bodies (#264).
- Prevent duplicate messages, stalled pagination, and preview-enrichment crashes when one message belongs to multiple chats. Apply stable history ordering before limits and preserve associated events that are not reactions (#263).
- Resolve the latest local poll selections across original polls and option-update messages, so selective unvote preserves the remaining choices and honors an empty latest selection (#268).
- Keep reaction state consistent between history and watch when timestamps tie or differ by nanoseconds, and match message GUID casing consistently (#268).
- Wait for active database watches and bridge event subscriptions to finish cancellation when unsubscribe and RPC shutdown overlap (#266).
- Reject unsafe sticker paths and non-regular media inputs without hanging the CLI or Messages bridge. Share bounded snapshot reads for stickers and rich-link images while retaining their directory-access checks (#258, #262).
- Reject malformed numeric selectors and invalid or overflowing durations before side effects; accept compound durations such as `2s500ms` and respect `--` before help/version-like arguments (#259).
- Send generic CLI errors and error-triggered help to stderr so stdout remains usable by scripts (#269).

### Performance and Maintenance

- Reuse phone-number metadata for repeated single and batch contact lookups, preserving regional matching, permission checks, refreshes, and SSH lookup behavior (#261).
- Consolidate routing, cancellation, decoding, and poll/reaction helpers; remove duplicate media readers and obsolete bridge diagnostics. Expand regression coverage with native archive fixtures, synthetic bridge handlers, and CLI/RPC behavior checks (#262, #263, #264, #266, #267, #268, #269).

## 0.15.0 - 2026-09-03

### Highlights

- Contact names now resolve over SSH with Full Disk Access, including local lookups, chat lists, and JSON-RPC, without a Contacts permission prompt.
- Create iMessage groups with previously uncontacted recipients without first entering them in Messages.app. Unreachable recipients produce a clear error instead of a partial group.
- Get clearer outcomes from automation: poll sends report whether the separate question caption arrived, and `imsg status` detects an unresponsive bridge.

### Fixes

- Resolve contact names over SSH from existing read-only AddressBook stores when Contacts.framework has no grant, while preferring native Contacts when authorized. Refresh synced changes and clear stale names when the source or access changes (#250, #255, thanks @riverr4t).
- Let `chat-create`, RPC `chat.create`, and `chat-add-member` create handles for previously uncontacted phone numbers and email addresses. Check iMessage availability before creating a chat or inviting a member, and reject unreachable or unresolved recipients without dropping them from the request (#254).
- Report poll-caption delivery separately in CLI and RPC results, including unknown outcomes, retry safety, and the caption GUID for later status checks. Keep successful poll creation distinct from caption failures so callers can avoid duplicate polls (#239, thanks @omarshahine).
- Report advanced features as unavailable when the live bridge status probe times out, with an `imsg launch` recovery hint; preserve existing setup diagnostics and avoid treating older-helper reply errors as timeouts (#253, thanks @omarshahine).
- Let headless `nickname --local` return without an unanswered Contacts permission prompt while preserving interactive prompting (#248, thanks @SebTardif).
- Fall back to raw chat identifiers for empty chat-list names while preserving stored titles in JSON/RPC metadata, and distinguish unavailable Contacts from an unmatched local nickname in text output (#250, #252, thanks @riverr4t).

### Documentation

- Fix table-of-contents labels and links for formatted, nested, and repeated headings, with unique anchors and correctly escaped heading text (#243, thanks @vincentkoc).

### Dependencies

- Update PhoneNumberKit to 5.0.8 for current phone-number metadata (#251).
- Update the GitHub Pages deployment action to 5.0.1 for deployment-status polling backoff and jitter (#256).

### Maintenance

- Remove a timing race in the RPC watch freshness test that could lose its first message and stall CI (#255).

## 0.14.2 - 2026-08-28

### Highlights

- Direct sends recover safely when a conversation is missing from Messages.app's live chats. Headless `watch` and `search` no longer stall on an unanswered Contacts permission prompt.

### Fixes

- Recover missing live direct-chat objects through the verified participant on the original account before dispatch, for CLI and RPC sends (#244, thanks @0xble).
- Let headless `watch` and `search` start without waiting for an undetermined Contacts permission prompt while preserving interactive prompting (#238, thanks @SebTardif).

### JSON-RPC

- Add `send.tracked` with caller-owned message IDs so bridge clients can reconcile a lost response through `message.send_status` without guessing which message was sent (#235, thanks @clawSean).

### Dependencies

- Update PhoneNumberKit to 5.0.7 for current phone-number metadata (#245).

### Maintenance

- Restrict CI workflow tokens to read-only repository access (#242, thanks @vincentkoc).
- Update the CI SwiftLint pin to 0.65.1 and the docs build runtime to Node 26, and make the rich-link cancellation test deterministic (#245).

## 0.14.1 - 2026-08-11

**Highlight:** search now finds messages whose text lives only in the rich-text
body — previously these were silently invisible to every query.

### Fixes

- Search messages whose body exists only in `attributedBody` (rich text): the SQL prefilter excluded them before decoding could run, so such messages could never match. Candidates are now admitted and matched on decoded text, with logical limits preserved (#233, thanks @lincicomb for the report)

### Maintenance

- Harden the release pipeline: robust signer import, PKCS12 compatibility, Bash 3 signer support, signing-keychain handling, and draft metadata/ID lookups (#225–#231)

## 0.14.0 - 2026-08-10

### Highlights
- JSON-RPC now has a bounded, recoverable long-lived runtime with protocol-v1 capability reporting, authoritative delivery outcomes, live database/contact refresh, and independently owned database and bridge-event subscriptions.
- RPC now matches the CLI for message search, ROWID pagination, multipart and rich-attachment sends, poll selectors, attachment reply parts, canonical chat payloads, and SMS fallback control.

### JSON-RPC
- fix: match CLI poll option resolution and preserve reply part indexes for attachment sends (#213).
- fix: reject malformed JSON-RPC framing, unknown parameters, conflicting aliases, and coerced values before side effects (#214).
- fix: bound admitted work, serialize mutations, cap concurrent reads and subscriptions, drain accepted work on EOF, and terminate overflowing watch streams with resumable cursors (#215).
- fix: report typed delivery dispositions, prevent retries after uncertain bridge or AppleScript sends, verify AppleScript routing, and block only the mutation lane after an in-flight outcome (#216).
- feat: add protocol-v1 `initialize` and `status`, dynamic capability reporting, non-launching bridge probes, degraded database startup, and same-child recovery (#217).
- fix: refresh Contacts and mutable chat metadata throughout long-lived sessions, honor each send request's region, and remove process-lifetime routing caches (#218).
- feat: add `messages.search`, `send.multipart`, rich-file sends, canonical `chats.list` payloads, explicit SMS fallback control, strict semantic validation, and GUID-plus-row-baseline delivery verification (#219).
- feat: add bounded non-resumable `bridge.events.subscribe` streams with rotation-safe tailing, shared subscription limits, typed terminal errors, and best-effort CLI bridge events (#220).
- fix: isolate URL-preview replay deduplication per call or watcher and rotate new RPC requests across replaced database generations without swapping active subscriptions (#221).
- feat: add bounded `messages.after` pagination with authoritative database-instance-scoped ROWID cursors, cross-chat catchup, and optional standalone reaction events (#200, #201, thanks @vincentkoc).
- fix: let non-interactive RPC startup proceed without a Contacts prompt while rejecting ambiguous name targets when Contacts is unavailable (#186, #187, thanks @SebTardif).
- fix: fail vanished bridge queue requests immediately without treating an unobserved claim as safe to retry, avoiding long stalls and duplicate sends (#199, thanks @omarshahine).

### Reliability
- fix: bound osascript send, reaction, and helper-process waits with process-tree cleanup so stalled subprocesses cannot hang CLI or RPC work (#197, thanks @SebTardif).
- test: replace scheduler-sensitive timing assumptions with deterministic process, launch, refresh, subscription, and file-source readiness gates.
- ci: run required macOS validation on GitHub-hosted macOS 26 alongside the Linux read-core lane.

### Advanced IMCore
- fix: open trusted sticker staging roots directly so sandboxed Messages can send staged stickers (#211, #212, thanks @clawcrab).
- fix: render complete native poll selection snapshots in human-readable history and watch output while preserving the existing poll-vote prefix (#198, thanks @clawSean).

### Documentation
- docs: rewrite the README as a concise front door to installation, core workflows, and the full documentation site (#206).
- docs: explain the benign Contacts framework stderr message seen with some CardDAV accounts (#207, #210, thanks @prashantkamani).

### Packaging and Dependencies
- build: adopt the shared signed, notarized, independently verified Swift CLI release workflow with automatic Homebrew handoff (#205).
- chore: update PhoneNumberKit, SwiftLint, the Linux Swift toolchain, `actions/setup-node`, and pinned GitHub Actions to current releases (#202, #210).

## 0.13.4 - 2026-07-27

### Highlights
- Native poll captions can now be suppressed with `--no-comment` when callers already render their own context (thanks @omarshahine).

### Native Polls
- feat: let CLI and JSON-RPC callers suppress automatic native poll captions with `--no-comment` or `suppress_comment` when they already render context (#196, thanks @omarshahine).

## 0.13.3 - 2026-07-23

### Highlights
- macOS 26/27 bridge compatibility is restored for typing/account diagnostics and message editing after IMCore selector drift (thanks @sethdford).

### Advanced IMCore
- fix: restore typing/account diagnostics and message editing on macOS 26 with current IMCore selectors (#194, thanks @sethdford).

## 0.13.2 - 2026-07-21

### Highlights
- History and JSON output are substantially faster on busy chats: URL-preview coalescing no longer sorts per preview, reactions are collected in one pass without losing cross-chat associations, and timestamps reuse a concurrency-safe formatter (thanks @zachwinter).

### Performance
- perf: avoid a temporary SQLite sort for every URL-preview lookup in history (#191, thanks @zachwinter).
- perf: fetch history reactions in one pass while preserving cross-chat reaction associations (#189, thanks @zachwinter).
- perf: reuse ISO-8601 date formatting safely across high-volume output (#193, thanks @zachwinter).

### Advanced IMCore
- fix: restore group participant add/remove on macOS 26 by using fallback-capable handle lookup and probing both current and legacy IMChat selectors (#185, thanks @oficiallyAkshay).

## 0.13.1 - 2026-07-17

### Highlights
- Attachment conversion now times out safely and kills stalled converter process trees instead of blocking metadata resolution indefinitely.
- Linux read-only builds work again after the converter hardening, with current Commander and phone-number metadata dependencies.

### Attachments
- fix: bound external attachment converters (ffmpeg) to a 60-second monotonic timeout with full process-tree cleanup so hung conversions cannot block metadata resolution forever (#176, thanks @SebTardif).

### Linux
- fix: restore Linux builds by importing Glibc instead of Darwin on supported Linux hosts (#182, thanks @omarshahine).

### Dependencies
- chore: update Commander to 0.2.4 and PhoneNumberKit to 5.0.5, including metadata/9.0.35 (#183).

## 0.13.0 - 2026-07-11

### Read Commands
- feat: expose per-chat unread counts and inbound message read timestamps across JSON, JSON-RPC, search, history, and watch, with an unread-only chat filter (#160, #170, thanks @chiedo).
- feat: add snapshot-consistent logical message statistics through `imsg stats` and `messages.stats`, with strict chat scoping, timezone-aware date buckets, and deduplicated optional media totals (#161, thanks @omarshahine).
- feat: inspect future Send Later rows read-only through `imsg scheduled list` and `messages.scheduled`, without requiring the private IMCore bridge (#163, thanks @omarshahine).
- feat: inspect local chat-background metadata, cache presence, and newest set/clear event through `imsg chat-background status`, without mutating the chat or requiring the private bridge (#167, thanks @omarshahine).
- fix: coalesce consecutive link-preview rows from one text send so history and unread chat counts expose one logical message.

### Packaging
- fix: isolate universal builds per architecture and consume SwiftPM's reported product paths so stale slices cannot silently ship older CLI code.

### Native Polls
- fix: match native poll vote envelopes, participant handles, and summary metadata so votes render participant markers and correct notifications (#162, thanks @omarshahine).
- feat: add selective native poll unvoting through CLI and JSON-RPC while preserving the sender's other selected options (#162, thanks @omarshahine).

### Advanced IMCore
- feat: inspect and explicitly share Apple Messages Name & Photo through `imsg name-photo` and compatible contact RPC methods, while fixing bridge nickname lookup to use the current controller and handle APIs (thanks @omarshahine).
- feat: add bridge-backed Apple URL preview sends through `send-rich --url` and `send.rich`, with an eight-second out-of-process preparation deadline, capped image decode/staging, and metadata-only fallback (#165, thanks @omarshahine).
- feat: send standalone or message-attached native stickers through `imsg send-sticker` and `send.sticker`, with bounded image validation and secure staging (#164, thanks @omarshahine).
- fix: canonicalize securely staged attachment paths when Messages attachments are relocated through a symlink, and find nested threaded-reply items for edit, unsend, delete, and notify operations.

### JSON-RPC
- fix: atomically claim bridge RPC inbox files before dispatch so multiple injected consumers cannot deliver one logical send twice (#158).

## 0.12.3 - 2026-07-06

### Native Polls
- fix: show native poll questions by sending a plain caption after created polls and backfilling empty inbound questions from clean native caption rows (#155, thanks @omarshahine).

### Packaging
- fix: include and validate an arm64e slice in the injected bridge helper for macOS 26 Messages compatibility (#156, thanks @omarshahine).

## 0.12.2 - 2026-07-04

### Native Polls
- fix: resolve native poll vote option text from Add Choice update rows when votes still reference the original poll message (#152, #153, thanks @veteranbv).
- fix: restore native poll vote delivery on macOS 26.4 by persisting the Polls balloon and payload across the responding message objects (#150, thanks @omarshahine).

## 0.12.1 - 2026-07-02

### Packaging
- fix: make Linux release archives standalone by statically linking the Swift runtime.
- fix: preserve the bridge helper's Developer ID signature through Homebrew installation by using a stable relocatable install name.

## 0.12.0 - 2026-07-02

### Send
- fix: thread attributed-text formatting through the RPC `send` bridge path, not just `send-rich`, so direct/handle sends render **bold**/*italic*/etc. on macOS 15+. `handleSend` now forwards format ranges to the bridge, accepting `formatting` (the key OpenClaw's `message` tool emits) alongside `text_formatting`/`textFormatting` (#143, thanks @omarshahine).
- fix: honor `reply_to` aliases on RPC `send` for text and captioned attachments, and fail closed instead of silently delivering an unthreaded AppleScript message when the bridge is unavailable (#144, #145, thanks @TurboTheTurtle and @dkattan).

### Native Polls
- feat: add bridge-backed native poll voting through `imsg poll vote`, `poll.vote`, and `messages.poll.vote` (#148, thanks @omarshahine).

### Local Lookups
- fix: include the Contacts usage description in packaged binaries and distinguish unavailable Contacts access from a local address with no match (#147, thanks @cloopadoop).

### Advanced IMCore
- fix: restore `chat-delete` on macOS 26 by falling back from `deleteChat:` to `IMChatRegistry._chat_remove:`, while failing closed when neither selector is available (#146, #149, thanks @alexzhues).

## 0.11.1 - 2026-06-10

### Read Commands
- fix: let `chats` and `history` run without prompting for Contacts when permission is still undecided, while preserving Contacts prompts for explicit name-resolution flows (#135, thanks @cemendes).

### JSON Output
- feat: expose raw Messages `balloon_bundle_id` in message JSON/RPC payloads so consumers can recognize URL-preview rows without parsing text (#137, thanks @omarshahine).
- fix: coalesce Apple URL-preview split-send rows into one logical message across history, search, and watch, with `url_preview` metadata when the preview row is folded into the text row (#141, thanks @omarshahine).

### Advanced IMCore
- fix: defer injected bridge bootstrap until after Messages startup so macOS 26 dyld constructor ordering cannot touch ObjC/Foundation/IMCore before the process is ready (#138, thanks @omarshahine).
- fix: let bridge-backed sends and initial chat creation wait longer for slow Messages private-send completions while keeping short timeouts for probe and mutation calls (#139, thanks @omarshahine).

## 0.11.0 - 2026-05-31

### Send
- feat: add SIP-free local iMessage/SMS service detection for direct `send --service auto`, with text-only iMessage-to-SMS fallback that never overrides explicit `--service` choices (#132, thanks @ranaroussi).
- fix: keep direct `send --service auto` usable without Full Disk Access by treating local Messages history lookup as best-effort for direct recipients.

### Local Lookups
- feat: add `--local` modes for `account`, `whois`, and `nickname` so common introspection can read local history or Contacts without launching the IMCore bridge (#132, thanks @ranaroussi).

## 0.10.0 - 2026-05-28

### Watch
- fix: re-arm `watch`/RPC filesystem sources after SQLite rotates `chat.db-wal` or `chat.db-shm`, so busy iCloud-synced databases keep emitting inbound rows (#126).
- fix: retry live watch rows whose chat metadata has not resolved yet, then drop them fail-closed instead of emitting `chat_id=0` direct-message-shaped payloads (#118).

### Native Polls
- feat: add native Apple Messages poll decoding and bridge-backed `imsg poll send` / `poll.send` support, including threaded poll replies and vote readback (#125, thanks @veteranbv).

### JSON-RPC
- fix: return chat GUID, message GUID, and service identity from JSON-RPC send/create responses when observable (#119, thanks @svetly).
- feat: expose `handles.check` for bridge-backed iMessage handle availability checks (#120, thanks @svetly).
- feat: expose `message.send_status` to query outbound message delivery state by GUID (#121, thanks @svetly).

## 0.9.0 - 2026-05-16

### JSON Output
- feat: include `reply_to_text` and `reply_to_sender` on message payloads
  emitted by `history`, `search`, `watch`, and `rpc` so consumers can quote
  the parent of a threaded reply (or non-reaction association) without a
  follow-up chat.db lookup. The parent is resolved by joining
  `thread_originator_guid` or the non-reaction `associated_message_guid`
  back to the message table; absent parents leave the fields nil (#115, thanks
  @omarshahine).

### JSON-RPC
- feat: expose bridge-backed message RPC methods for rich sends, attachments, tapbacks, edits, unsends, deletes, and notify-anyways; include the CLI version in `imsg status --json` so callers can gate newer RPC action surfaces.

### Private API Bridge
- fix: support threaded attachment replies via `send-rich --file` and
  `send-attachment --reply-to`, including the macOS 26 attachment staging
  fallback (#113, #114, thanks @omarshahine).
- fix: `edit` now applies on macOS 14+ instead of silently no-opping by passing
  the backing `IMMessageItem` and attributed compatibility text to IMCore (#116,
  thanks @zshawauxlol).

### Attachments
- fix: avoid hanging attachment metadata conversion when `ffmpeg` emits enough output to fill stdout or stderr pipes.

## 0.8.2 - 2026-05-11

### JSON-RPC
- fix: keep `imsg rpc` stdout strictly JSONL when startup fails before the
  database opens; Full Disk Access failures now answer the caller's request
  with a JSON-RPC error instead of printing the human permission banner to
  stdout.

## 0.8.1 - 2026-05-09

### Release Packaging
- fix: include the IMCore bridge helper dylib in macOS release archives and
  search Homebrew install paths for brew-installed advanced features (#111,
  thanks @omarshahine).

### Messaging
- fix: route JSON-RPC `send` through the IMCore bridge when it is available,
  with automatic AppleScript fallback and an explicit `transport` override
  (#108).
- fix: resolve JSON-RPC `typing` direct recipients against existing chat GUIDs
  before synthesizing an `iMessage`/`SMS` prefix (#109).
- fix: stage bridge attachments before dylib sends and let
  `send-attachment --transport auto` fall back to AppleScript for normal files
  when the bridge is unavailable (#110, thanks @omarshahine).

## 0.8.0 - 2026-05-08

### Linux Read-Only Preview
- feat: add a Linux read-only core build with fixture-backed tests and GitHub
  CI coverage for copied Messages databases.
- build: add Linux release archive packaging for `imsg-linux-x86_64.tar.gz`.
- docs: document Linux as read-only support for existing copied Messages
  databases.

### Message Decoding
- fix: strip printable typedstream length bytes from recovered `attributedBody`
  text for 32-126 byte messages (#107, thanks @SagarSDagdu).

## 0.7.3 - 2026-05-06

### Private API Bridge
- fix: restore macOS 26 bridge sends, replies, tapbacks, typing/read RPC, and
  chat/group lifecycle RPC methods after the BlueBubbles-inspired bridge port
  regressed on Tahoe (#101, thanks @omarshahine).
- fix: stage bridge attachments with the target chat GUID and fall back to the
  modern IMDPersistence save API when the legacy persistent-path API returns
  nil (#102, #103, thanks @omarshahine).

### Security
- fix: harden bridge IPC queue directories and attachment paths against
  symlink traversal while preserving trusted macOS system aliases like `/tmp`
  (#105, thanks @omarshahine).

## 0.7.2 - 2026-05-06

### Release Packaging
- fix: publish a fresh signed and notarized macOS patch archive with matching
  Homebrew metadata.

## 0.7.1 - 2026-05-06

### Release Packaging
- fix: ship a signed and notarized macOS release archive and refresh the
  Homebrew checksum for the patch release.

## 0.7.0 - 2026-05-06

### Private API Bridge
- feat: port the BlueBubbles-inspired private-API bridge surface for rich sends,
  message mutation, chat management, account/nickname introspection, and live
  bridge events; add local DB search and v2 concurrent bridge IPC (#100, thanks
  @omarshahine).
- fix: route default bridge calls over v2 IPC when available and reject
  unsupported `chat-create --service SMS` requests instead of reporting a
  service that was not applied.
- fix: decode typedstream attributed bodies with `0x81`/`0x82` length prefixes
  so long fallback message text is preserved in history and watch output (#99,
  thanks @SagarSDagdu).

### Docs And CI
- docs: publish the per-feature docs site at `imsg.sh` and add
  syntax-highlighted code examples.
- ci: update GitHub Actions for the Node 24 runtime and quote workflow
  architecture lookup.

## 0.6.0 - 2026-05-05

### More Reliable Live Streams And History
- fix: keep `imsg watch` streams alive with a lightweight polling fallback when macOS misses filesystem events (#78).
- fix: dedupe URL preview balloon messages in `watch` without dropping similar messages from other chats or older database schemas (#64, thanks @lesaai).
- fix: decode UTF-16LE BOM attributed bodies so plain-text history output recovers messages whose `text` column is empty (#91, thanks @clawbunny).
- fix: speed up JSON history output by batching attachment and reaction metadata lookups (#81, thanks @kacy).
- fix: speed up chat listing by using `chat_message_join.message_date` when Messages provides it (#76, thanks @tmad4000).
- docs: clarify stale Full Disk Access grants, Terminal.app permissions, and watch fallback polling requirements (#28, #32, #33, #46, #83, thanks @wangran870414).

### Better Chat, Group, And Account Diagnostics
- feat: add `imsg group --chat-id <id>` to inspect a chat's identifier, GUID, service, participants, account metadata, and group/direct status (#88, thanks @mryanb).
- feat: resolve Contacts names in `chats`, `history`, `watch`, and direct sends while preserving raw handles for automation (#75, #77, thanks @regaw-leinad and @jsindy).
- feat: expose read-only account routing hints (`account_id`, `account_login`, `last_addressed_handle`) for multi-number diagnostics (#18).
- fix: include group metadata in CLI JSON history/watch output, not just RPC payloads (#57, thanks @clawbunny).

### Sending, RPC, And Automation Fixes
- fix: return best-effort sent message `id` and `guid` from RPC `send` responses when the row can be observed after Messages accepts the send (#85).
- fix: expose RPC watch debounce and default it to 500ms to reduce outbound echo races (#72, #80).
- fix: gate RPC watch reaction metadata on `include_reactions`, not `attachments` (#82).
- fix: confirm standard tapback reaction selection in Messages automation before reporting success (#53, thanks @PeterRosdahl).
- fix: reject unsupported custom emoji reaction sends instead of taking a no-op AppleScript path (#55).
- fix: detect Tahoe group-send ghost rows and fail instead of reporting false success (#90, thanks @loop).
- docs: document standard tapback sending and watch reaction events (#66, thanks @safaaleigh).

### Attachments, Completions, And Install Polish
- feat: optionally report model-compatible converted receive-side attachment files for CAF audio and GIF images (#73, thanks @mfzeidan).
- feat: add shell completions and an LLM-oriented command reference generator (`imsg completions bash|zsh|fish|llm`) (#21, thanks @bdmorin).
- fix: publish universal macOS release binaries for Homebrew installs (#68, #79).
- docs: document the Homebrew install path in the README (#61, thanks @joshuayoes).
- docs: clarify that `send --file` supports regular file and audio attachments through Messages.app (#35, thanks @rock19).
- docs: add a local release helper for dispatching Homebrew tap updates (#97, thanks @dinakars777).

### Advanced IMCore / Tahoe Notes
- feat: add advanced IMCore controls for `status`, `launch`, `read`, and typing diagnostics.
- fix: normalize IMCore typing chat lookup across `iMessage`, `SMS`, and `any` prefixes (#51, #54, #56, #58).
- fix: report macOS 26/Tahoe IMCore typing entitlement failures as advanced-feature setup errors instead of misleading chat lookup failures (#60).
- docs: document macOS 26 advanced IMCore injection, library-validation, and private-entitlement limits (#60).

### Internal Safety
- refactor: centralize Messages schema detection, row decoding, query assembly, typed row IDs, and attachment/reaction query paths behind smaller `MessageStore` extensions.
- test: expand release packaging, CLI metadata, schema-compatibility, JSON newline, stdout capture, and live-read coverage.

## 0.5.0 - 2026-02-16

- feat: add typing indicator command + RPC methods with stricter validation (#41, thanks @kohoj)
- feat: `--reactions` flag for `watch` command to include tapback events in stream (#26)
- feat: `imsg react` command to send tapback reactions via UI automation (#24)
- feat: reaction events include `is_reaction`, `reaction_type`, `reaction_emoji`, `is_reaction_add`, `reacted_to_guid` fields
- feat: add `include_reactions` toggle to `watch.subscribe` RPC and extend RPC reaction metadata fields
- feat: include `thread_originator_guid` in message output (#39, thanks @ruthmade)
- feat: expose `destination_caller_id` in message output (#29, thanks @commander-alexander)
- fix: apply history filters before limit (#20, thanks @tommybananas)
- fix: flush watch output immediately when stdout is buffered (#43, thanks @ccaum)
- fix: prefer handle sends when chat identifier is a direct handle
- fix: detect groups from `;+;` prefix in guid/identifier for RPC payloads (#42, thanks @shivshil)
- fix: harden `react` AppleScript execution and tighten group-handle detection paths
- refactor: consolidate schema detection, stdout writing, and message/RPC payload mapping paths
- test: split command test suites by domain and align group-handle expectations
- docs: update changelog entries as typing/reaction work landed
- chore: bump version marker to `0.5.0`

## 0.4.0 - 2026-01-07
- feat: surface audio message transcriptions (thanks @antons)
- fix: stage message attachments in Messages attachments directory (thanks @antons)
- fix: prefer chat GUID for `chat_id` sends to avoid 1:1 AppleScript errors (thanks @mshuffett)
- fix: detect python3 in patch-deps script (thanks @visionik)
- build: add universal binary build helper
- ci: switch to make-based lint/test/build
- docs: update build/test/release instructions
- chore: replace pnpm scripts with make targets
- refactor: split message-store query paths for clearer message retrieval internals
- test: keep attachment tests isolated from user attachment directories
- fix: address attachment upload error handling regressions
- docs: refine changelog ordering/notes for patch-deps and 0.4.0 prep
- chore: version housekeeping for the 0.3.1 -> 0.4.0 release transition

## 0.3.0 - 2026-01-03
- feat: JSON-RPC server over stdin/stdout (`imsg rpc`) with chats, history, watch, and send
- feat: group chat metadata in JSON/RPC output (participants, chat identifiers, is_group)
- feat: tapback + emoji reaction support in JSON output (#8) — thanks @tylerwince
- enhancement: custom emoji reactions and tapback removal handling
- feat: include `guid` and `reply_to_guid` metadata in JSON output
- fix: hide reaction rows from history/watch output and improve reaction matching
- fix: fill missing sender handles from `destination_caller_id` for outgoing/group messages
- fix: harden reaction detection
- docs: add RPC + group chat notes
- test: expand RPC/command coverage, add reaction fixtures, drop unused stdout helper
- test: add coverage for sender fallback
- feat: add IMCore send mode and IMCore-based reaction send path
- fix: stabilize IMCore send and sender fallback behavior
- change: remove private API send mode in favor of IMCore path
- build: add/harden notarized release script checks
- chore: update copyright year to 2026
- test: split message-store fixtures for more isolated reaction/sender coverage
- docs: maintain unreleased/release changelog staging for 0.2.2/0.3.0
- chore: release/prepare metadata updates for 0.3.0 and 0.3.1

## 0.2.1 - 2025-12-30
- fix: avoid crash parsing long attributed bodies (>256 bytes) (thanks @tommybananas)
- docs: prepare/backfill changelog notes for 0.2.1
- chore: bump release version metadata to 0.2.1

## 0.2.0 - 2025-12-28
- feat: Swift 6 rewrite with reusable IMsgCore library target
- feat: Commander-based CLI with SwiftPM build/test workflow
- feat: event-driven watch using filesystem events (no polling)
- feat: SQLite.swift + PhoneNumberKit + NSAppleScript integration
- fix: ship PhoneNumberKit resource bundle for CLI installs
- fix: patch/avoid PhoneNumberKit bundle lookup crashes across install layouts
- fix: embed Info.plist + AppleEvents entitlement for automation prompts
- fix: fall back to osascript when AppleEvents permission is missing
- fix: retry osascript on transient unknown AppleScript errors
- fix: decode length-prefixed attributed bodies for sent messages
- fix: resolve CLI version detection for symlinked/bundle installs
- chore: SwiftLint + swift-format linting
- change: JSON attachment keys now snake_case
- deprecation note: `--interval` replaced by `--debounce` (no compatibility)
- docs: add release process documentation
- ci: publish release notes from changelog and harden extraction
- chore: reset release versioning during Swift rewrite stabilization
- chore: version.env + generated version source for `--version`

## 0.1.1 - 2025-12-27
- feat: `imsg chats --json`
- fix: drop sqlite `immutable` flag so new messages/replies show up (thanks @zleman1593)
- test: add/stabilize live update regression coverage
- docs: add unreleased entry and backfill/prepare changelog history
- chore: update go dependencies

## 0.1.0 - 2025-12-20
- feat: `imsg chats` list recent conversations
- feat: `imsg history` with filters (`--participants`, `--start`, `--end`) + `--json`
- feat: `imsg watch` polling stream (`--interval`, `--since-rowid`) + filters + `--json`
- feat: `imsg send` text and/or one attachment (`--service imessage|sms|auto`, `--region`)
- feat: attachment metadata output (`--attachments`) incl. resolved path + missing flag
- fix: clearer Full Disk Access error for `~/Library/Messages/chat.db`
- fix: coerce attachment aliasing in message parsing
- build: add GoReleaser workflow and tag backfill support
- ci: harden Go/lint environment setup and align toolchain/linter installation
- docs: add repository guidelines/package docs and initial README polish
- chore: bootstrap initial project/release scaffolding and dependency baseline
