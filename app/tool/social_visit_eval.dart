// From app/: dart tool/social_visit_eval.dart. See social_visit_eval_test.dart
// for the Flutter-hosted implementation. The key is inherited, never an argument.
import 'dart:io';

Future<void> main() async {
  if ((Platform.environment['DEEPSEEK_API_KEY'] ?? '').trim().isEmpty) {
    stdout.writeln('已跳过串门试跑，缺少 DEEPSEEK_API_KEY。');
    return;
  }
  final child = await Process.start(
    Platform.isWindows ? 'flutter.bat' : 'flutter',
    ['test', '--no-pub', '--reporter', 'expanded', 'tool/social_visit_eval_test.dart'],
    workingDirectory: File.fromUri(Platform.script).parent.parent.path,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  exitCode = await child.exitCode;
}
