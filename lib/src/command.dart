/// What a flutter command line builds: `build apk --release`, `run -d x`...
class BuildTarget {
  /// Creates a target description.
  const BuildTarget({
    required this.kind,
    required this.target,
    required this.mode,
  });

  /// `build` or `run`.
  final String kind;

  /// `apk`, `appbundle`, `ipa`, `web`... for build; the device for run.
  final String target;

  /// `debug`, `profile` or `release`.
  final String mode;

  /// Whether this is a `flutter run`.
  bool get isRun => kind == 'run';

  /// Same target with another device/mode (from the `Launching` line).
  BuildTarget copyWith({String? target, String? mode}) => BuildTarget(
    kind: kind,
    target: target ?? this.target,
    mode: mode ?? this.mode,
  );

  /// Short label: `apk release`, `run iPhone 16 debug`.
  String get label => isRun ? 'run $target $mode' : '$target $mode';

  /// Parses flutter arguments (without the `flutter` itself).
  ///
  /// Returns null when the command is neither `build <x>` nor `run`.
  static BuildTarget? parse(List<String> args) {
    final rest = args.where((a) => a != '-v' && a != '--verbose').toList();
    final i = rest.indexWhere((a) => !a.startsWith('-'));
    if (i < 0) return null;
    final cmd = rest[i];
    String? mode;
    for (final a in rest) {
      if (a == '--release') mode = 'release';
      if (a == '--profile') mode = 'profile';
      if (a == '--debug') mode = 'debug';
    }
    if (cmd == 'build') {
      final target = rest
          .skip(i + 1)
          .firstWhere((a) => !a.startsWith('-'), orElse: () => '');
      if (target.isEmpty) return null;
      return BuildTarget(
        kind: 'build',
        target: target,
        mode: mode ?? 'release',
      );
    }
    if (cmd == 'run') {
      var device = 'device';
      for (var j = 0; j < rest.length; j++) {
        final a = rest[j];
        if ((a == '-d' || a == '--device-id') && j + 1 < rest.length) {
          device = rest[j + 1];
        } else if (a.startsWith('--device-id=')) {
          device = a.substring('--device-id='.length);
        }
      }
      return BuildTarget(kind: 'run', target: device, mode: mode ?? 'debug');
    }
    return null;
  }

  /// Parses a whole shell command line such as `fvm flutter build ipa`.
  ///
  /// Used to recognise flutter commands typed into a terminal.
  static BuildTarget? parseCommandLine(String commandLine) {
    final words = commandLine.trim().split(RegExp(r'\s+'));
    final i = words.indexWhere(
      (w) => w == 'flutter' || w.endsWith('/flutter') || w == 'flutter.bat',
    );
    if (i < 0) return null;
    return parse(words.sublist(i + 1));
  }
}
