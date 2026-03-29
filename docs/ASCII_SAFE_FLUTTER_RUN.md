# ASCII-Safe Flutter Run on Windows

This project lives under a Windows path that includes non-ASCII characters:

`C:\Users\Rob\OneDrive\ドキュメント\LockIn Study Before Scroll`

Some Android toolchain steps used by `flutter run` and `aapt` do not reliably
handle that path on Windows. The result looks like a missing
`AndroidManifest.xml`, but the real problem is the Unicode workspace path.

## Use the wrapper

From the project root, run Flutter commands through:

```powershell
.\scripts\flutter_ascii.cmd run -d R58N704Z7TD --debug --no-resident
```

The wrapper:

1. creates or reuses the ASCII-safe junction at `C:\lockin`
2. changes into that junction path
3. runs the Flutter command from there

## Example commands

```powershell
.\scripts\flutter_ascii.cmd devices
.\scripts\flutter_ascii.cmd run -d R58N704Z7TD --debug --no-resident
.\scripts\flutter_ascii.cmd test --no-pub
.\scripts\flutter_ascii.cmd analyze
```

## Why this works

`C:\lockin` points to the same repository, but avoids the Unicode path segment
that breaks APK manifest inspection during `flutter run`.
