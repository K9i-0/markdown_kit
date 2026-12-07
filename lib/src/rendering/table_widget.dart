import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../ast/markdown_ast.dart';
import '../ast/rendered_text.dart';
import '../selection/selection_model.dart';
import 'markdown_theme.dart';
import 'selectable_paragraph.dart';

/// Result of converting a list of [MarkdownInline] nodes into a renderable
/// [InlineSpan] paired with its canonical-to-painter [TextOffsetMapping].
typedef BuiltInlineSpans = ({InlineSpan span, TextOffsetMapping mapping});

/// Callback that builds an [InlineSpan] and [TextOffsetMapping] for cell
/// inlines with a given [baseStyle].
typedef MarkdownCellInlineBuilder = BuiltInlineSpans Function(
  BuildContext context,
  List<MarkdownInline> inlines,
  TextStyle baseStyle,
);

/// Total number of individual table cell `TextPainter.layout()` measurements
/// performed across [MarkdownTableWidget] instances. Used by tests to verify
/// column width measurement caching across rebuilds and streaming row updates.
@visibleForTesting
int debugTableCellMeasurementCount = 0;

/// Renders a GFM [TableBlock] with natural column sizing, horizontal scroll
/// when content exceeds the viewport width, and exact per-cell selection
/// offsets matching [extractBlockRenderedText].
class MarkdownTableWidget extends StatefulWidget {
  /// Creates a table widget.
  const MarkdownTableWidget({
    super.key,
    required this.documentId,
    required this.blockIndex,
    required this.table,
    required this.theme,
    this.baseOffsetInBlock = 0,
    this.baseTextStyle,
    this.selectionColor,
    this.selectable = true,
    this.inlineBuilder,
    this.onSurfaceAttach,
    this.onSurfaceDetach,
  });

  /// Identifier of the document this table belongs to.
  final String documentId;

  /// Index of the enclosing top-level block in the document.
  final int blockIndex;

  /// The table to render.
  final TableBlock table;

  /// Theme the table is drawn with.
  final MarkdownThemeData theme;

  /// Offset of [table]'s first character within the enclosing top-level block's
  /// rendered text.
  final int baseOffsetInBlock;

  /// Text style of body cells. When null, the theme's body style is used.
  final TextStyle? baseTextStyle;

  /// Color of the selection highlight. When null, the theme's selection color
  /// is used.
  final Color? selectionColor;

  /// Whether cell text can be selected.
  final bool selectable;

  /// Builds each cell's inline content. When null, cells are shown as plain
  /// text.
  final MarkdownCellInlineBuilder? inlineBuilder;

  /// Called when a selectable cell is mounted.
  final ValueChanged<MarkdownSelectionSurface>? onSurfaceAttach;

  /// Called when a selectable cell is unmounted.
  final ValueChanged<MarkdownSelectionSurface>? onSurfaceDetach;

  @override
  State<MarkdownTableWidget> createState() => _MarkdownTableWidgetState();
}

class _MarkdownTableWidgetState extends State<MarkdownTableWidget> {
  // Per-cell cached single-line measurement keyed by cell grid position.
  // Invalidated wholesale when textDirection or textScaler changes, or
  // per-cell whenever a cell's InlineSpan changes layout characteristics.
  List<List<_MeasuredCell?>> _measuredRows = const [];
  TextDirection? _cachedTextDirection;
  TextScaler? _cachedTextScaler;

  @override
  Widget build(BuildContext context) {
    final columnCount = _resolveColumnCount();
    if (columnCount == 0) return const SizedBox.shrink();

    final tableStyle = widget.theme.tableStyle;
    final bodyStyle = widget.baseTextStyle ?? widget.theme.bodyStyle;
    final headerStyle = bodyStyle.merge(tableStyle.headerTextStyle);
    final effectiveSelectionColor =
        widget.selectionColor ?? widget.theme.selectionColor;
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);

    // Pre-build all cell spans and exact block offsets once so measurement and
    // widget construction share identical data and canonical offsets.
    final builtRows = <_BuiltTableRow>[];
    var offsetCursor = widget.baseOffsetInBlock;

    builtRows.add(
      _buildRow(
        context: context,
        row: widget.table.header,
        columnCount: columnCount,
        style: headerStyle,
        isHeader: true,
        startOffset: offsetCursor,
      ),
    );
    offsetCursor += extractTableRowRenderedText(widget.table.header).length;

    for (final row in widget.table.rows) {
      // Matches extractBlockRenderedText(TableBlock): rows joined by '\n'.
      offsetCursor += 1;
      builtRows.add(
        _buildRow(
          context: context,
          row: row,
          columnCount: columnCount,
          style: bodyStyle,
          isHeader: false,
          startOffset: offsetCursor,
        ),
      );
      offsetCursor += extractTableRowRenderedText(row).length;
    }

    final (:naturalColumnWidths, :widgetColumns) = _measureNaturalColumnWidths(
      rows: builtRows,
      columnCount: columnCount,
      tableStyle: tableStyle,
      textDirection: textDirection,
      textScaler: textScaler,
    );

    final borderWidth = tableStyle.borderWidth;
    final maxColumnWidth = math.max(
      tableStyle.minColumnWidth,
      tableStyle.maxColumnWidth,
    );

    final columnWidths = <int, TableColumnWidth>{
      for (var c = 0; c < columnCount; c++)
        c: widgetColumns.contains(c)
            ? MinColumnWidth(
                FixedColumnWidth(maxColumnWidth),
                MaxColumnWidth(
                  FixedColumnWidth(naturalColumnWidths[c]),
                  const IntrinsicColumnWidth(),
                ),
              )
            : FixedColumnWidth(naturalColumnWidths[c]),
    };

    final Widget decoratedTable = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: borderWidth > 0
            ? Border.all(color: tableStyle.borderColor, width: borderWidth)
            : null,
        borderRadius: tableStyle.borderRadius,
      ),
      child: Table(
        columnWidths: columnWidths,
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: borderWidth > 0
            ? TableBorder.symmetric(
                inside: BorderSide(
                  color: tableStyle.borderColor,
                  width: borderWidth,
                ),
              )
            : null,
        children: [
          for (var r = 0; r < builtRows.length; r++)
            _buildTableRowWidget(
              row: builtRows[r],
              rowIndex: r,
              tableStyle: tableStyle,
              selectionColor: effectiveSelectionColor,
              textDirection: textDirection,
            ),
        ],
      ),
    );

    final Widget tableWidget = tableStyle.borderRadius == BorderRadius.zero
        ? decoratedTable
        : ClipRRect(
            borderRadius: tableStyle.borderRadius,
            // When a foreground border paints over the rounded seam, hardEdge
            // preserves smooth corners without an anti-aliased stencil clip.
            clipBehavior: borderWidth > 0 ? Clip.hardEdge : Clip.antiAlias,
            child: decoratedTable,
          );

    // Always in a horizontal scroll view: it only scrolls when the table
    // is wider than the space it gets, and unlike a LayoutBuilder it can
    // answer intrinsic size queries.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: tableWidget,
    );
  }

  int _resolveColumnCount() {
    var count = widget.table.header.cells.length;
    for (final row in widget.table.rows) {
      if (row.cells.length > count) {
        count = row.cells.length;
      }
    }
    return count;
  }

  _BuiltTableRow _buildRow({
    required BuildContext context,
    required TableRowNode row,
    required int columnCount,
    required TextStyle style,
    required bool isHeader,
    required int startOffset,
  }) {
    final cells = <_BuiltTableCell>[];
    var cursor = startOffset;

    for (var c = 0; c < columnCount; c++) {
      if (c < row.cells.length) {
        if (c > 0) {
          // Matches extractTableRowRenderedText: cells joined by '\t'.
          cursor += 1;
        }
        final cellInlines = row.cells[c];
        final canonicalText = extractInlinesRenderedText(cellInlines);
        final built = _buildCellSpans(context, cellInlines, style);
        cells.add(
          _BuiltTableCell(
            span: built.span,
            mapping: built.mapping,
            offsetInBlock: cursor,
            canonicalLength: canonicalText.length,
            isPresentInAst: true,
          ),
        );
        cursor += canonicalText.length;
      } else {
        // Ragged row visual filler beyond AST cells: never participates in
        // selection offsets.
        cells.add(
          const _BuiltTableCell(
            span: TextSpan(text: ''),
            mapping: TextOffsetMapping.identity(0),
            offsetInBlock: 0,
            canonicalLength: 0,
            isPresentInAst: false,
          ),
        );
      }
    }

    return _BuiltTableRow(isHeader: isHeader, cells: cells);
  }

  BuiltInlineSpans _buildCellSpans(
    BuildContext context,
    List<MarkdownInline> inlines,
    TextStyle style,
  ) {
    final customBuilder = widget.inlineBuilder;
    if (customBuilder != null) {
      return customBuilder(context, inlines, style);
    }
    final text = extractInlinesRenderedText(inlines);
    return (
      span: TextSpan(text: text, style: style),
      mapping: TextOffsetMapping.identity(text.length),
    );
  }

  ({List<double> naturalColumnWidths, Set<int> widgetColumns})
  _measureNaturalColumnWidths({
    required List<_BuiltTableRow> rows,
    required int columnCount,
    required MarkdownTableStyle tableStyle,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    final sameMetricsContext =
        _cachedTextDirection == textDirection &&
        _cachedTextScaler == textScaler;
    final previousRows = sameMetricsContext
        ? _measuredRows
        : const <List<_MeasuredCell?>>[];

    final minW = tableStyle.minColumnWidth;
    final maxW = math.max(minW, tableStyle.maxColumnWidth);
    final padH = tableStyle.cellPadding.horizontal;
    final widths = List<double>.filled(columnCount, minW);
    final widgetColumns = <int>{};
    final nextMeasuredRows = List<List<_MeasuredCell?>>.generate(rows.length, (
      r,
    ) {
      final row = rows[r];
      final prevRow = r < previousRows.length ? previousRows[r] : null;
      return List<_MeasuredCell?>.generate(columnCount, (c) {
        final cell = row.cells[c];
        if (!cell.isPresentInAst) return null;

        final prevCell = prevRow != null && c < prevRow.length
            ? prevRow[c]
            : null;
        final _MeasuredCell measured;
        if (prevCell != null &&
            prevCell.span.compareTo(cell.span).index <
                RenderComparison.layout.index) {
          measured = prevCell;
        } else {
          measured = _measureSpanSingleLineWidth(
            span: cell.span,
            textDirection: textDirection,
            textScaler: textScaler,
          );
        }

        if (measured.placeholderCount > 0) {
          widgetColumns.add(c);
        }
        final candidate = (measured.width + padH + 2.0).clamp(minW, maxW);
        if (candidate > widths[c]) {
          widths[c] = candidate;
        }
        return measured;
      }, growable: false);
    }, growable: false);

    _measuredRows = nextMeasuredRows;
    _cachedTextDirection = textDirection;
    _cachedTextScaler = textScaler;
    return (naturalColumnWidths: widths, widgetColumns: widgetColumns);
  }

  _MeasuredCell _measureSpanSingleLineWidth({
    required InlineSpan span,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    debugTableCellMeasurementCount++;
    final placeholderCount = _countPlaceholders(span);
    final painter = TextPainter(
      text: span,
      textDirection: textDirection,
      textScaler: textScaler,
    );
    if (placeholderCount > 0) {
      painter.setPlaceholderDimensions(
        List<PlaceholderDimensions>.filled(
          placeholderCount,
          // The baseline is required whenever the span itself is
          // baseline-aligned; without it the engine asserts in debug builds.
          const PlaceholderDimensions(
            size: Size(48.0, 20.0),
            alignment: PlaceholderAlignment.middle,
            baseline: TextBaseline.alphabetic,
            baselineOffset: 16.0,
          ),
        ),
      );
    }
    painter.layout();
    final width = painter.maxIntrinsicWidth;
    painter.dispose();
    return _MeasuredCell(
      span: span,
      width: width,
      placeholderCount: placeholderCount,
    );
  }

  int _countPlaceholders(InlineSpan span) {
    var count = 0;
    span.visitChildren((child) {
      if (child is PlaceholderSpan) {
        count++;
      }
      return true;
    });
    return count;
  }

  TableRow _buildTableRowWidget({
    required _BuiltTableRow row,
    required int rowIndex,
    required MarkdownTableStyle tableStyle,
    required Color selectionColor,
    required TextDirection textDirection,
  }) {
    Color? backgroundColor;
    if (row.isHeader) {
      backgroundColor = tableStyle.headerBackground;
    } else if (rowIndex.isEven && tableStyle.rowStripeColor != null) {
      // rowIndex 1 is first body row; stripe alternating body rows (2, 4, ...).
      backgroundColor = tableStyle.rowStripeColor;
    }

    return TableRow(
      decoration: backgroundColor != null
          ? BoxDecoration(color: backgroundColor)
          : null,
      children: [
        for (var c = 0; c < row.cells.length; c++)
          _buildCellWidget(
            cell: row.cells[c],
            columnIndex: c,
            tableStyle: tableStyle,
            selectionColor: selectionColor,
            textDirection: textDirection,
          ),
      ],
    );
  }

  Widget _buildCellWidget({
    required _BuiltTableCell cell,
    required int columnIndex,
    required MarkdownTableStyle tableStyle,
    required Color selectionColor,
    required TextDirection textDirection,
  }) {
    final align = columnIndex < widget.table.alignments.length
        ? widget.table.alignments[columnIndex]
        : TableColumnAlign.none;

    final textAlign = switch (align) {
      TableColumnAlign.center => TextAlign.center,
      // `:--` and `--:` name a physical side; only an unmarked column follows
      // the reading direction.
      TableColumnAlign.right => TextAlign.right,
      TableColumnAlign.left => TextAlign.left,
      TableColumnAlign.none => TextAlign.start,
    };

    final boxAlignment = switch (align) {
      TableColumnAlign.center => Alignment.center,
      TableColumnAlign.right => Alignment.centerRight,
      TableColumnAlign.left => Alignment.centerLeft,
      TableColumnAlign.none => AlignmentDirectional.centerStart,
    };

    final Widget content;
    if (!cell.isPresentInAst || cell.canonicalLength == 0) {
      content = const SizedBox.shrink();
    } else {
      content = SelectableParagraph(
        documentId: widget.documentId,
        blockIndex: widget.blockIndex,
        textOffsetInBlock: cell.offsetInBlock,
        canonicalLength: cell.canonicalLength,
        offsetMapping: cell.mapping,
        text: cell.span,
        textAlign: textAlign,
        textDirection: textDirection,
        selectionColor: selectionColor,
        inlineCodeStyle: widget.theme.inlineCodeStyle,
        selectable: widget.selectable,
        onSurfaceAttach: widget.selectable ? widget.onSurfaceAttach : null,
        onSurfaceDetach: widget.selectable ? widget.onSurfaceDetach : null,
      );
    }

    return Padding(
      padding: tableStyle.cellPadding,
      child: Align(alignment: boxAlignment, child: content),
    );
  }
}

class _MeasuredCell {
  const _MeasuredCell({
    required this.span,
    required this.width,
    required this.placeholderCount,
  });

  final InlineSpan span;
  final double width;
  final int placeholderCount;
}

class _BuiltTableRow {
  const _BuiltTableRow({required this.isHeader, required this.cells});

  final bool isHeader;
  final List<_BuiltTableCell> cells;
}

class _BuiltTableCell {
  const _BuiltTableCell({
    required this.span,
    required this.mapping,
    required this.offsetInBlock,
    required this.canonicalLength,
    required this.isPresentInAst,
  });

  final InlineSpan span;
  final TextOffsetMapping mapping;
  final int offsetInBlock;
  final int canonicalLength;
  final bool isPresentInAst;
}
