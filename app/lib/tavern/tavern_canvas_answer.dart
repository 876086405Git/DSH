import 'dart:convert';

/// The reply sent back to the canvas page that made the call.
String tavernCanvasAnswerJs(Object? method, Map<String, Object?> reply) {
  final argument = method == 'snapshot' && reply['ok'] == true ? _snapshotArgument(reply) : null;
  return 'window.dsh&&dsh.answer(${argument ?? jsonEncode(reply)})';
}

String? _snapshotArgument(Map<String, Object?> reply) {
  final result = reply['result'];
  if (result is! Map<Object?, Object?>) return null;
  final messages = result['messages'];
  if (messages is! List<Object?>) return null;

  final indices = <int>[];
  var saved = 0;
  for (var i = 0; i < messages.length; i++) {
    if (messages[i] case {'message': final String text, 'swipeId': final int id, 'swipes': final List<Object?> swipes}) {
      if (id < 0 || id >= swipes.length || text.length - 2 <= i.toString().length + 1) continue;
      if (swipes[id] case {'text': final String selected} when selected == text) {
        indices.add(i);
        saved += text.length - 2; // At least this many bytes replacing a quoted string with null.
      }
    }
  }
  if (indices.isEmpty) return null;

  // Restore only the selected swipes, before the page or a script can see the reply.
  final restore = '(r=>{const a=${jsonEncode(indices)};for(let k=0;k<a.length;k++){'
      'const m=r.result.messages[a[k]];m.swipes[m.swipeId].text=m.message}return r})(';
  final overhead = restore.length + 1;
  if (saved <= overhead) {
    // Only borderline packets need exact UTF-8 and escape sizes.
    var exact = 0;
    for (final i in indices) {
      final row = messages[i] as Map<Object?, Object?>;
      exact += utf8.encode(jsonEncode(row['message'])).length - 4;
    }
    if (exact <= overhead) return null;
  }

  final rows = List<Object?>.of(messages);
  for (final i in indices) {
    final row = messages[i] as Map<Object?, Object?>;
    final id = row['swipeId'] as int;
    final swipes = List<Object?>.of(row['swipes'] as List<Object?>);
    final swipe = swipes[id] as Map<Object?, Object?>;
    swipes[id] = {...swipe, 'text': null};
    rows[i] = {...row, 'swipes': swipes};
  }
  final packed = {...reply, 'result': {...result, 'messages': rows}};
  return '$restore${jsonEncode(packed)})';
}
