import 'command.dart';
import 'estimator.dart';
import 'history.dart';
import 'phases.dart';

/// Follows one build's output and keeps a monotonic progress estimate.
///
/// Feed every output line to [addLine]; ask [current] whenever the UI
/// refreshes. Call [finish] once the build ends to learn from it.
class BuildTracker {
  /// Starts tracking a build of [target] in [projectDir].
  BuildTracker({
    required this.projectDir,
    required this._target,
    required this.history,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _startedAt = _clock();
    _profile = _loadProfile();
  }

  /// Absolute project directory (part of the history key).
  final String projectDir;

  /// Where past builds are stored.
  final BuildHistory history;

  final DateTime Function() _clock;
  late final DateTime _startedAt;
  BuildTarget _target;
  late BuildProfile _profile;
  final _phases = <String, int>{};
  final _steps = <String, int>{};
  BuildPhase? _phase;
  double _shown = 0;
  bool _ready = false;
  bool _verbose = false;

  /// Lines kept for the failure summary.
  final recentProblems = <String>[];

  /// Current target (the device/mode may be refined by the `Launching` line).
  BuildTarget get target => _target;

  /// Phase currently running, if recognised.
  BuildPhase? get phase => _phase;

  /// True once `flutter run` reports the app as running.
  bool get isReady => _ready;

  /// Time since the build started.
  Duration get elapsed => _clock().difference(_startedAt);

  /// History key of this build.
  String get key => BuildHistory.keyFor(projectDir, _target);

  /// Number of earlier builds the estimate is based on.
  int get samples => _profile.samples;

  BuildProfile _loadProfile() {
    final records = history.recordsFor(key);
    return records.isEmpty
        ? BuildProfile.fallback(_target)
        : BuildProfile.fromRecords(records);
  }

  /// Processes one raw output line. Returns the phase it started, if any.
  BuildPhase? addLine(String raw) {
    if (!_verbose && isVerboseLine(raw)) _verbose = true;
    final line = cleanLine(raw);
    if (line.isEmpty) return null;
    if (isProblemLine(line)) {
      recentProblems.add(line);
      if (recentProblems.length > 60) recentProblems.removeAt(0);
    }
    final launch = parseLaunch(line);
    if (launch != null && _target.isRun && _target.target == 'device') {
      _target = _target.copyWith(target: launch.$1, mode: launch.$2);
      _profile = _loadProfile();
    }
    if (_target.isRun && isRunReady(line)) _ready = true;
    final current = _phase;
    if (current != null && isStepLine(current, line)) {
      _steps[current.id] = (_steps[current.id] ?? 0) + 1;
    }
    final p = detectPhase(line);
    if (p != null && !_phases.containsKey(p.id)) {
      _phases[p.id] = elapsed.inMilliseconds;
      _phase = p;
      return p;
    }
    return null;
  }

  /// Progress right now. Never goes backwards.
  Estimate current() {
    final e = estimate(
      profile: _profile,
      elapsed: elapsed,
      phasesSeen: _phases,
      stepsSeen: _verbose ? _steps : const {},
      currentPhase: _phase?.id,
    );
    if (e.fraction < _shown) {
      return Estimate(
        fraction: _shown,
        remaining: e.remaining,
        expectedTotal: e.expectedTotal,
        confidence: e.confidence,
        overrun: e.overrun,
      );
    }
    _shown = e.fraction;
    return e;
  }

  /// Ends the build. Successful builds are added to the history.
  BuildRecord? finish({required bool success}) {
    if (!success) return null;
    final record = BuildRecord(
      at: _clock(),
      totalMs: elapsed.inMilliseconds,
      phases: Map.of(_phases),
      steps: _verbose ? Map.of(_steps) : const {},
    );
    history.add(key, record);
    return record;
  }

  /// Typical total from history, or null on the first build.
  Duration? get usual =>
      _profile.samples == 0 ? null : Duration(milliseconds: _profile.totalMs);
}
