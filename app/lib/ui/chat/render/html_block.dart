// A ```html fence in a reply: the code, or the page it makes. A whole page
// (doctype, <html> or <body>) opens as the page once written; a fragment
// opens as code with 「预览」 in its header. Either way the other is one tap
// away, and the choice stays while the reply is on screen. The page runs in
// the same sandboxed card as a ```dsh-app (no bridge into the app, https
// only, measured height, a few live at once).

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/smooth_size.dart';
import '../../theme/theme.dart';
import '../dsh_ui/dsh_ui_app_document.dart' show dshAppTitle, dshAppTooLarge;
import '../dsh_ui/dsh_ui_app_session.dart' show dshAppWebViewSupported;
import '../dsh_ui/dsh_ui_app_view.dart';
import 'code_block.dart';

final _page = RegExp(r'<!doctype\s+html|<html[\s>]|<body[\s>]', caseSensitive: false);

/// A whole page rather than a fragment: what opens as the page by default.
bool isHtmlPage(String source) => _page.hasMatch(source.length > 4096 ? source.substring(0, 4096) : source);

/// Whether ```html fences get a preview on this device (a WebView).
bool get htmlPreviewSupported => dshAppWebViewSupported;

class HtmlFenceBlock extends StatefulWidget {
  const HtmlFenceBlock({super.key, required this.code, required this.closed});

  /// The fence's text, cursor removed.
  final String code;

  /// Written in full: only then can it be shown as a page.
  final bool closed;

  @override
  State<HtmlFenceBlock> createState() => _HtmlFenceBlockState();
}

class _HtmlFenceBlockState extends State<HtmlFenceBlock> {
  /// Page or code, as last chosen for a source (this run): a block scrolled
  /// away and back keeps it.
  static final _chosen = <int, bool>{};

  void _show(int key, bool page) {
    Feel.tick();
    setState(() {
      _chosen.remove(key);
      _chosen[key] = page;
      if (_chosen.length > 64) _chosen.remove(_chosen.keys.first);
    });
  }

  @override
  Widget build(BuildContext context) {
    // While the fence streams it is code, and nothing below is worked out:
    // this build runs on every token.
    final source = widget.code.trimRight();
    final runnable = widget.closed && source.isNotEmpty && !dshAppTooLarge(source);
    final key = runnable ? source.hashCode : 0;
    final page = runnable && (_chosen[key] ?? isHtmlPage(source));
    final child = page
        ? DshAppLive(
            key: ValueKey(source),
            source: source,
            title: dshAppTitle(source) ?? context.l10n.chatHtmlPage,
            html: true,
            onSource: () => _show(key, false),
          )
        : CodeBlock(
            code: widget.code,
            language: 'html',
            replyActions: true,
            onPreview: runnable ? () => _show(key, true) : null,
          );
    // The page is a platform view: never scaled or faded out. What leaves goes
    // at once (a WebView is released the moment code is chosen, and two never
    // overlap); what comes fades in while the height glides.
    final duration = AppMotion.of(context, AppMotion.standard);
    return SmoothSize(
      duration: duration,
      curve: AppMotion.std,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        reverseDuration: Duration.zero,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
        child: KeyedSubtree(key: ValueKey(page), child: child),
      ),
    );
  }
}
