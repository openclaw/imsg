---
title: Linux Read-Only Preview
description: "Use imsg on Linux to inspect an existing Messages database copied from macOS."
---

Linux support is a read-only preview. It is for inspecting an existing
`chat.db` copied from macOS; it is not a Linux Messages client.

`imsg` opens the database in SQLite read-only mode. It does not write to the
copied database, and it cannot send or mutate messages on Linux.

## What Works

Use Linux for offline inspection and automation:

```bash
imsg chats --db ./chat.db --limit 20 --json | jq -s
imsg group --db ./chat.db --chat-id 42 --json
imsg history --db ./chat.db --chat-id 42 --limit 50 --json | jq -s
imsg search --db ./chat.db --query "invoice" --limit 20 --json | jq -s
```

The JSON shape matches macOS for these read paths, including chat identifiers,
participants, message GUIDs, timestamps, text, reactions, and attachment
metadata when the copied database contains it.

## What Does Not Work

These features require macOS frameworks, Messages.app, or AppleScript
automation and are not supported on Linux:

- `send`
- `react`
- `read`
- `typing`
- `launch`
- IMCore bridge features
- Contacts name resolution
- live access to iMessage or SMS accounts

Attachment paths inside `chat.db` usually point to macOS locations under the
original user's home directory. Linux can report that metadata, but files only
exist if you copy the attachment tree too.

## Copy A Database From macOS

Use SQLite's backup command to include committed changes from the live database's
write-ahead log (WAL). A backup can retain WAL mode even when it has no sidecar
files. Switch **only the new copy** to rollback journaling so a read-only client
can open the single file without creating `-wal` and `-shm` files.

```bash
snapshot=$(mktemp -d) &&
  sqlite3 -readonly "$HOME/Library/Messages/chat.db" ".backup '$snapshot/chat.db'" &&
  sqlite3 "$snapshot/chat.db" 'PRAGMA journal_mode=DELETE; PRAGMA quick_check;'
```

Expect `delete` and `ok`. Transfer `$snapshot/chat.db` to the Linux machine and
run this from the destination directory.

```bash
imsg chats --db ./chat.db --limit 5 --json | jq -s
```

### Open an existing standalone backup

If you already have a consistent single-file SQLite backup, you can preserve
its original point in time on macOS or Linux. Work on a new writable copy.
Use this only for a completed backup, never for a live database, a file with
pending WAL changes or a raw copy of an active database. If the source is
uncertain, make a fresh SQLite backup instead.

```bash
snapshot=$(mktemp -d) &&
  cp ./chat.db "$snapshot/chat.db" &&
  chmod u+rw "$snapshot/chat.db" &&
  sqlite3 "$snapshot/chat.db" 'PRAGMA journal_mode=DELETE; PRAGMA quick_check;'
```

After confirming `delete` and `ok`, check the converted copy.

```bash
imsg database-check --db "$snapshot/chat.db" --json
```

For repeatable tests, keep copied databases in a private, ignored directory and
avoid printing raw message output in CI logs.

## Build From Source On Linux

The Linux build requires Swift 6.2 or newer:

```bash
git clone https://github.com/openclaw/imsg.git
cd imsg
scripts/generate-version.sh
swift package resolve
scripts/patch-deps.sh
scripts/build-linux.sh
mkdir -p /tmp/imsg-linux
tar -xzf dist/imsg-linux-x86_64.tar.gz -C /tmp/imsg-linux
/tmp/imsg-linux/imsg chats --db ./chat.db --limit 5
```

Release builds for 0.8.0 and newer publish `imsg-linux-x86_64.tar.gz` from the
GitHub release workflow.

The archive includes the static Swift runtime and dependency resource directories.
Packaging explicitly uses SwiftPM's native backend because Swift 6.4's default
Swift Build backend does not yet link this static Foundation/ICU combination.
CI extracts and runs the archive in Ubuntu without a Swift installation, including
a phone-metadata lookup. `scripts/check-linux.sh` runs that gate on a Linux host
with Docker, Node 26, and passwordless sudo.

Once a release is tagged, install the archive like this:

```bash
curl -LO https://github.com/openclaw/imsg/releases/latest/download/imsg-linux-x86_64.tar.gz
tar -xzf imsg-linux-x86_64.tar.gz
./imsg chats --db ./chat.db --limit 5
```
