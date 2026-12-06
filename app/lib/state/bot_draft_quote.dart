import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'composer_quote.dart';
import 'hosts_state.dart';

typedef BotDraftTarget = ({HostRef host, String? botId, String? roomId});

/// A quote belongs to one Bot or group on one host, and survives leaving its page.
final botDraftQuoteProvider = NotifierProvider.family<BotDraftQuote, String?, BotDraftTarget>(BotDraftQuote.new);

class BotDraftQuote extends Notifier<String?> {
  BotDraftQuote(BotDraftTarget _);

  int _revision = 0;

  @override
  String? build() => null;

  void select(String passage) {
    final quote = normalizeQuote(passage);
    if (quote.isEmpty) return;
    _revision++;
    state = quote;
  }

  void clear() {
    _revision++;
    state = null;
  }

  /// Take the quote before the send can yield, so a second send can't reuse it.
  ({String? quote, int revision}) take() {
    final quote = state;
    // Even an unquoted send supersedes an earlier send's right to restore.
    clear();
    return (quote: quote, revision: _revision);
  }

  /// Restore only if neither the user nor another send changed the draft.
  bool restore(({String? quote, int revision}) sent) {
    if (sent.revision != _revision) return false;
    state = sent.quote;
    return true;
  }
}
