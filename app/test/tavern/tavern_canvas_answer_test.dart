import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas_answer.dart';
import 'package:flutter_test/flutter_test.dart';

String _direct(Map<String, Object?> reply) => 'window.dsh&&dsh.answer(${jsonEncode(reply)})';

Map<String, Object?> _reply(List<Object?> messages) => {
  'id': 'request-8',
  'ok': true,
  'result': {'pathRevision': 'rev-4', 'messages': messages, 'variables': []},
};

void main() {
  test('a snapshot omits one copy of a long selected text and delivers the complete ordered reply', () async {
    final text = List.filled(128, '客人说「雨停了」🌧\n"\\').join();
    final selected = Map.unmodifiable({'ref': 'b', 'text': text, 'data': null});
    final row = Map.unmodifiable({
      'messageId': 2155,
      'message': text,
      'swipeId': 1,
      'swipes': List.unmodifiable([
        {'ref': 'a', 'text': text, 'data': {'hp': 1}},
        selected,
        {'ref': 'c', 'text': null},
      ]),
    });
    final reply = _reply([
      {'message': text, 'swipeId': 1, 'swipes': []},
      row,
      {'message': text, 'swipeId': 0, 'swipes': [{'text': 'other'}]},
      null,
    ]);
    final direct = _direct(reply);
    final command = tavernCanvasAnswerJs('snapshot', reply);
    final saved = utf8.encode(direct).length - utf8.encode(command).length;
    expect(saved, greaterThan(utf8.encode(text).length - 256));
    expect(saved, lessThan(utf8.encode(jsonEncode(text)).length - 4));
    expect(_direct(reply), direct);

    // A script can retain and inspect the envelope as soon as dsh.answer is called.
    const receiver = '''
const vm = require('node:vm'), fs = require('node:fs');
const observed = [];
const dsh = {answer(reply) {
  if (this !== dsh) throw Error('receiver changed');
  observed.push(JSON.stringify(reply));
}};
const page = vm.createContext({window: {dsh}, dsh});
for (const command of JSON.parse(fs.readFileSync(0, 'utf8'))) vm.runInContext(command, page);
if (observed.length !== 2 || observed[0] !== observed[1]) throw Error('reply changed');
''';
    final node = await Process.start('node', ['-e', receiver]);
    final errors = node.stderr.transform(utf8.decoder).join();
    node.stdin.write(jsonEncode([direct, command]));
    await node.stdin.close();
    expect(await node.exitCode, 0, reason: await errors);
  });

  test('a short UTF-16 string can still save bytes when its UTF-8 encoding is long', () {
    final text = List.filled(70, '茶').join();
    final reply = _reply([
      {'message': text, 'swipeId': 0, 'swipes': [{'text': text}]},
    ]);
    expect(utf8.encode(tavernCanvasAnswerJs('snapshot', reply)).length, lessThan(utf8.encode(_direct(reply)).length));
  });

  test('short snapshots, failed replies and other RPC methods keep their direct commands', () {
    final short = _reply([
      {'message': '好', 'swipeId': 0, 'swipes': [{'text': '好'}]},
    ]);
    final text = List.filled(512, 'a').join();
    final long = _reply([
      {'message': text, 'swipeId': 0, 'swipes': [{'text': text}]},
    ]);
    final failure = {...long, 'ok': false, 'error': {'code': 'closedContext'}};
    expect(tavernCanvasAnswerJs('snapshot', short), _direct(short));
    expect(tavernCanvasAnswerJs('snapshot', failure), _direct(failure));
    expect(tavernCanvasAnswerJs('getChatMessages', long), _direct(long));
    expect(tavernCanvasAnswerJs('snapshot', _reply([])), _direct(_reply([])));
  });
}
