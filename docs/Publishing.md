# Publishing from a remote session

The owner accepts native GitHub submissions. For this project's own agents, the rule is stricter. Nothing identifying a private AI session may reach GitHub, even momentarily. Treat a draft, a failed check and an edited comment as publication. Never test with real links.

## Before writing

1. Inspect the checkout's hook files before trusting them. Run `ruby hooks/guard.rb install`, `git config --get core.hooksPath` and `ruby hooks/test.rb`. Confirm the configured path is `hooks`. Repeat in each fresh clone. The installer also enables a required Git clean filter in this clone. It checks regular files before staging and passes safe bytes through unchanged. If a Git operation stops on a blocked file, remove the private text in your editor and retry.
2. Check that the host has loaded the repository's PreToolUse hook. Claude settings suppress session attribution and commit and PR footers. Codex project hooks require trust. Use a local handoff if the remote host lacks hooks or appends attribution beyond your control.
3. Review every outgoing commit and branch. The agent sees the command text. Git checks the file contents even when the command only names a path. Pre-commit checks the index, commit-msg checks the message, and pre-push scans outgoing Git objects, including earlier versions. Never include private URLs in screenshots, logs, examples or test data. The text guard cannot inspect pixels.
4. Prepare a UTF-8 JSON object outside the repository. Pass it on standard input to `ruby hooks/publish.rb ACTION [NUMBER]`. Set `POWERWATCH_CHECK_ONLY=1` for an offline check. The publisher sends the validated JSON directly to the fixed repository. Record the response URL and read the destination back. If delivery is uncertain, inspect GitHub before retrying.

| Action | Number | Required text fields |
| --- | --- | --- |
| issue | none | title, body |
| pr | none | title, body, head. Target main. Owner PRs open ready, others open as drafts. |
| ready | PR | Empty object `{}`. Only the owner can mark an owner-authored draft ready. |
| edit | issue or PR | title, body |
| comment | issue or PR | body |
| edit-comment | conversation comment ID | body |
| review | PR | body. Comment only |
| merge | PR | sha. Supply the exact reviewed commit after checks pass. Owner only. |
| protect-main | none | Empty object. Create the main-branch pull request rule once. Owner only. |
| actions-off | none | Empty object. Disable Actions for this repository. Owner only. |

The publisher checks GitHub’s authenticated account ID before creating a PR. It rejects caller-supplied draft flags and stops if identity verification fails. The ready action also checks the existing author and scans the title, body and branch. Offline checks validate input only. Ready status never authorizes WOMM.

The hooks cover supported agent events and local Git operations. Browser submissions, external clients, untrusted clones, custom network code and server-added content are outside their control. GitHub webhooks run after submission. Never rely on a redaction bot. For remote development, keep publishing permissions out of untrusted sessions and route reviewed text through the publisher on a trusted checkout. Use a separate trusted checkout for fork reviews. Never run a contributor's hooks or build scripts with write access.

## Public contributions

Use a GitHub no-reply address for commits and merges. Repository hooks check outgoing objects for private email and AI session addresses. On GitHub, enable email privacy in your account settings before using the web editor.

The review service excludes this repository before queueing work. Keep `womm: false` as an independent safeguard. Never require a WOMM check here. Branch rules require a pull request and resolved conversations.

**Clean Mac install** runs only by manual dispatch from the owner on public main. It builds a ZIP of the exact commit on a standard Apple silicon runner with no repository permissions. It runs offline tests, installs the application, then checks for a second scheduled record and SQLite integrity. Do not add automatic fork triggers, third-party actions or signing credentials.

## Releasing PowerWatch

The first distribution is source only. Review and test a fresh copy of the source ZIP under the folder name GitHub supplies. Use the default `make app` without distribution credentials. Verify launch, one scheduled reading, menu operation and quit. A release of source needs steps 1 and 2 below. Steps 3–5 apply only to a future prebuilt download.

1. Update `CFBundleShortVersionString` in `Info.plist` and increment `CFBundleVersion` for every distributed build. The first is [Semantic Versioning](https://semver.org/) in stable MAJOR.MINOR.PATCH form. The second is Sparkle’s monotonically increasing build number. Use a minor bump for new features and a patch for fixes during 0.x development. Never replace an existing release with different bytes.
2. Add the matching section at the top of `CHANGELOG.md`. Follow the existing date and bold bullet format. Run `make version` and the release metadata tests. The sheet, local history and appcast use these notes.
3. Build with `make dmg` with `SIGN_IDENTITY` set to the full Developer ID Application identity on the distribution Mac. Notarize, staple and verify the app before archiving it. Recreate the DMG from that stapled app, then notarize and verify the DMG as well. Follow the clean-install and checksum checks in the PRD.
4. Run `make updates` on the trusted signing Mac after the app is ready. It checks the release metadata and Sparkle public key, creates a versioned ZIP and signs and verifies both the archive and feed. The private key belongs to the dedicated `app.powerwatch.monitor` Sparkle account in the macOS login keychain. Keep a secure backup outside Git. Losing it can prevent existing installs from accepting updates.
5. Only after public distribution is approved, attach the verified disk image, ZIP and `appcast.xml` to the matching stable GitHub Release tagged `vMAJOR.MINOR.PATCH`. Keep the generated filenames. Verify the latest-release feed and test upgrading a previous build on a clean Mac. An unpublished or private feed is unavailable to normal installs.

For local testing, `make preview SIGN_IDENTITY="Apple Development"` packages a test build targeting loopback. Serve only `.build/preview` at `http://127.0.0.1:48736/` during the test. The server must be running for test checks. Never distribute a preview archive or its appcast. Running `make app` restores the GitHub feed.
