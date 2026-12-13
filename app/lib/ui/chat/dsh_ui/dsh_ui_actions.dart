// Long-press on a dsh-ui card: a small sheet of what can be done with it.
//
//   card     保存图片 · 分享图片 · 复制文字 (its one-line summary)
//   piece    全屏查看 (where full screen adds something) · 保存图片 ·
//            分享图片 · 复制数据 (CSV, charts and tables) · 复制文字 (model cards)
//
// A piece is a chart, plot or table ([DshUiPieceActions], wrapped round it by
// `DshUiNodeView`), in a model card or a plugin view alike: a plugin view
// gets full screen this way without the key's band changing its layout.
// Its pictures are of the piece alone (a wide table whole), under the card's
// title; the card's are of the card as it is shown.
//
// Who gets the press. A piece always: its touch readout or sideways scroll
// gives way once the finger has rested. The rest of a model card only where
// nothing under the finger takes touches of its own (an option, a slider, a
// stepper, a link: a Listener, a hand cursor or a tappable span on the
// hit-test path): there the press never joins the gesture arena at all,
// so resting on a slider and then dragging works as before. Inside a card
// the press wins over the message's text selection (it joined the arena
// first, from deeper down, so its timer runs out first); outside the card
// the message's own long-press (select text, its menu) is unchanged.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../theme/app_icons.dart';
import '../widgets/image_actions.dart' show saveImageToGallery, shareImageFile;
import '../widgets/message_actions.dart' show copyMessage;
import '../widgets/message_menu.dart' show MenuItem, MenuSheet, MenuTextPreview;
import 'dsh_ui_actions_csv.dart';
import 'dsh_ui_actions_image.dart';
import 'dsh_ui_fullscreen.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_widgets.dart' show DshUiNodeView;

/// What a card's or piece's long-press sheet offers, in its order.
enum DshUiCardAction {
  fullscreen(AppIcons.fullscreen),
  saveImage(AppIcons.save),
  shareImage(AppIcons.share),
  copyData(AppIcons.spreadsheet),
  copyText(AppIcons.copy);

  const DshUiCardAction(this.icon);
  final IconData icon;

  String get label => switch (this) {
    DshUiCardAction.fullscreen => appL10n.viewFullOpen,
    DshUiCardAction.saveImage => appL10n.viewShareSaveImage,
    DshUiCardAction.shareImage => appL10n.viewCardShareImage,
    DshUiCardAction.copyData => appL10n.viewCardCopyData,
    DshUiCardAction.copyText => appL10n.viewCardCopyText,
  };
}

/// The long-press sheet: [preview] quiet on top, then [actions].
Future<DshUiCardAction?> showDshUiCardMenu(
  BuildContext context, {
  required String preview,
  required List<DshUiCardAction> actions,
}) {
  Feel.press();
  return showAppSheet<DshUiCardAction>(
    context,
    isScrollControlled: true,
    builder: (sheet) => MenuSheet(
      preview: MenuTextPreview(preview),
      groups: [
        [
          for (final action in actions)
            MenuItem(icon: action.icon, label: action.label, onTap: () => Navigator.pop(sheet, action)),
        ],
      ],
    ),
  );
}

/// A model card's content ([child]): a long-press where no control takes
/// the touch opens the card's sheet, for [view] as it is drawn now (a live
/// card's edits included).
class DshUiCardActions extends StatefulWidget {
  const DshUiCardActions({super.key, required this.view, required this.child});

  final DshUiView view;
  final Widget child;

  @override
  State<DshUiCardActions> createState() => _DshUiCardActionsState();
}

class _DshUiCardActionsState extends State<DshUiCardActions> with DshUiPictureTaker {
  /// [DshUiCardActions.child]'s context: the hit test that tells a control
  /// from the card starts there, under this widget's own listener.
  BuildContext? _body;

  /// Nothing under [position] takes touches of its own.
  bool _free(Offset position) {
    final box = _body?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(position));
    return !result.path.any(
      (entry) => switch (entry.target) {
        // Listener / GestureDetector: a control, or a piece with its own press.
        RenderPointerListener() => true,
        // A control that shows a hand: a Slider takes its pointers in its own
        // render object, with no Listener above it. (Not the text cursor:
        // every Text in a message's selection area shows one.)
        RenderMouseRegion(:final cursor) =>
          cursor != MouseCursor.defer && cursor != SystemMouseCursors.basic && cursor != SystemMouseCursors.text,
        TextSpan(:final recognizer) => recognizer != null,
        _ => false,
      },
    );
  }

  /// The card rebuilt as a still copy; options ticked but not sent yet stay
  /// ticked in it ([dshUiPictureSeeds]).
  Future<Uint8List> _picture() {
    final view = widget.view;
    final body = _body!;
    final width = (body.findRenderObject()! as RenderBox).size.width;
    return takePicture(
      DshUiPicture(
        title: view.title,
        child: DshUiNodeView(node: view.root),
      ),
      width: width + 2 * DshUiPicture.padding,
      seeds: dshUiPictureSeeds(body),
    );
  }

  Future<void> _menu() async {
    final view = widget.view;
    final summary = dshUiSummary(view);
    final action = await showDshUiCardMenu(
      context,
      preview: summary,
      actions: const [DshUiCardAction.saveImage, DshUiCardAction.shareImage, DshUiCardAction.copyText],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case DshUiCardAction.saveImage:
        await saveImageToGallery(context, _picture, name: view.title);
      case DshUiCardAction.shareImage:
        await shareImageFile(context, _picture, name: view.title);
      case DshUiCardAction.copyText:
        await copyMessage(context, summary);
      case DshUiCardAction.fullscreen || DshUiCardAction.copyData:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => _ShownCard(
    view: widget.view,
    child: withPictures(
      RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        // The message's own long-press stays what a screen reader offers.
        excludeFromSemantics: true,
        gestures: {
          _RestingPress: GestureRecognizerFactoryWithHandlers<_RestingPress>(
            () => _RestingPress(debugOwner: this),
            (press) => press
              ..allows = _free
              ..onLongPress = _menu,
          ),
        },
        child: Builder(
          builder: (context) {
            _body = context;
            return widget.child;
          },
        ),
      ),
    ),
  );
}

/// The model card a piece is in, as drawn now. Read when needed, never
/// depended on: a live card's edits do not rebuild its pieces through it.
class _ShownCard extends InheritedWidget {
  const _ShownCard({required this.view, required super.child});

  final DshUiView view;

  static DshUiView? of(BuildContext context) => context.getInheritedWidgetOfExactType<_ShownCard>()?.view;

  @override
  bool updateShouldNotify(_ShownCard old) => false;
}

/// A long-press that joins only where [allows] says so.
class _RestingPress extends LongPressGestureRecognizer {
  _RestingPress({super.debugOwner});

  bool Function(Offset position) allows = _always;

  static bool _always(Offset _) => true;

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && allows(event.position);
}

/// A chart, plot or table ([child], as drawn in its card) with its
/// long-press sheet. In a model card ([DshUiCardActions] above it) it also
/// has the key above it that opens it full screen ([DshUiExpandable]); a
/// plugin view's piece keeps its author's layout exactly. In a picture:
/// [child] alone.
class DshUiPieceActions extends StatefulWidget {
  const DshUiPieceActions({super.key, required this.node, required this.child});

  final DshUiNode node;
  final Widget child;

  @override
  State<DshUiPieceActions> createState() => _DshUiPieceActionsState();
}

class _DshUiPieceActionsState extends State<DshUiPieceActions> with DshUiPictureTaker {
  Future<Uint8List> _picture(String? title) {
    final width = (context.findRenderObject()! as RenderBox).size.width + dshUiSidewaysOverflow(context);
    return takePicture(
      DshUiPicture(title: title, child: widget.child),
      width: width + 2 * DshUiPicture.padding,
    );
  }

  Future<void> _menu() async {
    final node = widget.node;
    final card = _ShownCard.of(context);
    final title = card?.title;
    final csv = dshUiCsv(node);
    final summary = card == null ? null : dshUiSummary(card);
    final action = await showDshUiCardMenu(
      context,
      preview: summary ?? dshUiSummary(DshUiView(root: node)),
      actions: [
        if (dshUiExpands(node)) DshUiCardAction.fullscreen,
        DshUiCardAction.saveImage,
        DshUiCardAction.shareImage,
        if (csv != null) DshUiCardAction.copyData,
        if (summary != null) DshUiCardAction.copyText,
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case DshUiCardAction.fullscreen:
        await dshUiOpenFullscreen(context, node, title: title);
      case DshUiCardAction.saveImage:
        await saveImageToGallery(context, () => _picture(title), name: title);
      case DshUiCardAction.shareImage:
        await shareImageFile(context, () => _picture(title), name: title);
      case DshUiCardAction.copyData:
        await copyMessage(context, csv!);
      case DshUiCardAction.copyText:
        await copyMessage(context, summary!);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (DshUiPictureScope.drawing(context)) return widget.child;
    final card = _ShownCard.of(context);
    return withPictures(
      RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(debugOwner: this),
            (press) => press.onLongPress = _menu,
          ),
        },
        child: card == null ? widget.child : DshUiExpandable(node: widget.node, title: card.title, child: widget.child),
      ),
    );
  }
}
