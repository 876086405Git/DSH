import 'dart:convert';

import 'package:dsh_tavern/src/mvu/mvu.dart';
import 'package:test/test.dart';

MvuJson _state(MvuResult result) => result.data['stat_data'] as MvuJson;

MvuJson _objectSchema(MvuJson properties, {bool extensible = true}) => <String, Object?>{
  'type': 'object',
  'extensible': extensible,
  'properties': properties,
};

void main() {
  test('messages without extracted commands still accept parsed feedback after expansion', () async {
    for (final blocksOnly in [false, true]) {
      final phases = <MvuPhaseKind>[];
      final result = await updateMvu(
        'original',
        {
          'stat_data': {'counter': 0},
        },
        blocksOnly: blocksOnly,
        expand: (_) async => blocksOnly ? "_.add('counter', 100);" : '普通文本 🌊',
        onPhase: (phase) async {
          phases.add(phase.kind);
          if (phase.kind == MvuPhaseKind.parsed) {
            expect(phase.originalMessage, 'original');
            expect(phase.commands, isEmpty);
            phase.commands.add(MvuCommand(type: 'add', fullMatch: 'feedback', args: ['counter', '1']));
          }
        },
      );
      expect(phases, [MvuPhaseKind.started, MvuPhaseKind.parsed, MvuPhaseKind.ended]);
      expect(result.issues, isEmpty);
      expect(_state(result)['counter'], 1);
    }
  });

  test('schema sampling skips the first control entries and detaches retained metadata', () async {
    const marker = r'$__META_EXTENSIBLE__$';
    final meta = <String, Object?>{
      r'$arrayMeta': true,
      r'$meta': {
        'extensible': {
          'gate': [1],
        },
        'template': {
          'seed': [2],
        },
      },
    };
    final previous = <String, Object?>{
      'stat_data': {
        'hp': 2,
        'inventory': [
          meta,
          <String, Object?>{'slot': 4},
        ],
        'duplicate': [marker, meta, marker, 1],
        'empty': [meta, marker],
        'literal': {r'$meta': false},
      },
    };
    final original = jsonEncode(previous);
    final result = await updateMvu("_.add('hp', 1);", previous);
    expect(result.issues, isEmpty);
    final state = result.data['stat_data'] as MvuJson;
    final properties = (result.data['schema'] as MvuJson)['properties'] as MvuJson;
    final inventory = properties['inventory'] as MvuJson;
    final element = inventory['elementType'] as MvuJson;
    expect((element['properties'] as MvuJson).keys, ['slot']);
    expect((properties['duplicate'] as MvuJson)['elementType'], {'type': 'string'});
    expect((properties['empty'] as MvuJson)['elementType'], {'type': 'any'});
    final literal = (properties['literal'] as MvuJson)['properties'] as MvuJson;
    expect((literal[r'$meta'] as MvuJson)['type'], 'boolean');

    ((inventory['extensible'] as MvuJson)['gate'] as List<Object?>).add(3);
    ((inventory['template'] as MvuJson)['seed'] as List<Object?>).add(4);
    expect((state['inventory'] as List<Object?>).first, meta);
    expect(state['duplicate'], [marker, meta, marker, 1]);
    expect(jsonEncode(previous), original);
  });

  test('closed update and patch blocks preserve literal paths and partial success', () async {
    final previous = <String, Object?>{
      'stat_data': <String, Object?>{
        'counter': 0,
        'label': 'before',
        'a.b': <String, Object?>{
          'x/y': <String, Object?>{'~z': 1},
        },
        '': 0,
      },
      'other': <String, Object?>{'preserved': true},
    };
    final original = jsonEncode(previous);
    const message = r'''🧭 don't run _.add('counter', 100);
<thinking><analysis>_.add('counter', 1000);</analysis></thinking>
<UpdateVariable>
_.add('counter', 1);
<JSONPatch>
[
  {"op":"replace","path":"/label","value":"</UpdateVariable> _.add('counter', 900);"},
  {"op":"delta","path":"/a.b/x~1y/~0z","value":2},
  {"op":"replace","path":"/","value":7}
]
</JSONPatch>
_.add('missing', 1);
_.add('counter', 1);
</UpdateVariable>''';
    List<MvuCommand>? parsed;
    final result = await updateMvu(
      message,
      previous,
      blocksOnly: true,
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) {
          parsed = phase.commands;
          expect(phase.originalMessage, message);
        }
      },
    );
    expect(_state(result), {
      'counter': 2,
      'label': "</UpdateVariable> _.add('counter', 900);",
      'a.b': {
        'x/y': {'~z': 3},
      },
      '': 7,
    });
    expect(result.data['other'], previous['other']);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, 'command_path_missing');
    expect(result.issues.single.offset, message.indexOf("_.add('missing'"));
    expect(parsed, hasLength(6));
    expect(parsed!.where((command) => command.reason == 'json_patch'), hasLength(3));
    expect(jsonEncode(previous), original);

    final bare = await updateMvu("_.add('counter', 3);", result.data);
    expect(_state(bare)['counter'], 5);
    final automatic = await updateMvu("_.add('counter', 3);", result.data, blocksOnly: true);
    expect(_state(automatic)['counter'], 2);
    final truncated = await updateMvu("<update>_.add('counter', 9);", result.data, blocksOnly: true);
    expect(_state(truncated)['counter'], 2);
    expect(truncated.issues.single.code, 'unclosed_update');
  });

  test('legacy commands retain absolute offsets across quoted calls and multiline reasons', () async {
    const first = '''_.set('note',"_.add('n',99);");''';
    const reason = "保留 _.add('n',80);";
    const invalid = "_.add('n',2)";
    const last = "_.add('n',3);";
    const message = '🧭 <update>$first \n  //$reason\n$invalid $last</update>';
    late List<MvuCommand> parsed;
    final result = await updateMvu(
      message,
      {
        'stat_data': {'n': 0, 'note': ''},
      },
      blocksOnly: true,
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) parsed = phase.commands;
      },
    );
    expect(_state(result), {'n': 3, 'note': "_.add('n',99);"});
    expect(parsed.map((c) => (c.offset, c.fullMatch, c.reason)), [
      (message.indexOf(first), '$first \n  //$reason', reason),
      (message.indexOf(last), last, ''),
    ]);
    expect(result.issues.map((i) => (i.offset, i.source)), [(message.indexOf(invalid), invalid)]);
  });

  test('automatic updates accept whole commands in closed ranges of the expanded text', () async {
    const expanded = """🧭 _.add('n', 100);
<update>_.add('n', 1);<VariableUpdate>_.add('n', 2);</VariableUpdate></update><update></update>
<update>_.add('n',</update>
3);
<update>_.add('n', 200);<UpdateVariable>_.add('n', 4);</UpdateVariable>""";
    late List<MvuCommand> parsed;
    final result = await updateMvu(
      '{{body}}',
      <String, Object?>{
        'stat_data': <String, Object?>{'n': 0},
      },
      expand: (_) => expanded,
      blocksOnly: true,
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) parsed = phase.commands;
      },
    );
    expect(_state(result)['n'], 7);
    expect(parsed.map((c) => c.offset), [
      for (final n in [1, 2, 4]) expanded.indexOf("_.add('n', $n);"),
    ]);
    expect(result.issues.map((i) => (i.code, i.offset)), [
      ('unclosed_update', expanded.indexOf("<update>_.add('n', 200)")),
      ('invalid_command', expanded.indexOf("_.add('n',</update>")),
    ]);
  });

  test('patch structure errors discard one block while valid commands continue', () async {
    final data = <String, Object?>{
      'stat_data': <String, Object?>{'counter': 11, 'label': 'old'},
    };
    const message = r'''<VariableUpdate>
<JSONPatch>
<think>internal reasoning is excluded</think>
[{"op":"replace","path":"/counter","value":12}]
</JSONPatch>
_.add('missing', 1);
<JSONPatch>
[{"op":"replace","path":"/counter","value":99},{"op":42,"path":"/label"}]
</JSONPatch>
<JSON_Patch>
[{"op":"copy","path":"/label","from":"/counter"}]
</JSON_Patch>
_.add('counter', 100)
_.add('counter', 1);
</VariableUpdate>
<JSONPatch>
- op: replace
  path: /label
  value: |
    literal </JSONPatch> and <think> tags
</JSONPatch>''';
    final result = await updateMvu(message, data, blocksOnly: true);
    expect(_state(result)['counter'], 13);
    expect((_state(result)['label'] as String).trimRight(), 'literal </JSONPatch> and <think> tags');
    expect(
      result.issues.map((issue) => issue.code),
      unorderedEquals(['command_path_missing', 'invalid_patch', 'unsupported_patch_operation', 'invalid_command']),
    );
    final ignoredTail = await updateMvu("<think>_.add('counter', 500);", result.data);
    expect(_state(ignoredTail)['counter'], 13);
  });

  test('nested reasoning preserves offsets of the following update', () async {
    final hidden = '思考🧭\r\n' * 256;
    const command = "_.add('counter', 1);";
    final message =
        '<Thinking>$hidden<analysis><unknown>$command</thinking>\n</analysis>'
        '$command</THINKING><UpdateVariable>$command</UpdateVariable>';
    late List<MvuCommand> parsed;
    final result = await updateMvu(
      message,
      <String, Object?>{
        'stat_data': <String, Object?>{'counter': 3},
      },
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) parsed = phase.commands;
      },
    );
    expect(result.issues, isEmpty);
    expect(_state(result)['counter'], 4);
    expect(parsed.single.fullMatch, command);
    expect(parsed.single.offset, message.lastIndexOf(command));
  });

  test('line and block comments cannot execute commands and preserve source offsets', () async {
    const message = r'''<UpdateVariable>// _.add('hp', 100);
/* _.add('hp', 100); */
_.set('label', 'https://example.invalid/a/*literal*/');
_.add('hp', -1);
_.add('missing', 1);
</UpdateVariable>''';
    final result = await updateMvu(message, <String, Object?>{
      'stat_data': <String, Object?>{'hp': 100, 'label': ''},
    }, blocksOnly: true);
    expect(_state(result), {'hp': 99, 'label': 'https://example.invalid/a/*literal*/'});
    expect(result.issues.single.code, 'command_path_missing');
    expect(result.issues.single.offset, message.indexOf("_.add('missing'"));
  });

  test('JSON Patch inserts and removes exact object member names', () async {
    final previous = <String, Object?>{
      'stat_data': {
        'scores': {'7': 11, '007': 2, '': 9, 'bracket]': 1},
        'shelf': [0, 2],
      },
      'schema': _objectSchema({
        'scores': _objectSchema({
          '7': {'type': 'number', 'required': true},
          '007': {'type': 'number', 'required': false},
          '': {'type': 'number', 'required': false},
          'bracket]': {'type': 'number', 'required': false},
        }, extensible: false),
        'shelf': {'type': 'array', 'extensible': true},
      }),
    };
    Future<MvuResult> patch(MvuJson data, List<MvuJson> ops) =>
        updateMvu('<JSONPatch>${jsonEncode(ops)}</JSONPatch>', data, blocksOnly: true);

    final inserted = await patch(previous, [
      {'op': 'add', 'path': '/scores/007', 'value': 33},
      {'op': 'add', 'path': '/scores/bracket]', 'value': 4},
      {'op': 'add', 'path': '/shelf/1', 'value': 1},
    ]);
    expect(inserted.issues, isEmpty);
    expect(_state(inserted), {
      'scores': {'7': 11, '007': 33, '': 9, 'bracket]': 4},
      'shelf': [0, 1, 2],
    });
    final removed = await patch(inserted.data, [
      {'op': 'remove', 'path': '/scores/007'},
      {'op': 'remove', 'path': '/scores/'},
    ]);
    expect(removed.issues, isEmpty);
    expect(_state(removed)['scores'], {'7': 11, 'bracket]': 4});
  });

  test('a legacy reason named json_patch keeps its command syntax after parsed feedback', () async {
    const message = '''<update>
_.remove(scores['']); //json_patch
<JSONPatch>[{"op":"add","path":"/scores/007","value":2}]</JSONPatch>
</update>''';
    for (final roundTrip in [false, true]) {
      final result = await updateMvu(
        message,
        {
          'stat_data': {
            'scores': {'': 9, '007': 1},
          },
          'schema': _objectSchema({'scores': _objectSchema({})}),
        },
        blocksOnly: true,
        onPhase: roundTrip
            ? (phase) async {
                if (phase.kind == MvuPhaseKind.parsed) {
                  phase.commands = [
                    for (final c in phase.commands)
                      MvuCommand(type: c.type, fullMatch: c.fullMatch, args: c.args, reason: c.reason),
                  ];
                }
              }
            : null,
      );
      expect(_state(result)['scores'], {'': 9, '007': 2});
      expect(result.issues.map((issue) => issue.code), ['command_target']);
    }
  });

  test('a json_patch comment preserves quoted paths and literal dotted keys', () async {
    const message = '''<update>
_.add('hp', 1); //json_patch
_.add(a.b, 2); //json_patch
<JSONPatch>[{"op":"delta","path":"/a/b","value":4}]</JSONPatch>
</update>''';
    for (final feedback in [false, true]) {
      final result = await updateMvu(
        message,
        {
          'stat_data': {
            'hp': 3,
            'a.b': 10,
            'a': {'b': 20},
          },
        },
        blocksOnly: true,
        onPhase: feedback ? (phase) async {} : null,
      );
      expect(result.issues, isEmpty);
      expect(_state(result), {
        'hp': 4,
        'a.b': 12,
        'a': {'b': 24},
      });
      expect((result.data['display_data'] as MvuJson)['a.b'], '10->12 (json_patch)');
      final delta = result.data['delta_data'] as MvuJson;
      expect(delta['a.b'], '10->12 (json_patch)');
      expect((delta['a'] as MvuJson)['b'], '20->24 (json_patch)');
    }
  });

  test('removing a literal dotted property leaves the namesake array intact', () async {
    final removed = await updateMvu("_.remove('a.0'); //json_patch", {
      'stat_data': {
        'a.0': 99,
        'a': [10, 20],
      },
    });
    expect(removed.issues, isEmpty);
    expect(_state(removed), {
      'a': [10, 20],
    });
  });

  test('literal collections and required fields use their own schema', () async {
    final protected = await updateMvu("_.remove('a.0'); //json_patch\n_.insert('a.b', 'new', 1); //json_patch", {
      'stat_data': {
        'a.0': 99,
        'a.b': <String, Object?>{},
        'a': {'0': 10, 'b': <String, Object?>{}},
      },
      'schema': _objectSchema({
        'a.0': {'type': 'number', 'required': true},
        'a.b': _objectSchema({}, extensible: false),
        'a': _objectSchema({'b': _objectSchema({})}),
      }),
    });
    expect(protected.issues.map((e) => e.code), ['command_schema', 'command_schema']);
    expect(_state(protected)['a.0'], 99);
    expect(_state(protected)['a.b'], isEmpty);
  });

  test('changing a parsed legacy command makes the replacement use patch paths', () async {
    for (final inPlace in [false, true]) {
      final result = await updateMvu(
        "_.add('hp', 1); //json_patch",
        {
          'stat_data': {
            'a.b': 3,
            'a': {'b': 20},
          },
        },
        onPhase: (phase) async {
          if (phase.kind != MvuPhaseKind.parsed) return;
          final command = phase.commands.single;
          if (inPlace) {
            command.args[0] = 'a.b';
          } else {
            phase.commands = [
              MvuCommand(type: command.type, fullMatch: command.fullMatch, args: ['a.b', 1], reason: command.reason),
            ];
          }
        },
      );
      expect(result.issues, isEmpty);
      expect(_state(result), {
        'a.b': 3,
        'a': {'b': 21},
      });
    }
  });

  test('changing only the command type also identifies a new listener command', () async {
    final result = await updateMvu(
      '_.add(a.b, 1); //json_patch',
      {
        'stat_data': {
          'a.b': 3,
          'a': {'b': 20},
        },
      },
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) phase.commands.single.type = 'set';
      },
    );
    expect(result.issues, isEmpty);
    expect(_state(result), {
      'a.b': 3,
      'a': {'b': 1},
    });
  });

  test('feedback labels without a legacy call and its reason retain patch paths', () async {
    final result = await updateMvu(
      'plain',
      {
        'stat_data': {
          'a.b': 3,
          'a': {'b': 20},
        },
      },
      onPhase: (phase) async {
        if (phase.kind != MvuPhaseKind.parsed) return;
        phase.commands = [
          for (final label in ['_.not-a-call //json_patch', '_.add(listener label)', "_.add('hp', 1); //json_patch"])
            MvuCommand(type: 'add', fullMatch: label, args: ['a.b', 1], reason: 'json_patch'),
        ];
      },
    );
    expect(result.issues, isEmpty);
    expect(_state(result), {
      'a.b': 3,
      'a': {'b': 23},
    });
  });

  test('numeric object keys retain the required schema of their children', () async {
    final result = await updateMvu("_.remove('stats.2026.hp');", <String, Object?>{
      'stat_data': <String, Object?>{
        'stats': <String, Object?>{
          '2026': <String, Object?>{'hp': 100},
        },
      },
      'schema': _objectSchema(<String, Object?>{
        'stats': _objectSchema(<String, Object?>{
          '2026': _objectSchema(<String, Object?>{
            'hp': <String, Object?>{'type': 'number', 'required': true},
          }),
        }),
      }),
    });
    expect(_state(result), {
      'stats': {
        '2026': {'hp': 100},
      },
    });
    expect(result.issues.single.code, 'command_schema');
  });

  test('string array positions use bounded insertion without filling sparse gaps', () async {
    final result = await updateMvu("_.insert('items', '1000000000', 1);", <String, Object?>{
      'stat_data': <String, Object?>{
        'items': <Object?>[0],
      },
      'schema': _objectSchema(<String, Object?>{
        'items': <String, Object?>{
          'type': 'array',
          'extensible': true,
          'elementType': <String, Object?>{'type': 'number'},
        },
      }),
    });
    expect(_state(result)['items'], [0, 1]);
    expect(result.issues, isEmpty);
  });

  test('ordinal object removal checks the required property it actually selects', () async {
    final result = await updateMvu("_.remove('obj', 0);", <String, Object?>{
      'stat_data': <String, Object?>{
        'obj': <String, Object?>{'hp': 100, 'label': 'plain'},
      },
      'schema': _objectSchema(<String, Object?>{
        'obj': _objectSchema(<String, Object?>{
          'hp': <String, Object?>{'type': 'number', 'required': true},
          'label': <String, Object?>{'type': 'string'},
        }),
      }),
    });
    expect(_state(result)['obj'], {'hp': 100, 'label': 'plain'});
    expect(result.issues.single.code, 'command_schema');
  });

  test('a rejected merge into null leaves the candidate unchanged', () async {
    final result = await updateMvu("_.insert('x', 42);", <String, Object?>{
      'stat_data': <String, Object?>{'x': null},
      'schema': _objectSchema(<String, Object?>{
        'x': <String, Object?>{'type': 'any'},
      }),
    });
    expect(_state(result), {'x': null});
    expect(result.issues.single.code, 'command_type');
  });

  test('values, optional old set, arithmetic, VWD and ISO dates use real argument values', () async {
    final previous = <String, Object?>{
      'stat_data': <String, Object?>{
        'counter': 1,
        'score': <Object?>[5, 'description'],
        'nullable': 1,
        'text': '',
        'flag': false,
        'day': '2024-01-01',
        'invalidDay': '2024-99-99',
        'group': <String, Object?>{
          '项': <Object?>[1],
        },
      },
    };
    const message = r'''_.set('counter', 999, Math.pow(2, 3) + 1);
_.set('score', -100, '6');
_.add('score', 0.25);
_.set('nullable', null);
_.set('text', 'comma, and ); stay text');
_.set('group.项[0]', 7);
_.add('day', 86400000);
_.add('invalidDay', 86400000);
_.add('flag', 1);
_.set('counter', 'not a number');''';
    final result = await updateMvu(message, previous);
    expect(_state(result), {
      'counter': 9,
      'score': [6.25, 'description'],
      'nullable': null,
      'text': 'comma, and ); stay text',
      'flag': false,
      'day': '2024-01-02T00:00:00.000Z',
      'invalidDay': '2024-99-99',
      'group': {
        '项': [7],
      },
    });
    expect(result.issues.map((issue) => issue.code), ['command_type', 'command_type', 'command_value']);
    expect((result.data['delta_data'] as MvuJson)['score'], '6->6.25 ');
    expect((previous['stat_data'] as MvuJson)['counter'], 1);
  });

  test('collection edits preserve required gates, index merge and the array splice shortcut', () async {
    final previous = <String, Object?>{
      'stat_data': <String, Object?>{
        'items': <Object?>[1, 2, 3],
        'box': <String, Object?>{
          '10': 'ten',
          '2': 'two',
          'a': 0,
          'nested': <String, Object?>{
            'keep': 1,
            'list': <Object?>[1, 2, 3],
          },
        },
        'locked': 4,
      },
      'schema': _objectSchema(<String, Object?>{
        'items': <String, Object?>{
          'type': 'array',
          'extensible': false,
          'elementType': <String, Object?>{'type': 'number'},
        },
        'box': _objectSchema(<String, Object?>{}),
        'locked': <String, Object?>{'type': 'number', 'required': true},
      }),
    };
    const message = r'''_.insert('items', 4);
_.remove('items[1]');
_.remove('items', 0);
_.insert('box', {nested:{list:[9]}});
_.assign('box', 'a.b', {value:2});
_.delete('box', 0);
_.unset('locked');
_.insert('absent', 'x', 1);''';
    final result = await updateMvu(message, previous);
    expect(_state(result)['items'], [1, 3]);
    expect(_state(result)['locked'], 4);
    expect(_state(result)['box'], {
      '10': 'ten',
      'a': 0,
      'nested': {
        'keep': 1,
        'list': [9, 2, 3],
      },
      'a.b': {'value': 2},
    });
    expect(result.issues.map((issue) => issue.code), [
      'command_schema',
      'command_schema',
      'command_schema',
      'command_target',
    ]);
    expect((result.data['display_data'] as MvuJson)['items'], [1, 2, 3]);
    expect((result.data['delta_data'] as MvuJson).containsKey('items'), isFalse);
  });

  test('awaited feedback reconnects derived data and schema but keeps captured strict flags', () async {
    final previous = <String, Object?>{
      'stat_data': <String, Object?>{
        'bag': <String, Object?>{},
        'score': <Object?>[1, 'description'],
        'counter': 0,
      },
      'schema': <String, Object?>{
        ..._objectSchema(<String, Object?>{'bag': _objectSchema(<String, Object?>{}, extensible: false)}),
        'strictSet': true,
      },
    };
    final original = jsonEncode(previous);
    final phases = <MvuPhaseKind>[];
    var expanded = false;
    var endedDisplay = <String, Object?>{};
    final result = await updateMvu(
      "_.set('counter', {{amount}});",
      previous,
      expand: (source) async {
        await Future<void>.value();
        expanded = true;
        return source.replaceAll('{{amount}}', '1');
      },
      onPhase: (phase) async {
        expect(expanded, isTrue);
        phases.add(phase.kind);
        await Future<void>.value();
        final state = phase.data['stat_data'] as MvuJson;
        if (phase.kind == MvuPhaseKind.started) {
          final channel = state[r'$internal'] as MvuJson;
          (channel['display_data'] as MvuJson)['fromHook'] = 'retained';
          channel.remove('delta_data');
        } else if (phase.kind == MvuPhaseKind.parsed) {
          expect(phase.originalMessage, "_.set('counter', {{amount}});");
          expect(((state[r'$internal'] as MvuJson)['display_data'] as MvuJson)['fromHook'], 'retained');
          phase.data['schema'] = <String, Object?>{
            ..._objectSchema(<String, Object?>{'bag': _objectSchema(<String, Object?>{})}),
            'strictSet': false,
          };
          phase.commands = [
            MvuCommand(
              type: 'insert',
              fullMatch: 'listener insert',
              args: [
                'bag',
                'item',
                <String, Object?>{'n': 2},
              ],
            ),
            MvuCommand(type: 'set', fullMatch: 'listener set', args: ['score', 9]),
            MvuCommand(type: 'add', fullMatch: 'listener add', args: ['counter', 2]),
          ];
        } else if (phase.kind == MvuPhaseKind.ended) {
          endedDisplay = phase.data['display_data'] as MvuJson;
          expect(phase.data.containsKey('delta_data'), isFalse);
          // Deleting the finished derived field must not be reversed by cleanup.
          phase.data.remove('display_data');
          // The mutable comparison candidate can suppress reconciliation.
          final comparison = jsonDecode(jsonEncode(state)) as MvuJson;
          comparison.remove(r'$internal');
          phase.beforeData!['stat_data'] = comparison;
        }
      },
    );
    expect(phases, [MvuPhaseKind.started, MvuPhaseKind.parsed, MvuPhaseKind.ended]);
    expect(_state(result), {
      'bag': {
        'item': {'n': 2},
      },
      'score': 9,
      'counter': 2,
    });
    expect(endedDisplay['fromHook'], 'retained');
    expect(result.data.containsKey('display_data'), isFalse);
    expect(result.data.containsKey('delta_data'), isFalse);
    expect(_state(result).containsKey(r'$internal'), isFalse);
    expect((result.data['schema'] as MvuJson)['strictSet'], isFalse);
    expect(jsonEncode(previous), original);

    final unchanged = await updateMvu(
      "_.add('counter', 8);",
      result.data,
      onPhase: (phase) async {
        if (phase.kind == MvuPhaseKind.parsed) {
          phase.commands = [];
        }
      },
    );
    expect(_state(unchanged)['counter'], 2);
    final failure = StateError('listener rejected');
    await expectLater(
      updateMvu(
        "_.add('counter', 8);",
        result.data,
        onPhase: (phase) async {
          if (phase.kind == MvuPhaseKind.parsed) {
            throw failure;
          }
        },
      ),
      throwsA(same(failure)),
    );
    await expectLater(
      updateMvu(
        '',
        result.data,
        onPhase: (phase) async {
          if (phase.kind == MvuPhaseKind.parsed) {
            phase.commands = [
              MvuCommand(type: 'set', fullMatch: 'bad feedback', args: [42, 1]),
            ];
          }
        },
      ),
      throwsFormatException,
    );
  });

  test('nested update descriptions retain JavaScript key order, numbers and JSON escaping', () async {
    final leaf = <String, Object?>{
      '10': <Object?>[],
      '01': <String, Object?>{},
      '2': <Object?>[-0.0, 1e-7, 1e20, 1e21],
      'label': '雪"\n\\',
    };
    Object? tree = leaf;
    var expected = r'{"2":[0,1e-7,100000000000000000000,1e+21],"10":[],"01":{},"label":"雪\"\n\\"}';
    for (var level = 0; level < 120; level++) {
      if (level.isEven) {
        tree = <Object?>[tree];
        expected = '[$expected]';
      } else {
        tree = <String, Object?>{'nested': tree};
        expected = '{"nested":$expected}';
      }
    }
    final result = await updateMvu("_.set('slot', 0);", {
      'stat_data': {'slot': tree},
    });
    expect(result.issues, isEmpty);
    expect((result.data['display_data']! as MvuJson)['slot'], '$expected->0 ');
    expect((result.data['delta_data']! as MvuJson)['slot'], '$expected->0 ');
  });

  test('nonobject roots retain their values and old schema without hidden initialization', () async {
    final oldSchema = _objectSchema(<String, Object?>{
      'counter': <String, Object?>{'type': 'number'},
    });
    final previous = <String, Object?>{
      'stat_data': <String, Object?>{'counter': 1},
      'schema': oldSchema,
    };
    for (final value in <Object?>[
      null,
      <Object?>[1, 2],
      42,
      false,
      'literal',
    ]) {
      final result = await updateMvu("_.set('', ${jsonEncode(value)}); _.add('missing', 1);", previous);
      expect(result.data.containsKey('stat_data'), isTrue);
      expect(result.data['stat_data'], value);
      expect(result.data['schema'], oldSchema);
      expect(result.issues.single.code, 'command_path_missing');
    }
    final numericRoot = await updateMvu("_.set('', '4');", <String, Object?>{'stat_data': 3, 'schema': oldSchema});
    expect(numericRoot.data['stat_data'], 3);
    final describedRoot = await updateMvu("_.set('', 9);", <String, Object?>{
      'stat_data': <Object?>[2, 'memo'],
      'schema': oldSchema,
    });
    expect(describedRoot.data['stat_data'], [2, 'memo']);
    final missing = await updateMvu('', <String, Object?>{});
    expect(missing.data.containsKey('stat_data'), isFalse);
    expect(missing.data.containsKey('display_data'), isFalse);
    await expectLater(updateMvu('', <String, Object?>{'stat_data': double.infinity}), throwsFormatException);
    expect(previous['stat_data'], {'counter': 1});
  });
}
