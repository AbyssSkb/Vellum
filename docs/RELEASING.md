# Releasing Vellum

Choose the next available version in the 0.8.x series after the latest published release. If an unpublished tag already points to a different commit, leave it in place and use the next free patch number. For local testing, create an independent app with a fresh name and bundle identifier. For example, when preparing 0.8.9:

```sh
preview_id="$(date +%Y%m%d%H%M%S)"
APP_NAME="Vellum Preview $preview_id" \
APP_BUNDLE_ID="com.abyssskb.vellum.preview.build$preview_id" \
APP_VERSION=0.8.9 \
scripts/package-app.sh
open "dist/Vellum Preview $preview_id.app"
```

Keep the user's current Vellum running while opening the preview.
Independent previews keep their AI request logs under `Application Support/<bundle identifier>/Logs`.

For end-to-end updater tests, sign local fixtures with a temporary Ed25519 key and embed its public key in the isolated preview.

Publish the release after the user confirms that local testing passed. Production releases use the default app name and bundle identifier. Release titles, notes, and commit subjects are written in English.

For a manual release, enter the bare version (`0.8.N`, with a numeric patch number). For a tag-triggered release, push `v0.8.N`. Before starting macOS tests or loading signing credentials, the workflow checks that the release does not exist and any existing tag points to the selected commit. A failed run can be retried for the same unpublished tag and commit. To distribute a change to a published build, choose a new version.

Run `scripts/test.sh` before publishing. It isolates AI logs and runs serially because AppKit/PDFKit tests share application focus and the main run loop. Its synchronous test host keeps the main run loop available until Swift Testing finishes, including when AppKit stops a loop iteration. Full runs use a separate process for each app test and core test suite to isolate window lifecycles and bound PDFKit's background analysis. Incomplete test reports fail the run. Failed runs retain reports, arguments, and exit statuses at the printed diagnostics path; GitHub Actions uploads these files for seven days. Pass `--filter` for a focused run; select one app test method at a time when checking window lifecycles. Check README, user guides, and GitHub About against the final features; keep AI positioned as an optional experiment.

GitHub Actions runs the test suite on macOS 15, 26, and 27 for branch pushes, pull requests, and manual runs. macOS 27 uses the `xcode-27` preview runner label. Each job verifies the actual OS version, and release packaging starts only after all three jobs pass.

The release workflow packages a universal macOS app, creates an LZMA-compressed DMG (ULMO), and publishes a signed Sparkle appcast at:

`https://github.com/AbyssSkb/Vellum/releases/latest/download/appcast.xml`

Sparkle verifies the update archive before extraction and the appcast using the public key embedded in the app.

Automatic checks and background downloads are enabled by default. Once an update is ready, users can confirm installation and restart immediately, or continue reading and let Sparkle install it when they normally quit the app. A manual **Update and Restart** confirmation downloads the update and proceeds to installation and restart after annotations and the reading session are saved.

The app's `CFBundleVersion` and `CFBundleShortVersionString` both use the release version.

Set `APP_RELEASE_NOTES_FILE` to a nonempty English Markdown file containing the notes for `APP_VERSION` when packaging a preview or release. The package script copies it to `Contents/Resources/ReleaseNotes-$APP_VERSION.md`. **About & Updates** reads only the resource matching the installed `CFBundleShortVersionString`, so the notes remain available offline and do not show a newer version's changes. Without a matching file, the page reports that local release notes are unavailable. The release workflow passes the same generated notes to packaging and GitHub publication.

Use `## What's Changed` followed by one English commit subject and short SHA per bullet, in commit order: `- Commit subject (abcdef0)`. The range starts after the last published stable GitHub release, so an unpublished tag cannot hide changes. Keep the generated list consistent across GitHub, bundled notes, and Sparkle.

## Keyboard zoom performance check

Run the foreground probe with a local PDF that reproduces the problem:

```sh
scripts/check-zoom-performance.sh "/path/to/document.pdf"
```

The runner creates a fresh output directory under `.build` containing a copy of the PDF, an isolated probe app, and `result.json`. It opens the app, waits for completion, validates the JSON result, and returns a nonzero status for a failed or invalid run. Keep the probe in the foreground and unobscured, and avoid keyboard input, mouse input, or window resizing until it finishes. Existing Vellum instances can remain open.

The probe mounts the full reader, fits the first page to the window width, and warms up for 12 seconds. Use a portrait PDF whose first page contains the viewport center at width fit. It then tests single `=` and `-` presses, two-second holds in both directions, and ten rapid presses at 100 ms intervals. A 120 Hz sampler measures main-run-loop and model-geometry gaps. Missing results, loss of foreground visibility, resizing, or a sequence without actual zoom changes fail validation.

To choose a fresh output directory and a maximum gap in milliseconds, pass both after the PDF path. The default gap limit is 50 ms:

```sh
scripts/check-zoom-performance.sh "/path/to/document.pdf" ".build/zoom-check-001" 50
```

For UI automation, build the isolated app without launching it:

```sh
scripts/check-zoom-performance.sh --build-only "/path/to/document.pdf" ".build/zoom-check-002" 50
```

Open the generated app with the UI automation tool, then validate `result.json` and propagate its status:

```sh
".build/zoom-check-002/Vellum Zoom Performance Check.app/Contents/MacOS/ZoomPerformanceProbe" \
  --check-result ".build/zoom-check-002/result.json"
```

Check the result logic without opening a window with `scripts/check-zoom-performance.sh --self-test`.

Compare runs using the same PDF, display, hardware, and window size. Use the original reproducing document for regression checks; lightweight PDFs may pass both implementations. Calibrate the gap limit manually for that setup; these measurements describe main-thread responsiveness and page geometry rather than delivered pixel frames or GPU presentation. This manual check runs independently of `scripts/test.sh` and GitHub Actions. Keep diagnostic PDFs local and untracked.

## Sparkle signing key

`Resources/UpdateSigningPublicKey.txt` contains the public Ed25519 key embedded in every app. The corresponding private key is stored in the macOS Keychain and the GitHub Actions secret `SPARKLE_PRIVATE_KEY`. Keep a secure backup of the private key; subsequent updates use the same key.

Sparkle's tools are available after resolving the Swift package at `.build/artifacts/sparkle/Sparkle/bin/`. When provisioning the production key, use `generate_keys --account Vellum` to create or retrieve it, and `generate_keys --account Vellum -p` to print its public key. Export the private key to a temporary file with `generate_keys --account Vellum -x /secure/path/key.txt`, add it to Actions with `gh secret set SPARKLE_PRIVATE_KEY < /secure/path/key.txt`, then remove the exported file. Normal releases use the Actions secret; local updater tests use their temporary key. Only the public key belongs in the repository.

The workflow requires `SPARKLE_PRIVATE_KEY` and stops if the archive or feed cannot be signed. `scripts/generate-appcast.sh` uses Sparkle's `generate_appcast`, embeds the English release notes, and verifies the generated feed before publishing it. Run it after all DMG signing and notarization steps, since changing the archive invalidates its update signature.

## Developer ID signing and notarization

Configure the following Actions secrets to distribute a Developer ID signed and notarized app:

- `DEVELOPER_ID_CERTIFICATE_BASE64`
- `DEVELOPER_ID_CERTIFICATE_PASSWORD`
- `DEVELOPER_ID_SIGNING_IDENTITY` (optional when the imported certificate identifies the signer)
- `KEYCHAIN_PASSWORD`
- `APPLE_ID`
- `APPLE_TEAM_ID`
- `APPLE_APP_SPECIFIC_PASSWORD`

The package script signs Sparkle's nested services and installer tools before the framework and app. Local builds use an ad-hoc signature. Sparkle's Ed25519 update signing remains required independently of Developer ID signing.
