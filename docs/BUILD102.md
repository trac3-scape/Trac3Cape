# Build 102

Build 102 introduced the device-adaptive recipe catalog, manual diagnostics, warnings beside recipe switches, verified package export, backup receipts, rollback, Full Boot, and guarded PosterBoard operations.

The app reads the live MobileGestalt source before analysis. It does not change system flags during diagnostics. Recipe writes are bound to the current device, iOS build, and source hash. Disabling a recipe restores original values, including keys that were originally absent.

On-device validation remains required. The build archive and IPA checks validate structure and contents, not private API behavior on an iPhone.

