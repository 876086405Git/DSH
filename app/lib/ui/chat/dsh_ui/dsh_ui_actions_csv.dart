// 「复制数据」 for a chart or table in a dsh-ui card: its numbers as CSV, ready
// to paste into a spreadsheet.

import '../../../l10n/l10n.dart';
import 'dsh_ui_model.dart';

/// The data behind [node] as CSV, one line per row (a field with a comma,
/// quote or line break goes in double quotes), or null when it has no grid
/// of data to give: a plot, a gauge, the kinds drawn from records of their
/// own.
///
/// A table: its header row, then its rows. A category chart: one column of
/// categories, then a column per series under its name. A heatmap: its
/// grid, row labels down the side. Numbers are written in full, without
/// the grouping and rounding the card shows. Text that a spreadsheet would
/// take for a formula is written as text ([_text]).
String? dshUiCsv(DshUiNode node) {
  final List<List<String>>? rows = switch (node) {
    DshUiTable(:final columns, :final rows) => [
      [for (final c in columns) _text(c.label)],
      for (final row in rows) [for (final cell in row) _text(cell)],
    ],
    DshUiChart(:final heatmap?) => [
      ['', for (final c in heatmap.columns) _text(c)],
      for (final (i, label) in heatmap.rows.indexed) [_text(label), for (final v in heatmap.values[i]) _number(v)],
    ],
    DshUiChart(:final categories, :final series) when categories.isNotEmpty && series.any((s) => s.values.isNotEmpty) =>
      [
        ['', for (final (i, s) in series.indexed) _text(s.name ?? appL10n.viewChartSeries(i + 1))],
        for (final (i, category) in categories.indexed) [_text(category), for (final s in series) _number(s.values[i])],
      ],
    _ => null,
  };
  return rows?.map((row) => row.map(_field).join(',')).join('\n');
}

String _number(double? value) => switch (value) {
  null => '',
  // 3800, not 3800.0.
  final v when v == v.truncateToDouble() && v.abs() < 1e15 => v.toInt().toString(),
  final v => v.toString(),
};

/// The model's or a plugin's text, which a spreadsheet must not run on
/// paste or import: one that starts like a formula (`=`, `+`, `-`, `@`, a
/// tab or a carriage return) gets a leading `'`. A plain number keeps its
/// sign and stays a number (`-12.5`, `+3`, `-1,200`, `-8%`).
String _text(String text) => _formulaStart.hasMatch(text) && !_signedNumber.hasMatch(text) ? "'$text" : text;

final _formulaStart = RegExp(r'^[=+\-@\t\r]');
final _signedNumber = RegExp(r'^[+-](?:(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?%?$');

final _needsQuotes = RegExp(r'[",\r\n]');

String _field(String text) => _needsQuotes.hasMatch(text) ? '"${text.replaceAll('"', '""')}"' : text;
