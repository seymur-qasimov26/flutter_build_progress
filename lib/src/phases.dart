/// Build phases recognised in `flutter build` / `flutter run` output.
///
/// The ids are stable: they are written to the shared history file that the
/// CLI and the VS Code extension both read.
enum BuildPhase {
  /// `Launching lib/main.dart on <device> in <mode> mode...` (flutter run).
  launch('launch', 'Launching'),

  /// `Resolving dependencies...` / `Got dependencies!`.
  resolve('resolve', 'Resolving dependencies'),

  /// `Running pod install...`.
  pod('pod', 'pod install'),

  /// `Running Gradle task 'assembleRelease'...`.
  gradle('gradle', 'Gradle'),

  /// `Running Xcode build...`, `Archiving ...`, `Building macOS application...`.
  xcode('xcode', 'Xcode'),

  /// `Building Windows application...`.
  windows('windows', 'Windows build'),

  /// `Building Linux application...`.
  linux('linux', 'Linux build'),

  /// `Compiling lib/main.dart for the Web...`.
  web('web', 'Compiling for the web'),

  /// First `✓ Built ...` line.
  built('built', 'Built'),

  /// `Building App Store IPA...`.
  ipa('ipa', 'Exporting IPA'),

  /// `Installing build/...apk...` (flutter run).
  install('install', 'Installing'),

  /// `Syncing files to device ...` (flutter run).
  sync('sync', 'Syncing files');

  const BuildPhase(this.id, this.label);

  /// Stable id used in the history file.
  final String id;

  /// Human readable name for progress lines.
  final String label;

  /// Looks a phase up by [id]; null when unknown.
  static BuildPhase? byId(String id) {
    for (final p in values) {
      if (p.id == id) return p;
    }
    return null;
  }
}

final _ansi = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07]*\x07');
final _verbosePrefix = RegExp(r'^\[\s*[+0-9a-z ]*(?:ms|s)?\s*\]\s?');

/// Removes ANSI escapes and flutter's `-v` timestamp prefix (`[ +12 ms] `).
String cleanLine(String raw) {
  var s = raw.replaceAll(_ansi, '');
  // Spinner redraws use backspaces and carriage returns; keep the last frame.
  final cr = s.lastIndexOf('\r');
  if (cr >= 0 && cr < s.length - 1) s = s.substring(cr + 1);
  s = s.replaceAll(RegExp(r'[\b\r]'), '');
  return s.replaceFirst(_verbosePrefix, '').trimRight();
}

/// Whether [raw] carries flutter's verbose prefix.
bool isVerboseLine(String raw) =>
    _verbosePrefix.hasMatch(raw.replaceAll(_ansi, ''));

final _phasePatterns = <BuildPhase, RegExp>{
  BuildPhase.launch: RegExp(r'^Launching .+ in (debug|profile|release) mode'),
  BuildPhase.resolve: RegExp(
    r'^(Resolving dependencies|Got dependencies|Downloading packages|Running "flutter pub get")',
  ),
  BuildPhase.pod: RegExp(r'^Running pod install'),
  BuildPhase.gradle: RegExp(r"^Running Gradle task '"),
  BuildPhase.xcode: RegExp(
    r'^(Running Xcode build|Archiving \S|Building macOS application|Building \S+ for (device|simulator))',
  ),
  BuildPhase.windows: RegExp(r'^Building Windows application'),
  BuildPhase.linux: RegExp(r'^Building Linux application'),
  BuildPhase.web: RegExp(r'^Compiling .+ for the Web'),
  BuildPhase.built: RegExp(r'^✓ Built '),
  BuildPhase.ipa: RegExp(r'^Building .*IPA'),
  BuildPhase.install: RegExp(r'^Installing \S'),
  BuildPhase.sync: RegExp(r'^Syncing files to device'),
};

/// Detects which phase a cleaned output [line] starts, if any.
BuildPhase? detectPhase(String line) {
  for (final e in _phasePatterns.entries) {
    if (e.value.hasMatch(line)) return e.key;
  }
  return null;
}

final _launch = RegExp(
  r'^Launching .+ on (.+?) in (debug|profile|release) mode',
);

/// `(device, mode)` from a `Launching ... on X in debug mode...` line.
(String device, String mode)? parseLaunch(String line) {
  final m = _launch.firstMatch(line);
  return m == null ? null : (m.group(1)!, m.group(2)!);
}

final _ready = RegExp(
  r'^(Flutter run key commands|A Dart VM Service on .+ is available|'
  r'The Flutter DevTools debugger and profiler)',
);

/// True when `flutter run` has finished building and the app is running.
bool isRunReady(String line) => _ready.hasMatch(line);

final _steps = <BuildPhase, RegExp>{
  BuildPhase.gradle: RegExp(r'^> Task :'),
  BuildPhase.xcode: RegExp(
    r'^(CompileSwift|SwiftCompile|CompileC|Ld|CodeSign|ProcessInfoPlistFile|'
    r'CopySwiftLibs|PhaseScriptExecution|SwiftDriver\w*|SwiftEmitModule|'
    r'GenerateDSYMFile|CompileAssetCatalog\w*|CompileStoryboard|CompileXIB|'
    r'Copy|MkDir|Touch|Libtool|ProcessProductPackaging\w*|'
    r'SwiftExplicitDependency\w*|ScanDependencies|Validate\w*|'
    r'RegisterExecutionPolicyException|WriteAuxiliaryFile|'
    r'CreateBuildDirectory|ExtractAppIntentsMetadata|LinkStoryboards|'
    r'SwiftMergeGeneratedHeaders) ',
  ),
};

/// True when [line] (seen while [phase] is running) is one unit of work —
/// a Gradle task or an Xcode build step. Only visible with `flutter -v`.
bool isStepLine(BuildPhase phase, String line) =>
    _steps[phase]?.hasMatch(line) ?? false;

final _problem = RegExp(
  r'(^FAILURE|^BUILD FAILED|^\* What went wrong|^Error|^error:|: error:|^e: |'
  r'Exception|^Target \S+ failed|failed with exit code|^Could not|^> (?!Task |Configure ))',
);

/// Lines worth showing when a build fails.
bool isProblemLine(String line) => _problem.hasMatch(line);
