@TestOn('!windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_build_progress/flutter_build_progress.dart';
import 'package:test/test.dart';

/// End to end: a fake `flutter` script prints real-looking output.
void main() {
  late Directory tmp;
  late File fake;
  late BuildHistory history;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('fbp_run');
    history = BuildHistory(File('${tmp.path}/home/history.json'));
    fake = File('${tmp.path}/flutter')
      ..writeAsStringSync(r'''#!/bin/sh
echo "args: $*" > "$(dirname "$0")/args.txt"
echo "[        ] Resolving dependencies..."
echo "[  +40 ms] Running Gradle task 'assembleRelease'..."
echo "[        ] > Task :app:preBuild UP-TO-DATE"
sleep 1
echo "[        ] > Task :app:compileReleaseKotlin"
if [ "$FAKE_FAIL" = "1" ]; then
  echo "[        ] FAILURE: Build failed with an exception." >&2
  exit 1
fi
echo "[ +300 ms] ✓ Built build/app/outputs/flutter-apk/app-release.apk (42.0MB)"
''');
    Process.runSync('chmod', ['+x', fake.path]);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('adds -v, learns the build and returns exit code', () async {
    final code = await runFlutter(
      RunOptions(
        flutterArgs: const ['build', 'apk', '--release'],
        flutter: fake.path,
        output: OutputMode.plain,
        workingDirectory: tmp.path,
        history: history,
      ),
    );
    expect(code, 0);
    expect(
      File('${tmp.path}/args.txt').readAsStringSync().trim(),
      'args: -v build apk --release',
    );
    final key = BuildHistory.keyFor(
      Directory(tmp.path).absolute.path,
      BuildTarget.parse(['build', 'apk'])!,
    );
    final r = history.recordsFor(key).single;
    expect(r.phases.keys, containsAll(['resolve', 'gradle', 'built']));
    expect(r.steps['gradle'], 2);
    expect(r.totalMs, greaterThanOrEqualTo(900));
    expect(
      File('${tmp.path}/.dart_tool/flutter_build_progress/last_build.log')
          .readAsStringSync(),
      contains('compileReleaseKotlin'),
    );
  });

  test('failure is reported and not learned', () async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        '${Directory.current.path}/bin/flutter_build_progress.dart',
        '--json',
        '--flutter=${fake.path}',
        'build',
        'apk',
      ],
      workingDirectory: tmp.path,
      environment: {
        'FAKE_FAIL': '1',
        'FLUTTER_BUILD_PROGRESS_HOME': '${tmp.path}/home',
      },
    );
    expect(result.exitCode, 1);
    final events = const LineSplitter()
        .convert(result.stdout as String)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    expect(events.first['event'], 'start');
    expect(events.map((e) => e['event']), contains('phase'));
    final done = events.last;
    expect(done['event'], 'done');
    expect(done['success'], isFalse);
    expect(
      done['problems'],
      contains('FAILURE: Build failed with an exception.'),
    );
    expect(history.all(), isEmpty);
  });
}
