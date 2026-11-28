# On-device verification

These checks require a signed IPA on a compatible iPhone. A Windows build or a valid archive does not prove device functionality.

1. Install the IPA with a provisioning profile that grants the required App Group when available.
2. Open Settings and run manual diagnostics. Confirm the model, iOS build, working group or Documents fallback, MobileGestalt read/write result, and restore result.
3. Export the diagnostics report and launch log. The result must describe the current launch, not an old saved report.
4. Open MobileGestalt and export the original backup. A verified backup must be created before changes.
5. Use a test file in the app's own container to create and apply a package, then restore it from Backups.
6. Reapply a package after changing its source and confirm that the SHA-256 check rejects the mismatch.
7. Import a known compatible `.tendies` pack and confirm PosterBoard discovery after Respring.
8. Relaunch with automatic checks disabled. The app should remain in the not-checked state until the user starts diagnostics.

Full Boot restores saved file changes, removed files, PosterBoard state, and MobileGestalt in reverse order. Respring only restarts SpringBoard.

The launch journal writes TXT files to `Documents/Trac3Cape-logs/`. It can record stages, Objective-C exceptions, and supported signal context. SIGKILL, jetsam, watchdog termination, signing rejection, and a launch blocked before the native constructor cannot be intercepted from the app.

