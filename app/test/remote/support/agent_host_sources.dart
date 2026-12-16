import 'dart:io';
import 'dart:typed_data';

/// The agent host's package as it is in the repository.
Map<String, Uint8List> agentHostSources() {
  const root = '../runtime/agent-host';
  return {
    for (final file in [
      File('$root/package.json'),
      for (final part in ['bin', 'lib']) ...Directory('$root/$part').listSync(recursive: true).whereType<File>(),
    ])
      file.path.replaceAll(r'\', '/').substring(root.length + 1): file.readAsBytesSync(),
  };
}
