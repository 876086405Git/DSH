import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A reversed history, but the reply grows down from its first line.
class TavernTranscript extends ListView {
  TavernTranscript({
    super.key,
    required super.controller,
    required super.padding,
    required super.children,
    required this.tail,
  }) : super(reverse: true);

  /// The live row has no ID until its turn starts. A composer draft is not a reply.
  final ({String? id, bool live}) tail;

  @override
  Widget buildChildLayout(BuildContext context) =>
      _TranscriptRows(delegate: childrenDelegate, tail: tail, insets: padding!.vertical);
}

class _TranscriptRows extends SliverList {
  const _TranscriptRows({required super.delegate, required this.tail, required this.insets});

  final ({String? id, bool live}) tail;
  final double insets;

  @override
  RenderSliverList createRenderObject(BuildContext context) => _RenderRows(context as SliverMultiBoxAdaptorElement);
}

class _RenderRows extends RenderSliverList {
  _RenderRows(this.rows) : super(childManager: rows);

  final SliverMultiBoxAdaptorElement rows;
  ({String? id, double height})? _reply;

  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    final newest = firstChild;
    if (newest == null || indexOf(newest) != 0) {
      // Outside the cache the list already lays out from an older row.
      _reply = null;
      return;
    }

    // The total extent is an estimate and changes when history pages load.
    // Only the live row moves the text above it, including on the layout
    // that replaces it with the stored reply and its action bar.
    final list = rows.widget as _TranscriptRows;
    final before = _reply;
    final (:id, :live) = list.tail;
    if (before == null && !live) return;
    final height = paintExtentOf(newest);
    _reply = live ? (id: id, height: height) : null;
    if (before == null || height == before.height) return;
    // Never compare a vanished placeholder with an unrelated stored row,
    // or a new group speaker with the previous reply.
    if (before.id == null ? !live : id != before.id) return;

    // Let a short story fill the screen before holding its first line.
    final overflow = geometry!.scrollExtent + list.insets - constraints.viewportMainAxisExtent;
    if (overflow <= 0) return;
    final shift = (height - before.height).clamp(-constraints.scrollOffset, overflow);
    if (shift != 0) geometry = SliverGeometry(scrollOffsetCorrection: shift);
  }
}
