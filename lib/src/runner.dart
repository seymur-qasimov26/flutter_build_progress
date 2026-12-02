import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'command.dart';
import 'format.dart';
import 'history.dart';
import 'phases.dart';
import 'tracker.dart';

/// How progress is shown.
enum OutputMode {
  /// Redrawn bar on an interactive terminal.
  tty,

  /// One line per phase / every 10 % — for CI logs and agents.
  plain,

  /// Newline-delimited JSON events on stdout.
  json,
}

/// Options for [runFlutter].
class RunOptions {
  /// Creates options.
  const RunOptions({
    required this.flutterArgs,
    this.flutter,
    this.output = OutputMode.tty,
    this.steps = true,
    this.raw = false,
    this.workingDirectory,
    this.history,
  });

  /// Arguments after `flutter`.
  final List<String> flutterArgs;

  /// Flutter executable; detected (FVM, PATH) when null.
  final String? flutter;

  /// Progress display.
  final OutputMode output;

  /// Add `-v` to `flutter build` to count Gradle tasks / Xcode steps.
  final bool steps;

  /// Print every output line, even verbose noise.
  final bool raw;

  /// Project directory; current directory when null.
  final String? workingDirectory;

  /// History store; the shared default when null.
  final BuildHistory? history;
}

/// Picks the flutter executable: `.fvm/flutter_sdk` if present, else PATH.
String resolveFlutter(String projectDir) {
  final fvm = File(
    '$projectDir/.fvm/flutter_sdk/bin/flutter${Platform.isWindows ? '.bat' : ''}',
  );
  if (fvm.existsSync()) return fvm.path;
  return Platform.isWindows ? 'flutter.bat' : 'flutter';
}

/// Runs flutter with a progress display. Returns flutter's exit code.
Future<int> runFlutter(RunOptions o) async {
  final dir = Directory(o.workingDirectory ?? Directory.current.path)
      .absolute
      .path;
  final target = BuildTarget.parse(o.flutterArgs);
  final flutter = o.flutter ?? resolveFlutter(dir);
  final userVerbose =
      o.flutterArgs.contains('-v') || o.flutterArgs.contains('--verbose');
  final args = [
    if (target != null && !target.isRun && o.steps && !userVerbose) '-v',
    ...o.flutterArgs,
  ];
  final addedVerbose = args.length > o.flutterArgs.length;

  if (target == null) {
    // Not a build: run flutter untouched.
    final p = await Process.start(
      flutter,
      o.flutterArgs,
      workingDirectory: dir,
      mode: ProcessStartMode.inheritStdio,
      runInShell: Platform.isWindows,
    );
    return p.exitCode;
  }

  final tracker = BuildTracker(
    projectDir: dir,
    target: target,
    history: o.history ?? BuildHistory.standard(),
  );
  final logFile = File('$dir/.dart_tool/flutter_build_progress/last_build.log');
  IOSink? log;
  try {
    logFile.parent.createSync(recursive: true);
    log = logFile.openWrite();
  } on FileSystemException {
    log = null;
  }

  final ui = _Ui(o.output, tracker);
  ui.start(flutter, args);

  final proc = await Process.start(
    flutter,
    args,
    workingDirectory: dir,
    runInShell: Platform.isWindows,
  );

  // flutter run: forward keys (r, R, q...) once the app is up.
  StreamSubscription<List<int>>? stdinSub;
  var rawStdin = false;
  if (target.isRun && o.output == OutputMode.tty && stdin.hasTerminal) {
    try {
      stdin
        ..echoMode = false
        ..lineMode = false;
      rawStdin = true;
    } on StdinException {
      rawStdin = false;
    }
    stdinSub = stdin.listen(proc.stdin.add);
  }
  final sigint = ProcessSignal.sigint.watch().listen((_) {
    proc.kill(ProcessSignal.sigint);
  });

  var passthrough = false;
  void onLine(String rawLine) {
    log?.writeln(rawLine);
    if (passthrough) {
      if (o.output != OutputMode.json) stdout.writeln(rawLine);
      return;
    }
    final started = tracker.addLine(rawLine);
    if (started != null) ui.phase(started);
    final line = cleanLine(rawLine);
    final show =
        o.raw ||
        !addedVerbose ||
        detectPhase(line) != null ||
        isProblemLine(line) ||
        line.startsWith('✓') ||
        line.toLowerCase().startsWith('warning');
    if (show && line.isNotEmpty) ui.output(o.raw ? rawLine : line);
    if (tracker.isReady) {
      tracker.finish(success: true);
      ui.ready();
      passthrough = true;
    }
  }

  final done = Future.wait([
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(onLine),
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(onLine),
  ]);
  final ticker = Timer.periodic(
    Duration(milliseconds: o.output == OutputMode.tty ? 200 : 1000),
    (_) {
      if (!passthrough) ui.tick();
    },
  );

  final code = await proc.exitCode;
  await done;
  ticker.cancel();
  await sigint.cancel();
  await stdinSub?.cancel();
  if (rawStdin) {
    try {
      stdin
        ..lineMode = true
        ..echoMode = true;
    } on StdinException {
      // Terminal already gone.
    }
  }
  await log?.close();

  if (!passthrough) {
    final success = code == 0;
    final usual = tracker.usual;
    tracker.finish(success: success);
    ui.finish(success, code, usual, logFile.path);
  }
  return code;
}

class _Ui {
  _Ui(this.mode, this.t);

  final OutputMode mode;
  final BuildTracker t;
  int _lastDecile = -1;
  int _frame = 0;
  bool _barShown = false;
  static const _spin = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];

  void _json(Map<String, Object?> m) => stdout.writeln(jsonEncode(m));

  void start(String flutter, List<String> args) {
    switch (mode) {
      case OutputMode.json:
        _json({
          'event': 'start',
          'target': t.target.label,
          'key': t.key,
          'samples': t.samples,
          'expectedMs': t.current().expectedTotal.inMilliseconds,
          'command': [flutter, ...args].join(' '),
        });
      case OutputMode.plain:
        stdout.writeln(
          '[fbp] ${t.target.label}: ${t.samples == 0 ? 'first build, learning the timing' : 'based on ${t.samples} earlier build(s), usually ${formatDuration(t.current().expectedTotal)}'}',
        );
      case OutputMode.tty:
        stdout.writeln('\x1B[2m${[flutter, ...args].join(' ')}\x1B[0m');
    }
  }

  void _clearBar() {
    if (_barShown) stdout.write('\r\x1B[2K');
    _barShown = false;
  }

  void output(String line) {
    if (mode == OutputMode.json) return;
    _clearBar();
    stdout.writeln(line);
    if (mode == OutputMode.tty) tick();
  }

  void phase(BuildPhase p) {
    if (mode == OutputMode.json) {
      _json({
        'event': 'phase',
        'phase': p.id,
        'label': p.label,
        'elapsedMs': t.elapsed.inMilliseconds,
      });
    }
  }

  void tick() {
    final e = t.current();
    switch (mode) {
      case OutputMode.tty:
        final cols = stdout.hasTerminal ? stdout.terminalColumns : 80;
        final label =
            '${t.target.label}${t.phase == null ? '' : ' · ${t.phase!.label}'}';
        final status = statusText(t, e);
        final barWidth = (cols - label.length - status.length - 6).clamp(0, 30);
        var text =
            '${_spin[_frame++ % _spin.length]} $label '
            '${barWidth >= 8 ? '${progressBar(e.fraction, barWidth)} ' : ''}$status';
        if (text.length > cols - 1) text = text.substring(0, cols - 1);
        stdout.write('\r\x1B[2K\x1B[36m$text\x1B[0m');
        _barShown = true;
      case OutputMode.plain:
        final decile = e.percent ~/ 10;
        if (decile != _lastDecile) {
          _lastDecile = decile;
          stdout.writeln(
            '[fbp] ${statusText(t, e)}${t.phase == null ? '' : ' · ${t.phase!.label}'}',
          );
        }
      case OutputMode.json:
        _json({
          'event': 'progress',
          'percent': e.percent,
          'elapsedMs': t.elapsed.inMilliseconds,
          'remainingMs': e.remaining?.inMilliseconds,
          'phase': t.phase?.id,
          'confidence': e.confidence.name,
          'overrun': e.overrun,
        });
    }
  }

  void ready() {
    final took = t.elapsed;
    if (mode == OutputMode.json) {
      _json({'event': 'ready', 'elapsedMs': took.inMilliseconds});
      return;
    }
    _clearBar();
    stdout.writeln(
      '\x1B[32m✓ App running — ${finishedText(took, null).replaceFirst(' (first build of this target — learned)', '')}\x1B[0m',
    );
  }

  void finish(bool success, int code, Duration? usual, String logPath) {
    final took = t.elapsed;
    if (mode == OutputMode.json) {
      _json({
        'event': 'done',
        'success': success,
        'exitCode': code,
        'elapsedMs': took.inMilliseconds,
        'usualMs': usual?.inMilliseconds,
        'log': logPath,
        if (!success) 'problems': t.recentProblems.take(40).toList(),
      });
      return;
    }
    _clearBar();
    if (success) {
      stdout.writeln(
        mode == OutputMode.tty
            ? '\x1B[32m✓ ${finishedText(took, usual)}\x1B[0m'
            : '[fbp] ${finishedText(took, usual)}',
      );
    } else {
      stdout.writeln(
        '${mode == OutputMode.tty ? '\x1B[31m' : '[fbp] '}✗ Build failed after ${formatDuration(took)} (exit code $code)${mode == OutputMode.tty ? '\x1B[0m' : ''}',
      );
      if (t.recentProblems.isNotEmpty) {
        stdout.writeln('Last problems reported:');
        for (final l in t.recentProblems.take(40)) {
          stdout.writeln('  $l');
        }
      }
      stdout.writeln('Full log: $logPath');
    }
  }
}
