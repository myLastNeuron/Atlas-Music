# Android backup export regression

Run once on Android 10 (API 29) and again on a current Android version.
Use **only a disposable emulator or wiped test phone** with no Atlas installation
or personal data. The connected task installs and may remove the debug app
using the regular Atlas package ID. Disconnect all other devices and emulators.

With Flutter and the Android SDK configured, from the repository root in PowerShell:

```powershell
adb devices -l  # Stop unless the disposable target is the only device listed.
flutter pub get
cd android
.\gradlew.bat :app:connectedDebugAndroidTest "-Pandroid.testInstrumentationRunnerArguments.class=com.atlas.music.atlas_music.BackupExportTest"
```

Expect `sameNameExportsPublishTwoReadableBackups` to **pass**, not skip
(API 28 and below are excluded). It calls the private native writer twice with
one UUID-based filename and different synthetic JSON. It reopens both published
MediaStore rows, checks their names, location, MIME type and exact contents,
and parses each as JSON. Cleanup targets only rows owned by the app with this
run's filename prefix, including pending writes. Discard the emulator if interrupted.

This does not test Flutter's success message, Dart import validation or restore.
Never restore these synthetic fixtures over a real library.
