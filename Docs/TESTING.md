# SplitBar 2.1.2 verification

The release was built for Apple Silicon on macOS 27.3.1.

| Check | Result |
| --- | --- |
| Core tests | 121 tests, 4,320 assertions, zero failures |
| App build | Release app built successfully and passed code-signature verification |
| Disk image | Built and verified by the packaging script |
| Sparkle feed | Generated for 2.1.2 and verified with the configured update-signing key |
| GitHub release | The v2.1.2 tag points to the build's source commit. The published DMG and appcast match the local files byte for byte. |

Run the core suite with:

```sh
bash Scripts/test.sh
```

The core tests cover layout geometry, size constraints, divider movement, recovery, and display transfer. The 2.1.2 release check did not include a fresh interactive pass for menu bar icon hiding, Dock restoration, every supported macOS version, or third-party app combinations.

[Earlier interactive test records](https://github.com/Heon0420/SplitBar/blob/ddaebf1c00044f471f297da36009c9c65352bfd8/Docs/TESTING.md) describe the builds and environments tested at the time.
