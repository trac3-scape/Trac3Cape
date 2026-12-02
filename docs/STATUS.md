# Project status

Trac3Cape currently includes:

- 19 catalog modules.
- 16 device-adaptive recipe definitions and generated packs.
- Manual diagnostics with device, signing, container, MobileGestalt, PosterBoard, and recipe checks.
- Verified write, backup, receipt, rollback, Full Boot, and Respring flows.
- arm64 IPA and source archive packaging.
- Startup and launch-journal tests.
- GitHub Actions packaging on the supported `macos-15-large` runner.

Not proven by local builds:

- A signed installation on a specific iPhone.
- MCM escape behavior on every iOS version.
- Hardware features such as Always-On Display, Apple Pencil, Action Button, or Dynamic Island on unsupported devices.
- Full system appearance packs for every SpringBoard or Lock Screen resource.

The app reports device-specific compatibility and warnings at runtime. Do not treat a catalog entry or successful key write as a guarantee of the final visual or hardware effect.
