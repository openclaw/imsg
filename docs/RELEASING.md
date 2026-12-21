# Releasing imsg

imsg pins the fleet-standard Swift CLI workflow to the immutable commit for `openclaw/release-workflows` release `v1.13.1`; advancing the moving `v1` tag does not change imsg's caller. The repository caller supplies imsg's stable artifact, signing-identifier, and Homebrew contracts; the shared workflow owns the protected-source freeze, annotated release tag, builds, signing and notarization, independent verification, exact publication, Homebrew handoff, and closeout.

## Prerequisites

The repository must contain these Actions secrets:

- `MACOS_SIGNING_P12`
- `MACOS_SIGNING_P12_PASSWORD`
- `ASC_KEY_ID`
- `ASC_ISSUER_ID`
- `ASC_PRIVATE_KEY_P8`
- `HOMEBREW_TAP_TOKEN`

The first five are required before the workflow can create a release tag. The preflight intentionally fails before mutating release state when any are unavailable.

## Release contract

- `version.env`, generated `Sources/IMsgRPC/Version.swift`, and the requested version must agree.
- `CHANGELOG.md` must contain exactly one dated level-two section for the requested version.
- `scripts/build-universal.sh` must emit the universal `imsg` CLI, `imsg-bridge-helper.dylib` with `arm64e`, `arm64`, and `x86_64` slices, and at least one Swift resource bundle.
- `scripts/build-linux.sh` must emit `imsg-linux-x86_64.tar.gz` with the static Swift runtime.
- The Darwin payload retains `com.steipete.imsg` and `com.steipete.imsg.bridge-helper` under Peter Steinberger's Developer ID identity.
- `scripts/check-macos-minimum.sh` checks `LC_BUILD_VERSION` for every CLI and helper slice during the macOS build and rejects any minimum newer than macOS 14.0.
- Both macOS architecture verifier jobs on `xcode-27` must accept the checksum inventory, signatures, architecture slices, resource bundles, notarization, version output (Intel under Rosetta), and Linux executable format before publication.
- The Homebrew formula in `steipete/homebrew-tap` must resolve to the exact verified `imsg-macos.zip` URL and SHA-256.

## Dispatch and verification

After merging the release preparation PR, check the exact commit from a clean checkout of `main` in the repository root. The release workflow also checks other workflows on that commit, including Pages and earlier manual runs.

```bash
git pull --ff-only origin main
sha=$(git rev-parse origin/main)
gh api "repos/openclaw/imsg/commits/$sha/check-runs?filter=latest&per_page=100" \
  --jq '.check_runs[] | [.name, .status, .conclusion, .details_url] | @tsv'
```

Confirm that local `HEAD` matches `$sha`. Wait for `macos` and `linux-read-core` to succeed and for `Deploy docs` to succeed when present. Validation uses GitHub’s `latest` filter across check suites. If the response fills a page, inspect subsequent pages with `&page=2`, and so on. Checks from `push`, `pull_request`, and `workflow_dispatch`, plus any check whose event GitHub cannot identify, must be `completed` with a conclusion of `success`, `skipped`, or `neutral`. The latest commit status for each context must also be successful.

If the merge produced no push CI run, dispatch CI and verify the same SHA again.

```bash
gh workflow run ci.yml --repo openclaw/imsg --ref main
```

Once that exact commit is green, run the release preflight. Dry runs are the default and never create tags or publish. They validate the requested version against the frozen checkout, check the required signing credentials, read notarization history, build the universal macOS payload with a deployment-target check for every slice, and test the standalone Linux archive. The pinned shared workflow also signs, notarizes, and independently verifies both architectures without publishing:

```bash
gh workflow run release.yml --repo openclaw/imsg --ref main -f "version=$(cut -d= -f2 version.env)" -f dry_run=true
```

If a dry run fails, diagnose the failure before retrying. For a transient failure, such as pending CI or a temporary notarization outage, wait for the underlying condition to clear. Verify the original SHA and inputs, confirm `dry_run=true`, and rerun only the failed jobs of that same dry run. Validation excludes its own run ID. A second dispatch on the same commit sees the first failure as a separate check. If a source fix is needed, land it through review and repeat verification on the new commit.

If two failed runs already block each other, stop retrying that SHA. Wait for the next reviewed change to land on `main`, verify all checks on the new commit, and run a fresh dry run there. Only sign the tag after that dry run succeeds on the exact commit to be tagged.

Require that exact run to succeed. Create, verify, and push an SSH-signed annotated version tag for that exact commit using the approved release signing key. The shared workflow reuses the immutable annotated tag and checks its target. Then dispatch publication from the same unchanged `main` commit:

```bash
gh workflow run release.yml --repo openclaw/imsg --ref main -f "version=$(cut -d= -f2 version.env)" -f dry_run=false
```

Watch the exact run. After success, verify that the public release is non-draft and non-prerelease, the annotated tag peels to the frozen main commit, all six control/platform assets are present, `SHA256SUMS` validates them, the Homebrew workflow succeeded, and the formula hash matches the published macOS ZIP.

Retries reuse the immutable annotated version tag and frozen commit. Never move or replace a consumer release tag to recover a failed run.
