import 'dart:io';

import 'package:flutter_build_progress/flutter_build_progress.dart';
import 'package:test/test.dart';

void main() {
  group('cleanLine / detectPhase', () {
    test('strips verbose prefix and ANSI', () {
      expect(
        cleanLine(
          "[  +99 ms] \x1B[1mRunning Gradle task 'assembleRelease'...\x1B[0m",
        ),
        "Running Gradle task 'assembleRelease'...",
      );
      expect(
        cleanLine('[        ] > Task :app:compileReleaseKotlin'),
        '> Task :app:compileReleaseKotlin',
      );
      expect(cleanLine('[+1997 ms] ✓ Built x'), '✓ Built x');
    });

    test('keeps the last spinner frame', () {
      expect(
        cleanLine('Running Xcode build...\rRunning Xcode build...   12.3s'),
        'Running Xcode build...   12.3s',
      );
    });

    test('recognises the phases of real flutter output', () {
      final cases = {
        'Resolving dependencies...': BuildPhase.resolve,
        'Got dependencies!': BuildPhase.resolve,
        'Running pod install...                 3.2s': BuildPhase.pod,
        "Running Gradle task 'assembleRelease'...": BuildPhase.gradle,
        'Running Xcode build...': BuildPhase.xcode,
        'Archiving com.example.app...': BuildPhase.xcode,
        'Building macOS application...': BuildPhase.xcode,
        'Compiling lib/main.dart for the Web...': BuildPhase.web,
        '✓ Built build/app/outputs/flutter-apk/app-release.apk (42.0MB)':
            BuildPhase.built,
        'Building App Store IPA...': BuildPhase.ipa,
        'Installing build/app/outputs/flutter-apk/app-debug.apk...':
            BuildPhase.install,
        'Syncing files to device sdk gphone64 arm64...': BuildPhase.sync,
        'Launching lib/main.dart on iPhone 16 in debug mode...':
            BuildPhase.launch,
      };
      for (final e in cases.entries) {
        expect(detectPhase(e.key), e.value, reason: e.key);
      }
      expect(detectPhase('Font asset "MaterialIcons" was tree-shaken'), isNull);
    });

    test('launch line gives device and mode', () {
      expect(
        parseLaunch(
          'Launching lib/main.dart on Pixel 8 Pro in profile mode...',
        ),
        ('Pixel 8 Pro', 'profile'),
      );
    });

    test('problem lines skip gradle task noise', () {
      expect(isProblemLine('> Task :app:compileReleaseKotlin'), isFalse);
      expect(isProblemLine('> Configure project :app'), isFalse);
      expect(isProblemLine('> Could not resolve all files'), isTrue);
      expect(isProblemLine('* What went wrong:'), isTrue);
    });

    test('run ready markers', () {
      expect(isRunReady('Flutter run key commands.'), isTrue);
      expect(
        isRunReady('A Dart VM Service on iPhone 16 is available at: http://x'),
        isTrue,
      );
      expect(isRunReady('Syncing files to device'), isFalse);
    });

    test('counts gradle tasks in a real verbose log', () {
      final lines = File('test/fixtures/apk_release_verbose.txt')
          .readAsLinesSync();
      var tasks = 0;
      for (final l in lines) {
        if (isStepLine(BuildPhase.gradle, cleanLine(l))) tasks++;
      }
      expect(tasks, 75);
    });
  });

  group('BuildTarget', () {
    test('build', () {
      final t = BuildTarget.parse(['build', 'apk', '--release'])!;
      expect((t.kind, t.target, t.mode), ('build', 'apk', 'release'));
      expect(BuildTarget.parse(['build', 'ipa'])!.mode, 'release');
      expect(
        BuildTarget.parse(['-v', 'build', 'web', '--profile'])!.label,
        'web profile',
      );
      expect(BuildTarget.parse(['build']), isNull);
      expect(BuildTarget.parse(['pub', 'get']), isNull);
    });

    test('run', () {
      final t = BuildTarget.parse(['run', '-d', 'macos', '--release'])!;
      expect((t.kind, t.target, t.mode), ('run', 'macos', 'release'));
      expect(BuildTarget.parse(['run'])!.label, 'run device debug');
      expect(BuildTarget.parse(['run', '--device-id=abc'])!.target, 'abc');
    });

    test('shell command lines', () {
      expect(
        BuildTarget.parseCommandLine('fvm flutter build appbundle --release')!
            .label,
        'appbundle release',
      );
      expect(
        BuildTarget.parseCommandLine('/opt/flutter/bin/flutter run -d chrome')!
            .target,
        'chrome',
      );
      expect(BuildTarget.parseCommandLine('git status'), isNull);
    });
  });

  group('estimate', () {
    final target = BuildTarget.parse(['build', 'apk'])!;

    test('first build falls back to a generic duration', () {
      final e = estimate(
        profile: BuildProfile.fallback(target),
        elapsed: const Duration(seconds: 90),
        phasesSeen: const {},
        stepsSeen: const {},
      );
      expect(e.confidence, Confidence.learning);
      expect(e.percent, 50);
    });

    test('never reaches 100 and flags overrun', () {
      final p = BuildProfile.fromRecords([
        BuildRecord(at: DateTime(2026), totalMs: 60000),
      ]);
      final e = estimate(
        profile: p,
        elapsed: const Duration(minutes: 5),
        phasesSeen: const {},
        stepsSeen: const {},
      );
      expect(e.percent, lessThanOrEqualTo(99));
      expect(e.overrun, isTrue);
      expect(e.remaining, isNull);
    });

    test('uses phase offsets from history', () {
      final records = [
        for (var i = 0; i < 3; i++)
          BuildRecord(
            at: DateTime(2026),
            totalMs: 100000,
            phases: const {'resolve': 0, 'gradle': 10000, 'built': 95000},
            steps: const {'gradle': 80},
          ),
      ];
      final p = BuildProfile.fromRecords(records);
      // Gradle started at 10 s; 40 of 80 tasks done at 40 s.
      final e = estimate(
        profile: p,
        elapsed: const Duration(seconds: 40),
        phasesSeen: const {'resolve': 0, 'gradle': 10000},
        stepsSeen: const {'gradle': 40},
        currentPhase: 'gradle',
      );
      expect(e.confidence, Confidence.good);
      // 10 s + ~(0.75*0.5 + 0.25*0.353) * 85 s ≈ 49 % .
      expect(e.percent, inInclusiveRange(45, 52));
      expect(e.remaining, isNotNull);
    });

    test('median ignores one cold build', () {
      final p = BuildProfile.fromRecords([
        BuildRecord(at: DateTime(2026), totalMs: 30000),
        BuildRecord(at: DateTime(2026), totalMs: 240000),
        BuildRecord(at: DateTime(2026), totalMs: 32000),
      ]);
      expect(p.totalMs, 32000);
    });
  });

  group('BuildTracker + history', () {
    late Directory tmp;
    late BuildHistory history;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('fbp');
      history = BuildHistory(File('${tmp.path}/history.json'));
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('learns from a build and is monotonic', () {
      var now = DateTime(2026, 1, 1, 12);
      BuildTracker make() => BuildTracker(
        projectDir: '/p',
        target: BuildTarget.parse(['build', 'apk'])!,
        history: history,
        clock: () => now,
      );
      final t = make();
      expect(t.samples, 0);
      t.addLine("Running Gradle task 'assembleRelease'...");
      now = now.add(const Duration(seconds: 50));
      t.addLine('✓ Built build/app/outputs/flutter-apk/app-release.apk');
      t.finish(success: true);
      final records = history.recordsFor('/p|build apk|release');
      expect(records.single.totalMs, 50000);
      expect(records.single.phases, {'gradle': 0, 'built': 50000});

      now = DateTime(2026, 1, 2);
      final t2 = make();
      expect(t2.samples, 1);
      now = now.add(const Duration(seconds: 25));
      final a = t2.current().fraction;
      now = now.subtract(const Duration(seconds: 20)); // clock jitter
      expect(t2.current().fraction, greaterThanOrEqualTo(a));
    });

    test('failed builds are not learned', () {
      final t = BuildTracker(
        projectDir: '/p',
        target: BuildTarget.parse(['build', 'web'])!,
        history: history,
      );
      t.addLine('Error: Compilation failed.');
      expect(t.finish(success: false), isNull);
      expect(t.recentProblems, ['Error: Compilation failed.']);
      expect(history.all(), isEmpty);
    });

    test('run picks the device from the Launching line', () {
      final t = BuildTracker(
        projectDir: '/p',
        target: BuildTarget.parse(['run'])!,
        history: history,
      );
      t.addLine('Launching lib/main.dart on iPhone 16 in debug mode...');
      expect(t.target.label, 'run iPhone 16 debug');
      t.addLine('Flutter run key commands.');
      expect(t.isReady, isTrue);
    });

    test('corrupt history file is ignored', () {
      history.file.writeAsStringSync('{not json');
      expect(history.all(), isEmpty);
      history.add('k', BuildRecord(at: DateTime(2026), totalMs: 1));
      expect(history.recordsFor('k'), hasLength(1));
    });

    test('keeps only the newest records', () {
      for (var i = 1; i <= BuildHistory.keep + 3; i++) {
        history.add('k', BuildRecord(at: DateTime(2026), totalMs: i));
      }
      final r = history.recordsFor('k');
      expect(r, hasLength(BuildHistory.keep));
      expect(r.first.totalMs, 4);
    });
  });

  group('format', () {
    test('durations', () {
      expect(formatDuration(const Duration(seconds: 65)), '1:05');
      expect(formatDuration(const Duration(seconds: 3723)), '1:02:03');
    });
    test('finished text', () {
      expect(
        finishedText(const Duration(seconds: 100), null),
        contains('first build'),
      );
      expect(
        finishedText(const Duration(seconds: 80), const Duration(seconds: 100)),
        'Done in 1:20 (0:20 faster than usual)',
      );
    });
  });
}
