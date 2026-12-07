import 'package:dsh_app/tavern/tavern_quick_replies.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('adding replies on first use preserves the saved list and call order', () async {
    SharedPreferences.setMockInitialValues({
      TavernQuickReplies.key: ['saved'],
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(tavernQuickRepliesProvider.notifier);
    await Future.wait([store.add('first'), store.add('second')]);

    const expected = ['saved', 'first', 'second'];
    expect(container.read(tavernQuickRepliesProvider), expected);
    expect((await SharedPreferences.getInstance()).getStringList(TavernQuickReplies.key), expected);
  });

  test('overlapping imports keep saved replies and count each new line once', () async {
    SharedPreferences.setMockInitialValues({
      TavernQuickReplies.key: ['old', 'same'],
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(tavernQuickRepliesProvider.notifier);
    final counts = await Future.wait([
      store.addImported(['same', 'new', 'new']),
      store.addImported(['new', 'second', 'same']),
    ]);
    expect(counts, [1, 1]);
    expect(await store.addImported(['new', 'same']), 0);
    const expected = ['old', 'same', 'new', 'second'];
    expect(container.read(tavernQuickRepliesProvider), expected);
    expect((await SharedPreferences.getInstance()).getStringList(TavernQuickReplies.key), expected);
  });

  test('a full replacement between two cold additions keeps call order', () async {
    SharedPreferences.setMockInitialValues({
      TavernQuickReplies.key: ['old'],
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(tavernQuickRepliesProvider.notifier);
    await Future.wait([
      store.add('before'),
      store.set(['replacement']),
      store.add('after'),
    ]);
    const expected = ['replacement', 'after'];
    expect(container.read(tavernQuickRepliesProvider), expected);
    expect((await SharedPreferences.getInstance()).getStringList(TavernQuickReplies.key), expected);
  });
}
