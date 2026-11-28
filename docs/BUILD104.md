# Build 104

Build 104 keeps startup menu-only and records launch stages in TXT files before the main UI is loaded.

The launch journal records UTC time, PID, stage, exceptions, and supported arm64 signal context. It can identify an unfinished previous launch, but it cannot classify every abnormal termination as a crash. SIGKILL, jetsam, watchdog termination, signing rejection, and a launch blocked before the constructor are outside the app's control.

The current test commands are:

```powershell
node tools/build.cjs
node tests/verify-startup.cjs
node tests/verify-journal.cjs
node tools/package.cjs
node tests/verify-artifacts.cjs
node tests/verify-site.cjs
```

Native signal tests require POSIX/iOS. Windows packaging checks do not prove on-device behavior.

