// A ```dsh-ui fence still being written: the components already written in
// full, so the card can show them while the model writes the rest.
//
// The source is read leniently and only as far as it goes. What is kept:
// the root's finished fields, and of its `children` only the finished
// components; a `stack` or `form` still being written is kept the same way
// (its children only add below, nothing moves). A row, grid, chart or any
// other component appears only once it is complete: half a row would reflow
// as its cells arrive, half a chart would be wrong. `data` and `calc` must be
// complete before anything shows, so the first drawing is already right.

/// What a streaming source can show so far.
final class DshUiPartial {
  const DshUiPartial._(this.json, this.signature, this.tailStart, {required this.finished});

  /// The finished part, as a JSON value for the ordinary parser.
  final Map<String, Object?> json;

  /// Changes only when [json] does (where the last kept value ends): a caller
  /// can skip parsing again while it stays the same.
  final int signature;

  /// Where the component being written now starts (its `{`), to guess a
  /// placeholder from the source after it; -1 between components.
  final int tailStart;

  /// The whole JSON is written (only the closing fence is still to come).
  final bool finished;
}

/// Containers whose children are shown as they finish.
/// Containers whose `children` only grow at the end: what is finished of
/// them shows. (A `row` reflows with every cell, so it waits.)
const _growing = {'stack', 'form', 'grid', 'collapsible'};

/// Containers of `items: [{label, children}]`: finished items show, and the
/// one being written shows its label and finished children.
const _growingItems = {'tabs', 'accordion', 'carousel', 'timeline'};

/// The finished part of [source], or null while there is nothing to show
/// yet (no root type, no finished child, or `data` / `calc` unfinished).
DshUiPartial? readDshUiPartial(String source) {
  final reader = _Reader(source);
  final _Value root;
  try {
    root = reader.value(0);
  } on Object {
    // _Stop where the text is not JSON; anything else is a bug here, and a
    // half-written card must never take the message down with it.
    return null;
  }
  if (root is! _Object) return null;
  final keep = _Keep(source);
  final json = keep.root(root);
  if (json == null) return null;
  return DshUiPartial._(json, keep.signature, keep.tailStart, finished: root.done);
}

final _hex4 = RegExp(r'^[0-9a-fA-F]{4}$');
final _number = RegExp(r'^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?$');

/// Thrown where the source cannot be read further as JSON.
final class _Stop implements Exception {
  const _Stop();
}

sealed class _Value {
  _Value(this.start);
  final int start;
  int end = -1;
  bool get done => end >= 0;
}

final class _Plain extends _Value {
  _Plain(super.start, this.value);
  Object? value;
}

final class _Object extends _Value {
  _Object(super.start);
  final fields = <String, _Value>{};
}

final class _Array extends _Value {
  _Array(super.start);
  final items = <_Value>[];
}

class _Reader {
  _Reader(this.s);
  final String s;
  int i = 0;

  bool get atEnd => i >= s.length;

  /// Skips blanks and the comments a model card tolerates.
  void blank() {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
        i++;
      } else if (c == 0x2F && i + 1 < s.length && s.codeUnitAt(i + 1) == 0x2F) {
        final next = s.indexOf('\n', i);
        i = next < 0 ? s.length : next + 1;
      } else if (c == 0x2F && i + 1 < s.length && s.codeUnitAt(i + 1) == 0x2A) {
        final next = s.indexOf('*/', i + 2);
        i = next < 0 ? s.length : next + 2;
      } else {
        return;
      }
    }
  }

  /// One value; an unfinished one comes back with `done == false` (and the
  /// reader at the end of the source).
  _Value value(int depth) {
    if (depth > 64) throw const _Stop();
    blank();
    if (atEnd) throw const _Stop();
    final c = s[i];
    if (c == '{') return object(depth);
    if (c == '[') return array(depth);
    if (c == '"') return string();
    return plain();
  }

  _Object object(int depth) {
    final o = _Object(i);
    i++;
    while (true) {
      blank();
      if (atEnd) return o;
      if (s[i] == '}') {
        i++;
        o.end = i;
        return o;
      }
      if (s[i] == ',') {
        i++;
        continue;
      }
      if (s[i] != '"') throw const _Stop();
      final key = string();
      if (!key.done) return o;
      blank();
      if (atEnd) return o;
      if (s[i] != ':') throw const _Stop();
      i++;
      blank();
      if (atEnd) return o;
      final v = value(depth + 1);
      o.fields[key.value! as String] = v;
      if (!v.done) return o;
    }
  }

  _Array array(int depth) {
    final a = _Array(i);
    i++;
    while (true) {
      blank();
      if (atEnd) return a;
      if (s[i] == ']') {
        i++;
        a.end = i;
        return a;
      }
      if (s[i] == ',') {
        i++;
        continue;
      }
      final v = value(depth + 1);
      a.items.add(v);
      if (!v.done) return a;
    }
  }

  _Plain string() {
    final start = i;
    i++;
    final out = StringBuffer();
    while (i < s.length) {
      final c = s[i];
      if (c == '"') {
        i++;
        return _Plain(start, out.toString())..end = i;
      }
      if (c == r'\') {
        if (i + 1 >= s.length) break;
        final e = s[i + 1];
        switch (e) {
          case 'n':
            out.write('\n');
          case 't':
            out.write('\t');
          case 'r':
            out.write('\r');
          case 'b':
            out.write('\b');
          case 'f':
            out.write('\f');
          case 'u':
            if (i + 6 > s.length) {
              i = s.length;
              return _Plain(start, null);
            }
            final hex = s.substring(i + 2, i + 6);
            if (!_hex4.hasMatch(hex)) throw const _Stop();
            final code = int.parse(hex, radix: 16);
            out.writeCharCode(code);
            i += 4;
          default:
            out.write(e);
        }
        i += 2;
        continue;
      }
      out.write(c);
      i++;
    }
    i = s.length;
    return _Plain(start, null);
  }

  /// A number, `true`, `false` or `null`: finished only once something
  /// follows it (`12` may still become `120`).
  _Plain plain() {
    final start = i;
    while (i < s.length && !' \n\r\t,]}/'.contains(s[i])) {
      i++;
    }
    if (atEnd) return _Plain(start, null);
    final text = s.substring(start, i);
    final Object? value = switch (text) {
      'true' => true,
      'false' => false,
      'null' => null,
      // JSON's own number syntax only: no NaN, Infinity, hex or `+1`.
      _ when _number.hasMatch(text) => switch (num.tryParse(text)) {
        final num n when n.isFinite => n,
        _ => throw const _Stop(),
      },
      _ => throw const _Stop(),
    };
    return _Plain(start, value)..end = i;
  }
}

/// Picks what to keep and remembers where the kept part ends.
class _Keep {
  _Keep(this.source);
  final String source;
  int signature = 0;
  int tailStart = -1;

  Object? whole(_Value v) {
    signature = v.end > signature ? v.end : signature;
    return switch (v) {
      _Plain(:final value) => value,
      _Object(:final fields) => {for (final e in fields.entries) e.key: whole(e.value)},
      _Array(:final items) => [for (final item in items) whole(item)],
    };
  }

  Map<String, Object?>? root(_Object root) {
    if (root.done) return whole(root) as Map<String, Object?>;
    for (final key in const ['data', 'calc']) {
      final v = root.fields[key];
      if (v != null && !v.done) return null;
    }
    final kept = growing(root);
    if (kept == null) return null;
    return kept;
  }

  /// A container still being written (see [_growing], [_growingItems]): its
  /// finished fields and what is finished inside; null when nothing is.
  Map<String, Object?>? growing(_Object o) {
    final type = o.fields['type'];
    if (type is! _Plain || !type.done) return null;
    final key = _growing.contains(type.value)
        ? 'children'
        : _growingItems.contains(type.value)
        ? 'items'
        : null;
    if (key == null) return null;
    final list = o.fields[key];
    if (list is! _Array) return null;
    final kept = key == 'children' ? children(list) : items(list);
    if (kept.isEmpty) return null;
    return {...fields(o, except: key), key: kept};
  }

  /// [o]'s finished fields but [except].
  Map<String, Object?> fields(_Object o, {required String except}) => {
    for (final e in o.fields.entries)
      if (e.key != except && e.value.done) e.key: whole(e.value),
  };

  /// Finished children, and what is finished of a growing one being written;
  /// any other one being written waits, guessed from its source meanwhile.
  List<Object?> children(_Array list) {
    final kept = <Object?>[];
    for (final item in list.items) {
      if (item.done) {
        kept.add(whole(item));
      } else if (item is _Object) {
        final inner = growing(item);
        if (inner != null) {
          kept.add(inner);
        } else {
          tailStart = item.start;
        }
      }
    }
    return kept;
  }

  /// Finished sections, and the one being written once its label is: a tab
  /// shows up with its title, then its content part by part.
  List<Object?> items(_Array list) {
    final kept = <Object?>[];
    for (final item in list.items) {
      if (item.done) {
        kept.add(whole(item));
        continue;
      }
      if (item is! _Object) continue;
      final label = item.fields['label'];
      if (label is! _Plain || !label.done) {
        tailStart = item.start;
        continue;
      }
      final inner = item.fields['children'];
      kept.add({
        ...fields(item, except: 'children'),
        'children': inner is _Array ? children(inner) : const <Object?>[],
      });
    }
    return kept;
  }
}
