import 'dart:math' as math;

import 'command.dart';
import 'history.dart';

/// How much the estimate can be trusted.
enum Confidence {
  /// No previous build of this target: a generic guess, still learning.
  learning,

  /// One or two previous builds.
  low,

  /// Three or more previous builds.
  good,
}

/// A progress estimate at one moment.
class Estimate {
  /// Creates an estimate.
  const Estimate({
    required this.fraction,
    required this.remaining,
    required this.expectedTotal,
    required this.confidence,
    required this.overrun,
  });

  /// 0.0 – 0.99 while running. Never reaches 1.0 before the build ends.
  final double fraction;

  /// Estimated time left; null when the build already runs longer than usual.
  final Duration? remaining;

  /// Typical total duration this estimate is based on.
  final Duration expectedTotal;

  /// How the estimate was made.
  final Confidence confidence;

  /// True when the build is taking longer than the history suggests.
  final bool overrun;

  /// Whole percent, 0–99.
  int get percent => (fraction * 100).floor().clamp(0, 99);
}

/// Typical duration of a past build, distilled from [BuildRecord]s.
class BuildProfile {
  BuildProfile._(this.totalMs, this.phaseAt, this.steps, this.samples);

  /// Median profile of the newest [window] records.
  factory BuildProfile.fromRecords(
    List<BuildRecord> records, {
    int window = 5,
  }) {
    final recent = records.length > window
        ? records.sublist(records.length - window)
        : records;
    final phaseAt = <String, int>{};
    final steps = <String, int>{};
    final ids = {for (final r in recent) ...r.phases.keys};
    for (final id in ids) {
      phaseAt[id] = _median([
        for (final r in recent)
          if (r.phases[id] != null) r.phases[id]!,
      ]);
    }
    final stepIds = {for (final r in recent) ...r.steps.keys};
    for (final id in stepIds) {
      steps[id] = _median([
        for (final r in recent)
          if (r.steps[id] != null) r.steps[id]!,
      ]);
    }
    return BuildProfile._(
      _median([for (final r in recent) r.totalMs]),
      phaseAt,
      steps,
      recent.length,
    );
  }

  /// Generic first-build guess for [target].
  factory BuildProfile.fallback(BuildTarget target) =>
      BuildProfile._(defaultTotalMs(target), const {}, const {}, 0);

  /// Median total duration.
  final int totalMs;

  /// Median start offset per phase id.
  final Map<String, int> phaseAt;

  /// Median step count per phase id.
  final Map<String, int> steps;

  /// Number of records behind this profile.
  final int samples;

  /// Rough default when nothing has been learned yet.
  static int defaultTotalMs(BuildTarget t) {
    const s = 1000;
    if (t.isRun) return 90 * s;
    final release = t.mode != 'debug';
    switch (t.target) {
      case 'ipa':
      case 'ios':
      case 'ios-framework':
        return (release ? 300 : 180) * s;
      case 'apk':
      case 'appbundle':
      case 'aar':
        return (release ? 180 : 90) * s;
      case 'web':
        return 60 * s;
      default:
        return 150 * s;
    }
  }
}

int _median(List<int> xs) {
  if (xs.isEmpty) return 0;
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : ((s[m - 1] + s[m]) / 2).round();
}

/// Turns "what has happened so far" into a percentage and an ETA.
///
/// Within the current phase it interpolates between the phase start and the
/// next phase start seen in earlier builds. With `flutter -v` it also counts
/// Gradle tasks / Xcode steps, which tracks real work much more closely than
/// the clock.
Estimate estimate({
  required BuildProfile profile,
  required Duration elapsed,
  required Map<String, int> phasesSeen,
  required Map<String, int> stepsSeen,
  String? currentPhase,
}) {
  final total = math.max(profile.totalMs, 1);
  final ms = elapsed.inMilliseconds;
  double raw;
  final start = currentPhase == null ? null : profile.phaseAt[currentPhase];
  final seenAt = currentPhase == null ? null : phasesSeen[currentPhase];
  if (start != null && seenAt != null) {
    final next = profile.phaseAt.values
        .where((v) => v > start)
        .fold<int>(total, math.min);
    final span = math.max(next - start, 1);
    var f = (ms - seenAt) / span;
    final expectedSteps = profile.steps[currentPhase] ?? 0;
    final steps = stepsSeen[currentPhase] ?? 0;
    if (expectedSteps >= 10 && steps > 0) {
      f = 0.75 * (steps / expectedSteps) + 0.25 * f;
    }
    raw = (start + f.clamp(0.0, 0.98) * span) / total;
    // Never behind the clock-only estimate by much: a phase we have not seen
    // in history should not freeze the bar.
    raw = math.max(raw, math.min(ms / total, 0.9) * 0.5);
  } else {
    raw = ms / total;
  }
  final overrun = raw > 0.9 && ms > total;
  final fraction = raw <= 0.9
      ? math.max(raw, 0.0)
      : 0.9 + 0.09 * (1 - math.exp(-(raw - 0.9) / 0.1));
  Duration? remaining;
  if (!overrun) {
    // Scale by how fast this build runs compared to the history.
    final speed = fraction > 0.15
        ? (ms / (fraction * total)).clamp(0.5, 3.0)
        : 1.0;
    remaining = Duration(
      milliseconds: math.max(((1 - fraction) * total * speed).round(), 0),
    );
  }
  return Estimate(
    fraction: fraction.clamp(0.0, 0.99),
    remaining: remaining,
    expectedTotal: Duration(milliseconds: total),
    confidence: profile.samples == 0
        ? Confidence.learning
        : profile.samples < 3
        ? Confidence.low
        : Confidence.good,
    overrun: overrun,
  );
}
