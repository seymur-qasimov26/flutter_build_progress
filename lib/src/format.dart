import 'estimator.dart';
import 'tracker.dart';

/// `1:05`, `12:30`, `1:02:03`.
String formatDuration(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// `██████░░░░` of [width] cells.
String progressBar(double fraction, int width) {
  final full = (fraction * width).floor().clamp(0, width);
  return '${'█' * full}${'░' * (width - full)}';
}

/// The right-hand side text: `48% · 1:02 · ~1:07 left`.
String statusText(BuildTracker t, Estimate e) {
  final left = e.overrun
      ? 'longer than usual'
      : e.confidence == Confidence.learning
      ? '~${formatDuration(e.remaining!)} left (first build, learning)'
      : '~${formatDuration(e.remaining!)} left';
  return '${e.percent}% · ${formatDuration(t.elapsed)} · $left';
}

/// Comparison with the usual duration after a successful build.
String finishedText(Duration took, Duration? usual) {
  final base = 'Done in ${formatDuration(took)}';
  if (usual == null) return '$base (first build of this target — learned)';
  final diff = took.inSeconds - usual.inSeconds;
  if (diff.abs() < 5) return '$base (as usual)';
  final dir = diff < 0 ? 'faster' : 'slower';
  return '$base (${formatDuration(Duration(seconds: diff.abs()))} $dir than usual)';
}
