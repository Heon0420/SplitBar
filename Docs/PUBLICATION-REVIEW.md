# SplitBar release checklist

The current stable release is [SplitBar 2.1.2](https://github.com/Heon0420/SplitBar/releases/tag/v2.1.2), build 58. It includes the installation DMG and signed Sparkle appcast.

## Before publishing

1. Update both version fields in `Resources/Info.plist`.
2. Run `bash Scripts/test.sh` and review the changes included in the release.
3. Run `bash Scripts/release.sh` from the release Mac. The script builds the app, verifies the update-signing key matches the bundled public key, packages the DMG, and generates and verifies the appcast.
4. Confirm the source for the release is on GitHub. Tag the exact source commit used for the build.
5. Upload the DMG and `appcast.xml` to the same stable GitHub release. Write release notes in English and mark the release as latest.
6. Download the published assets and compare them with the local files. Confirm that the appcast links to the DMG under the correct tag.

## Signing and updates

The 2.1.2 app uses the existing self-signed SplitBar release certificate. The Sparkle update-signing key is separate and must match the public key in the app bundle. Keep protected backups of both release credentials. Reusing the same application signing identity and bundle identifier helps preserve macOS Accessibility approval across updates.

For Developer ID signing and Apple notarization, configure the identity and notary profile before running the release script. The [README](../README.md#sign-and-notarize-a-release) documents the environment variables. See [release verification](TESTING.md) for the checks run on the current release.
