import 'dart:io';

import 'package:flutter_build_progress/flutter_build_progress.dart';

const _usage = '''
fbp — flutter build / run with a real progress bar, percent and ETA.

Usage:
  fbp [options] build <target> [flutter args]   e.g. fbp build apk --release
  fbp [options] run [flutter args]              e.g. fbp run -d macos
  fbp history [--clear]                         show / reset learned timings

Options (before the flutter command):
  --json            newline-delimited JSON events (for CI and agents)
  --plain           one line per phase / 10 % (default when not a terminal)
  --no-steps        do not add -v to count Gradle tasks / Xcode steps
  --raw             print every flutter output line
  --flutter=<path>  flutter executable (default: .fvm/flutter_sdk, then PATH)
  -h, --help        this help

The estimate learns from every successful build and is stored in
~/.flutter_build_progress/history.json (FLUTTER_BUILD_PROGRESS_HOME overrides),
shared with the "Flutter Build Progress" VS Code extension.
''';

Future<void> main(List<String> argv) async {
  var output = stdout.hasTerminal ? OutputMode.tty : OutputMode.plain;
  var steps = true;
  var raw = false;
  String? flutter;
  var i = 0;
  for (; i < argv.length; i++) {
    final a = argv[i];
    if (a == '--json') {
      output = OutputMode.json;
    } else if (a == '--plain') {
      output = OutputMode.plain;
    } else if (a == '--no-steps') {
      steps = false;
    } else if (a == '--raw') {
      raw = true;
    } else if (a.startsWith('--flutter=')) {
      flutter = a.substring('--flutter='.length);
    } else if (a == '-h' || a == '--help') {
      stdout.write(_usage);
      return;
    } else {
      break;
    }
  }
  final rest = argv.sublist(i);
  if (rest.isEmpty) {
    stdout.write(_usage);
    exitCode = 64;
    return;
  }
  if (rest.first == 'history') {
    _history(clear: rest.contains('--clear'));
    return;
  }
  exitCode = await runFlutter(
    RunOptions(
      flutterArgs: rest,
      flutter: flutter,
      output: output,
      steps: steps,
      raw: raw,
    ),
  );
  // Make sure lingering stdin listeners don't keep the VM alive.
  exit(exitCode);
}

void _history({required bool clear}) {
  final h = BuildHistory.standard();
  if (clear) {
    h.clear();
    stdout.writeln('History cleared (${h.file.path}).');
    return;
  }
  final all = h.all();
  if (all.isEmpty) {
    stdout.writeln('No builds learned yet. History file: ${h.file.path}');
    return;
  }
  for (final e in all.entries) {
    final p = BuildProfile.fromRecords(e.value);
    final parts = e.key.split('|');
    stdout.writeln(
      '${parts.length > 1 ? parts.sublist(1).join(' ') : e.key}  '
      'usual ${formatDuration(Duration(milliseconds: p.totalMs))}  '
      '(${e.value.length} builds)  ${parts.first}',
    );
  }
}
