// Shows progress for a build from your own Dart tool.
//
// For everyday use, run the CLI instead:
//   dart pub global activate flutter_build_progress
//   fbp build apk --release
import 'dart:io';

import 'package:flutter_build_progress/flutter_build_progress.dart';

Future<void> main() async {
  final code = await runFlutter(
    const RunOptions(
      flutterArgs: ['build', 'web', '--release'],
      output: OutputMode.plain,
    ),
  );
  exit(code);
}
