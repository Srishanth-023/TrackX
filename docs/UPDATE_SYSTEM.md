# TrackX app updates

Production Android checks the public [TrackX releases](https://github.com/Srishanth-023/TrackX/releases) after initialization, when Settings opens, and when the app resumes, showing a subtle indicator badge on the Settings destination when a verified update is ready. The check runs alongside startup and never changes the signed-in account. Automatic triggers share a four-hour check window. Manual checks are limited to one per minute after a completed check (while offline/transient failures allow immediate manual retry unless rate-limited). There is one request in flight, and GitHub rate-limit headers can extend the wait. Successful results are kept for the process lifetime and revalidated with an ETag when GitHub provides one. [GitHub REST API releases](https://docs.github.com/en/rest/releases/releases) · [REST API best practices](https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api)

TrackX examines the 20 most recent GitHub release records for the highest stable version. Drafts, prereleases and Testing releases are skipped. A release with a higher version needs a higher Android build number. The same version can update only with a higher build number. TrackX checks the package name, Android API level, architecture and installed signing certificate. A public release without its verified manifest, such as historical v0.1.1, appears as unavailable.

## Publish an update

1. Run the signed Production builder from a clean, reviewed commit. Keep the original Production key. The builder creates `TrackX-v<version>.apk`, `trackx-update.json`, `SHA256SUMS.txt` and release notes in the same archive folder.
2. Complete the [release checks](RELEASE.md#stage-and-release) and create a public stable GitHub release with the printed tag pointing to the build commit. Use a new stable version and keep the same files together. Upload the APK, `trackx-update.json` and the checksum file. Paste the reviewed release notes into the release description. The builder keeps its private configuration and credentials local.
3. Once published, verify that GitHub reports a `sha256:` asset digest and the same file size as the manifest. Use an eligible installed build to confirm Settings shows the intended version, notes and APK. Drafts, Testing packages and manifests from dirty builds are excluded.

The public manifest v1 contains the stream, application ID, version, Android build number, source commit, clean-tree flag, APK name, packaged ABIs, minimum API level, signer fingerprint, size and SHA-256. The builder verifies that the sidecar and archive agree. The update checker requires the manifest checksum to agree with GitHub's published APK digest and accepts only the repository's exact HTTPS asset URL.

## Download and recover

Choose **Download update** in Settings and confirm opening the browser. Release notes are plain selectable text. The browser handles storage, progress, interruptions and downloads. Android presents installation consent and verifies the APK's signed contents, application ID, signing identity and build code. In Settings, TrackX shows the expected SHA-256 so you can compare it with a downloaded file. On Windows, use `Get-FileHash -Algorithm SHA256 -LiteralPath '<downloaded-apk>'`. [Android app signing](https://developer.android.com/studio/publish/app-signing)

If a download is interrupted, cancel or discard the incomplete download in the browser and retry. If the checksum differs or Android rejects the installer, keep the installed app and use an APK from the verified release once the problem is resolved. See [upgrade recovery](UPGRADE_COMPATIBILITY.md#recovery-and-rollback).
