import 'dart:async';

import 'package:dsh_app/state/phone_skills_state.dart';
import 'package:dsh_app/ui/phone/phone_skill_detail_page.dart';
import 'package:dsh_app/ui/phone/phone_skill_script_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'support.dart';

const _name = 'phone-search';
const _unavailable = <String, Object?>{'error': 'unavailable', 'detail': 'Readback unavailable.'};

Map<String, Object?> _skill(String query, {String label = '搜索词', String field = 'query'}) => {
  'name': _name,
  'display': '搜索',
  'description': '在应用里搜索',
  'whenToUse': '需要搜索时',
  'apps': ['example.app'],
  'source': 'learned',
  'state': 'trial',
  'uses': 0,
  'recent': <String>[],
  'updatedAt': 100,
  'history': [99],
  'hasScript': true,
  'script': {
    'version': 1,
    'revision': 7,
    'screen': 'main',
    'parameters': [
      {'name': query, 'label': label},
      {'name': 'scope', 'label': '范围'},
    ],
    'apps': [
      {'package': 'example.app', 'version': 3, 'signature': 'known'},
    ],
    'steps': [
      {
        'do': 'type',
        'on': {'view_id': 'example:id/$field'},
        'text': {'parameter': query},
      },
      {
        'do': 'type',
        'on': {'view_id': 'example:id/scope'},
        'text': {'parameter': 'scope'},
      },
    ],
  },
};

Map<String, Object?> _listing(Map<String, Object?> skill) => {
  'learn': true,
  'skills': [skill],
  'drafts': <Object?>[],
  'legacy': <Object?>[],
  'archived': <String>[],
};

// Exact wire replies and pending requests, not an implementation of native
// parameter renaming. The real page, controller and PhoneChannel run unchanged.
class _RenameNative extends FakePhoneNative {
  Map<String, Object?> current = _skill('query');
  Future<Map<String, Object?>>? renameReply;
  Future<Map<String, Object?>>? restoreReply;
  Future<Map<String, Object?>>? listReply;
  Future<Map<String, Object?>>? detailReply;

  @override
  void install() {
    super.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (
      call,
    ) async {
      calls.add(call);
      return switch (call.method) {
        'skills.list' => await (listReply ?? Future.value(_listing(current))),
        'skills.get' => await (detailReply ?? Future.value(current)),
        'skills.restore' => await (restoreReply ?? Future.value(_unavailable)),
        'skills.renameScriptParameter' => await (renameReply ?? Future.value(_unavailable)),
        'appInfo' => <String, Object?>{},
        _ => throw MissingPluginException(call.method),
      };
    });
  }

  List<Object?> get renames => [for (final call in callsOf('skills.renameScriptParameter')) call.arguments];
}

Map<String, Object?> _request(String parameter, String next) {
  final scope = parameter == 'scope';
  return {
    'name': _name, 'parameter': parameter, 'newName': next,
    'expectedTarget': {
      'label': scope ? '范围' : '搜索词',
      'screen': 'main',
      'apps': ['example.app'],
      'steps': [
        if (scope)
          {
            'do': 'type',
            'on': {'view_id': 'example:id/query'},
            'text': {'parameter': 'query'},
          },
        {
          'do': 'type',
          'on': {'view_id': scope ? 'example:id/scope' : 'example:id/query'},
          'text': {'parameter': parameter},
        },
      ],
    },
  };
}

Future<bool> _tryRename(WidgetTester tester, String parameter, String next) async {
  await tester.tap(find.text('〔$parameter〕'));
  await tester.pumpAndSettle();
  if (find.byType(TextField).evaluate().isEmpty) return false;
  await tester.enterText(find.byType(TextField), next);
  await tester.tap(find.widgetWithText(FilledButton, '保存'));
  await tester.pumpAndSettle();
  return true;
}

void _release(Completer<Map<String, Object?>> reply) {
  if (!reply.isCompleted) reply.complete(_unavailable);
}

void main() {
  testWidgets('one displayed archive row restores once through detail readback, then permits undo', (tester) async {
    final native = _RenameNative();
    final result = Completer<Map<String, Object?>>();
    final listing = Completer<Map<String, Object?>>();
    final detail = Completer<Map<String, Object?>>();
    final row = find.byKey(const ValueKey('phone-skill-restore'));
    List<Object?> requests() => [for (final call in native.callsOf('skills.restore')) call.arguments];
    Map<String, Object?> expected(int at) => {'name': _name, 'expectedVersion': at};
    await pumpPhone(tester, const PhoneSkillDetailPage(name: _name), native: native);
    native.restoreReply = result.future;
    native.listReply = listing.future;
    native.detailReply = detail.future;
    try {
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.tap(row);
      await settlePhone(tester);
      expect(requests(), [expected(99)]);

      native.current = {..._skill('query'), 'history': [100]};
      result.complete(native.current);
      await settlePhone(tester);
      await tester.tap(row);
      expect(requests(), [expected(99)]);
      listing.complete(_listing(native.current));
      await settlePhone(tester);
      await tester.tap(row);
      expect(requests(), [expected(99)]);
      detail.complete(native.current);
      await settlePhone(tester);

      native.restoreReply = Future.value({..._skill('query'), 'history': [101]});
      await tester.tap(row);
      await settlePhone(tester);
      expect(requests(), [expected(99), expected(100)]);
      expect(tester.takeException(), isNull);
    } finally {
      _release(result);
      if (!listing.isCompleted) listing.complete(_listing(native.current));
      if (!detail.isCompleted) detail.complete(native.current);
      await settlePhone(tester);
    }
  });

  testWidgets('a changed archive refreshes the displayed target before another restore', (tester) async {
    final native = _RenameNative();
    final result = Completer<Map<String, Object?>>();
    native.restoreReply = result.future;
    await pumpPhone(tester, const PhoneSkillDetailPage(name: _name), native: native);
    final row = find.byKey(const ValueKey('phone-skill-restore'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await settlePhone(tester);
    native.current = {..._skill('query'), 'history': [120]};
    result.complete({'error': 'changed', 'detail': 'Archive changed.'});
    await settlePhone(tester);
    native.restoreReply = Future.value(native.current);
    await tester.tap(row);
    await settlePhone(tester);
    expect([for (final call in native.callsOf('skills.restore')) call.arguments], [
      {'name': _name, 'expectedVersion': 99},
      {'name': _name, 'expectedVersion': 120},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an open rename sheet submits the selected field across a pending restore', (tester) async {
    final native = _RenameNative();
    final restore = Completer<Map<String, Object?>>();
    native.restoreReply = restore.future;
    native.renameReply = Future.value({'error': 'changed', 'detail': 'Parameter changed.'});
    await pumpPhone(tester, const PhoneSkillDetailPage(name: _name), native: native);
    final restoreRow = find.byKey(const ValueKey('phone-skill-restore'));
    await tester.ensureVisible(restoreRow);
    await tester.tap(restoreRow);
    await tester.pumpAndSettle();
    expect(native.callsOf('skills.restore'), hasLength(1));
    final scriptRow = find.byKey(const ValueKey('phone-skill-script'));
    await tester.ensureVisible(scriptRow);
    await tester.tap(scriptRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('〔query〕'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'term');
    native.current = _skill('query', label: '分类', field: 'category');
    restore.complete(native.current);
    await settlePhone(tester);
    expect(containerOf(tester).read(phoneSkillDetailProvider(_name)).value!.script!.parameters.first.label, '分类');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(native.renames, [_request('query', 'term')]);
    expect(find.textContaining('这次修改没有覆盖它'), findsOneWidget);
    expect(find.text('〔query〕'), findsOneWidget);
    expect(find.text('〔term〕'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rename waits for its native reply, list reload and detail readback before another edit', (tester) async {
    final native = _RenameNative();
    await pumpPhone(tester, const PhoneSkillScriptPage(name: _name), native: native);
    final lists = native.callsOf('skills.list').length;
    final gets = native.callsOf('skills.get').length;
    final write = Completer<Map<String, Object?>>();
    final reload = Completer<Map<String, Object?>>();
    final detail = Completer<Map<String, Object?>>();
    native.renameReply = write.future;
    native.listReply = reload.future;
    native.detailReply = detail.future;
    try {
      expect(await _tryRename(tester, 'query', 'tmp'), isTrue);
      expect(find.text('〔query〕'), findsOneWidget);

      // Both stale rows remain on screen while the first FIFO request is pending.
      // Without serialization these enqueue scope -> query, then old query -> desired.
      final second = await _tryRename(tester, 'scope', 'query');
      final third = await _tryRename(tester, 'query', 'desired');
      expect([second, third], [false, false]);
      expect(native.renames, [
        _request('query', 'tmp'),
      ]);
      expect(native.callsOf('skills.list'), hasLength(lists));

      native.current = _skill('tmp');
      write.complete(native.current);
      await settlePhone(tester);
      expect(native.callsOf('skills.list'), hasLength(lists + 1));
      expect(native.callsOf('skills.get'), hasLength(gets));
      expect(find.text('〔query〕'), findsOneWidget);
      expect(await _tryRename(tester, 'scope', 'query'), isFalse);

      reload.complete(_listing(native.current));
      await settlePhone(tester);
      expect(native.callsOf('skills.get'), hasLength(gets + 1));
      expect(find.text('〔query〕'), findsOneWidget);
      expect(await _tryRename(tester, 'scope', 'query'), isFalse);

      detail.complete(native.current);
      await settlePhone(tester);
      expect(find.text('〔query〕'), findsNothing);
      expect(find.text('〔tmp〕'), findsOneWidget);
      native.renameReply = Future.value(_unavailable);
      expect(await _tryRename(tester, 'tmp', 'desired'), isTrue);
      expect(native.renames, [
        _request('query', 'tmp'),
        _request('tmp', 'desired'),
      ]);
      expect(tester.takeException(), isNull);
    } finally {
      for (final reply in [write, reload, detail]) {
        _release(reply);
      }
      await settlePhone(tester);
    }
  });

  testWidgets('a detail reply cannot make an old row editable before the next frame', (tester) async {
    final native = _RenameNative();
    await pumpPhone(tester, const PhoneSkillScriptPage(name: _name), native: native);
    final detail = Completer<Map<String, Object?>>();
    native.current = _skill('tmp');
    native.renameReply = Future.value(native.current);
    native.detailReply = detail.future;
    try {
      expect(await _tryRename(tester, 'query', 'tmp'), isTrue);
      final gets = native.callsOf('skills.get').length;
      detail.complete(native.current);
      await tester.idle(); // Finish the reply and continuations without building a new frame.
      final current = containerOf(tester).read(phoneSkillDetailProvider(_name));
      expect(current.value!.script!.parameters.first.name, 'tmp');
      expect(find.text('〔query〕'), findsOneWidget);
      native.renameReply = Future.value(_unavailable);
      expect(await _tryRename(tester, 'query', 'desired'), isFalse);
      expect(native.renames, hasLength(1));
      expect(native.callsOf('skills.get'), hasLength(gets));

      expect(find.text('〔tmp〕'), findsOneWidget);
      expect(await _tryRename(tester, 'tmp', 'desired'), isTrue);
      expect(native.renames, [
        _request('query', 'tmp'),
        _request('tmp', 'desired'),
      ]);
      expect(tester.takeException(), isNull);
    } finally {
      _release(detail);
      await settlePhone(tester);
    }
  });

  testWidgets('cancelling the sheet and a refused rename both allow another edit', (tester) async {
    final native = _RenameNative();
    await pumpPhone(tester, const PhoneSkillScriptPage(name: _name), native: native);
    await tester.tap(find.text('〔query〕'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(native.renames, isEmpty);

    final write = Completer<Map<String, Object?>>();
    native.renameReply = write.future;
    try {
      expect(await _tryRename(tester, 'query', 'tmp'), isTrue);
      write.complete({'error': 'invalid', 'detail': 'Rename refused.'});
      await settlePhone(tester);
      native.renameReply = Future.value(_unavailable);
      expect(await _tryRename(tester, 'scope', 'range'), isTrue);
      expect(native.renames, [
        _request('query', 'tmp'),
        _request('scope', 'range'),
      ]);
      expect(tester.takeException(), isNull);
    } finally {
      _release(write);
      await settlePhone(tester);
    }
  });

  testWidgets('failed list and detail readbacks use retry instead of editing old parameters', (tester) async {
    final native = _RenameNative();
    await pumpPhone(tester, const PhoneSkillScriptPage(name: _name), native: native);
    final gets = native.callsOf('skills.get').length;
    final detail = Completer<Map<String, Object?>>();
    native.current = _skill('tmp');
    native.renameReply = Future.value(native.current);
    native.listReply = Future.value(_unavailable);
    native.detailReply = detail.future;
    try {
      expect(await _tryRename(tester, 'query', 'tmp'), isTrue);
      expect(native.callsOf('skills.get'), hasLength(gets + 1));
      expect(await _tryRename(tester, 'scope', 'query'), isFalse);
      detail.complete(_unavailable);
      await tester.idle();
      expect(containerOf(tester).read(phoneSkillDetailProvider(_name)).hasError, isTrue);
      expect(find.text('〔query〕'), findsOneWidget);
      expect(await _tryRename(tester, 'query', 'desired'), isFalse);
      expect(find.text('〔query〕'), findsNothing);
      expect(find.text('〔scope〕'), findsNothing);
      expect(find.text('重试'), findsOneWidget);

      native.detailReply = null;
      native.listReply = null;
      await tester.tap(find.text('重试'));
      await settlePhone(tester);
      expect(find.text('〔tmp〕'), findsOneWidget);
      native.renameReply = Future.value(_unavailable);
      expect(await _tryRename(tester, 'tmp', 'desired'), isTrue);
      expect(native.renames, hasLength(2));
      expect(tester.takeException(), isNull);
    } finally {
      _release(detail);
      await settlePhone(tester);
    }
  });

  for (final leaveDuringDetail in [false, true]) {
    testWidgets('leaving during ${leaveDuringDetail ? 'detail readback' : 'rename'} finishes without using a dead page', (
      tester,
    ) async {
      final native = _RenameNative();
      await pumpPhone(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const PhoneSkillScriptPage(name: _name)),
              ),
              child: const Text('Open script'),
            ),
          ),
        ),
        native: native,
      );
      await tester.tap(find.text('Open script'));
      await tester.pumpAndSettle();
      final write = Completer<Map<String, Object?>>();
      final detail = Completer<Map<String, Object?>>();
      native.renameReply = write.future;
      native.detailReply = detail.future;
      try {
        expect(await _tryRename(tester, 'query', 'tmp'), isTrue);
        native.current = _skill('tmp');
        if (leaveDuringDetail) {
          write.complete(native.current);
          await settlePhone(tester);
        }
        final gets = native.callsOf('skills.get').length;
        Navigator.of(tester.element(find.byType(PhoneSkillScriptPage))).pop();
        await tester.pumpAndSettle();
        if (!write.isCompleted) write.complete(native.current);
        detail.complete(native.current);
        await settlePhone(tester);
        expect(find.byType(PhoneSkillScriptPage), findsNothing);
        expect(native.callsOf('skills.get'), hasLength(gets));
        expect(tester.takeException(), isNull);
      } finally {
        _release(write);
        _release(detail);
        await settlePhone(tester);
      }
    });
  }
}
