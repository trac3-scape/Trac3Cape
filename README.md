# Trac3Cape

Native unsigned arm64 IPA for iPhone customization and exploit research. Trac3Cape uses UIKit, an opaque dark OLED-style interface, and an integrated MobileGestalt/MCM access engine with multiple device-aware strategies.

## What is included

- MobileGestalt read, preset editing, verified writes, backups, restore, and rollback.
- CacheExtra editor with typed values and persistent writes.
- Dynamic Island flag and `ArtworkDeviceSubType` editing.
- PosterBoard `.tendies`/ZIP import, descriptor installation, wallpaper catalog, and reset.
- MCM browser for app data, app groups, system groups, system data, plugins, and daemon containers.
- Verified recipe packs with device/model/build checks and SHA-256 validation.
- Tweak Builder for creating a validated package from an edited file.
- Device information, signing diagnostics, launch journal, crash signal logging, Full Boot, and Respring.

The catalog contains 19 modules and 16 built-in recipes. A catalog entry describes a supported workflow; it is not a promise that an unsupported iPhone will gain missing hardware features. Each system change must be validated on the target device.

## Compatibility

- Supported target range: iOS 16.0 through iOS 27.3.
- Architecture: arm64.
- The release IPA is unsigned. Install it only after signing it with a certificate and provisioning profile valid for your device.
- MobileGestalt/MCM access, private APIs, exploit routes, and system tweaks require a compatible device environment and cannot be proven by a Windows build alone.

## Build

The GitHub Actions workflow uses the supported GitHub-hosted Intel runner label `macos-15-large`. The host architecture does not affect the arm64 iOS target produced by Xcode. Do not use `macos-14-arm64-us-xl`; that configuration is not supported by GitHub-hosted Actions.

On macOS, open `VezdTW.xcodeproj` and build the `Trac3Cape` scheme. On Linux/WSL with clang, lld, Node.js, and an iOS SDK:

```bash
SDK=/opt/theos/sdks/iPhoneOS14.5.sdk bash build.sh
```

The reproducible toolchain path is:

```text
node tools/bootstrap.cjs
node tools/create-recipe-packs.cjs
node tools/xcode-project.cjs
node tools/build.cjs
node tools/package.cjs
node tests/verify-artifacts.cjs
```

The local outputs are written to `output/`:

- `Trac3Cape-1.0.0.ipa`
- `Trac3Cape-1.0.0-source.zip`
- `Trac3Cape-recipe-packs.zip`

## Installation and testing

Sign the IPA with a device-valid profile, install it, then run the manual diagnostics screen before changing anything. Diagnostics verify the current device, entitlements, working container, MobileGestalt read/write behavior, PosterBoard access, and recipe keys. A successful write does not prove that a hardware feature exists or works on that device.

Keep the original MobileGestalt backup and package receipts. Use Full Boot to restore saved changes in reverse order. Respring and Full Boot are separate actions.

Detailed notes are in `docs/`, including the package format, on-device checks, build history, and current limitations.

## License and attribution

Third-party notices and license text are included with the release. The upstream reference and commit are recorded in `UPSTREAM.json`. The `vendor/` directory is not compiled or packaged.
