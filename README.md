# flutter_build_progress

**A real progress bar with percent and ETA for `flutter build` and `flutter run`.**

```
$ fbp build appbundle --release
⠹ appbundle release · Gradle ██████████░░░░░░░░░░ 48% · 1:02 · ~1:07 left
✓ Done in 2:09 (0:07 faster than usual)
```

Flutter prints `Running Gradle task 'bundleRelease'...` and a spinner, sometimes for many minutes. `fbp` tells you how far along the build is and how long is left, in **debug, profile and release**, for **apk, appbundle, ipa, ios, web, macos, windows, linux** and `flutter run`.

## Install

```sh
dart pub global activate flutter_build_progress
```

Then put `fbp` in front of the flutter command you already use:

```sh
fbp build apk --release
fbp build ipa --export-options-plist=ios/ExportOptions.plist
fbp run -d macos --profile
```

`fbp` picks the Flutter SDK from `.fvm/flutter_sdk` when the project uses FVM, otherwise `flutter` from your `PATH`. `--flutter=<path>` overrides it.

## How the percentage is computed

Flutter has no progress API, so `fbp` **learns from your own builds**:

- It recognises the build phases in flutter's output: `pub get`, `pod install`, Gradle, Xcode, web compile, IPA export, install and sync.
- For `flutter build` it adds `-v` and counts **Gradle tasks** and **Xcode build steps**. That tracks the real work much more closely than the clock. The verbose noise is hidden, and the full log goes to `.dart_tool/flutter_build_progress/last_build.log`.
- Every successful build is stored per **project + target + mode**. The next estimate uses the median of the last five, so a single cold build doesn't skew it.
- The ETA adapts when the current build runs faster or slower than usual. It never shows 100% before flutter is done. A build that runs long says *longer than usual* instead of a made-up number.

The first build of a target uses a rough default and is labelled *first build, learning*.

## Output modes

| Flag | For | Output |
| --- | --- | --- |
| *(default in a terminal)* | you | one redrawn line with spinner, bar, percent, ETA |
| `--plain` *(default when piped)* | CI logs | a line on every phase change and every 10 % |
| `--json` | CI dashboards, scripts, coding agents | newline-delimited JSON events |

```json
{"event":"start","target":"apk release","samples":3,"expectedMs":151000, ...}
{"event":"phase","phase":"gradle","label":"Gradle","elapsedMs":1005}
{"event":"progress","percent":48,"elapsedMs":62000,"remainingMs":67000,"phase":"gradle","confidence":"good","overrun":false}
{"event":"done","success":true,"exitCode":0,"elapsedMs":129000,"usualMs":151000,"log":".../last_build.log"}
```

On failure, `done` carries `"problems"`: the error lines (Gradle `What went wrong`, Xcode errors, Dart compile errors) so you don't have to dig through the log. `fbp` always exits with flutter's exit code.

Other options: `--no-steps` (don't add `-v`), `--raw` (print every line). `fbp history` lists what has been learned, and `fbp history --clear` resets it.

## `flutter run`

The bar runs until the app is up on the device. Then `fbp` steps aside: app output streams through, and `r`, `R`, `q` and the other keys work as usual.

## VS Code

The **Flutter Build Progress** extension shows the same percent and ETA in the status bar for builds typed in the integrated terminal and for Run / Debug (F5) launches. It shares the history file `~/.flutter_build_progress/history.json` (`FLUTTER_BUILD_PROGRESS_HOME` overrides it), so builds made in either place improve both estimates.

## Use it as a library

The pieces are exported for your own tools:

```dart
import 'package:flutter_build_progress/flutter_build_progress.dart';

final tracker = BuildTracker(
  projectDir: '/path/to/app',
  target: BuildTarget.parse(['build', 'apk', '--release'])!,
  history: BuildHistory.standard(),
);
process.stdout.transform(utf8.decoder).transform(const LineSplitter())
    .listen(tracker.addLine);
// every second:
final e = tracker.current(); // e.percent, e.remaining, e.confidence
// at the end:
tracker.finish(success: exitCode == 0);
```

## License

MIT


## Author

Created with ❤️ by [Seymur Qasimov](https://github.com/seymur-qasimov26)
