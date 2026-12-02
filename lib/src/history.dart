import 'dart:convert';
import 'dart:io';

import 'command.dart';

/// One finished, successful build.
class BuildRecord {
  /// Creates a record.
  const BuildRecord({
    required this.at,
    required this.totalMs,
    this.phases = const {},
    this.steps = const {},
  });

  /// When the build finished.
  final DateTime at;

  /// Wall-clock duration from start to finish (or app ready for `run`).
  final int totalMs;

  /// Phase id → milliseconds from start when the phase began.
  final Map<String, int> phases;

  /// Phase id → number of build steps seen (Gradle tasks, Xcode steps).
  /// Only filled for verbose builds.
  final Map<String, int> steps;

  /// JSON form stored in the history file.
  Map<String, Object> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'totalMs': totalMs,
    'phases': phases,
    'steps': steps,
  };

  /// Reads a record; returns null for malformed input.
  static BuildRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final total = json['totalMs'];
    if (at == null || total is! num || total <= 0) return null;
    Map<String, int> ints(Object? m) => {
      if (m is Map)
        for (final e in m.entries)
          if (e.value is num) '${e.key}': (e.value as num).round(),
    };
    return BuildRecord(
      at: at,
      totalMs: total.round(),
      phases: ints(json['phases']),
      steps: ints(json['steps']),
    );
  }
}

/// Past build durations, shared by the CLI and the VS Code extension.
///
/// Stored as JSON at `~/.flutter_build_progress/history.json`
/// (override with `FLUTTER_BUILD_PROGRESS_HOME`).
class BuildHistory {
  /// Creates a history backed by [file].
  BuildHistory(this.file);

  /// History in the default location.
  factory BuildHistory.standard() => BuildHistory(File(defaultPath()));

  /// The JSON file.
  final File file;

  /// How many records are kept per key.
  static const keep = 10;

  /// Default history file path.
  static String defaultPath() {
    final env = Platform.environment;
    final home =
        env['FLUTTER_BUILD_PROGRESS_HOME'] ??
        '${env['HOME'] ?? env['USERPROFILE'] ?? '.'}'
            '${Platform.pathSeparator}.flutter_build_progress';
    return '$home${Platform.pathSeparator}history.json';
  }

  /// History key for a project directory and build target.
  static String keyFor(String projectDir, BuildTarget t) =>
      '$projectDir|${t.kind} ${t.target}|${t.mode}';

  Map<String, List<BuildRecord>> _readAll() {
    try {
      final json = jsonDecode(file.readAsStringSync());
      final entries = (json as Map)['entries'] as Map;
      return {
        for (final e in entries.entries)
          '${e.key}': [
            for (final r in e.value as List) ?BuildRecord.fromJson(r),
          ],
      };
    } on Object {
      return {};
    }
  }

  /// Records for [key], oldest first.
  List<BuildRecord> recordsFor(String key) => _readAll()[key] ?? const [];

  /// All keys with their records.
  Map<String, List<BuildRecord>> all() => _readAll();

  /// Appends [record] under [key], keeping the newest [keep] entries.
  void add(String key, BuildRecord record) {
    final all = _readAll();
    final list = [...?all[key], record];
    all[key] = list.length > keep ? list.sublist(list.length - keep) : list;
    _write(all);
  }

  /// Deletes every record.
  void clear() => _write({});

  void _write(Map<String, List<BuildRecord>> all) {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.$pid.tmp');
    tmp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'entries': {
          for (final e in all.entries)
            e.key: [for (final r in e.value) r.toJson()],
        },
      }),
    );
    tmp.renameSync(file.path);
  }
}
