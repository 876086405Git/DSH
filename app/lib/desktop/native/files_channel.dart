// `dsh/files` on Windows: what the engine made, opened or saved. The phone's guest file system,
// its output scan and its PDF renderer have no desktop version.

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../channels.dart';

/// What the shell would run rather than show. Opening these would let a file an agent wrote
/// start itself, so they are shown in their folder instead.
const _runnable = {
  '.exe',
  '.com',
  '.bat',
  '.cmd',
  '.scr',
  '.msi',
  '.lnk',
  '.ps1',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.wsf',
  '.hta',
  '.cpl',
  '.reg',
  '.jar',
  '.url',
};

String _extension(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 || path.lastIndexOf(RegExp(r'[\\/]')) > dot ? '' : path.substring(dot).toLowerCase();
}

Future<Object?> handleFilesChannel(String method, Object? arguments) async {
  final args = arguments is Map ? arguments : const {};
  switch (method) {
    case 'open':
      final path = args['path'] as String;
      if (_runnable.contains(_extension(path))) {
        await Process.run('explorer.exe', ['/select,$path']);
      } else {
        // explorer answers 1 even when it worked; the file's own program opens it.
        await Process.run('explorer.exe', [path]);
      }
      return null;
    case 'saveToDownloads':
      final folder = Directory('${(await getDownloadsDirectory())!.path}\\DSH-Go');
      await folder.create(recursive: true);
      final name = (args['name'] as String).split(RegExp(r'[\\/]')).last;
      final saved = await File(args['path'] as String).copy('${folder.path}\\$name');
      return saved.path;
    case 'resolveGuest':
      return null;
    case 'listOutputs':
      return const <Object?>[];
  }
  return DesktopChannels.notAvailable;
}
