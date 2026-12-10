import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

Future<void> main(List<String> args) async {
  final reader = sqlite3.open(args.single, mode: OpenMode.readOnly);
  try {
    reader.select('SELECT count(*) FROM sqlite_schema');
    stdout.writeln('ready');
    await stdout.flush();
    await stdin.drain<void>();
  } finally {
    reader.close();
  }
}
