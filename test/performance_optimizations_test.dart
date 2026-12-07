import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown_kit/markdown_kit.dart';
import 'package:markdown_kit/src/rendering/table_widget.dart';
import 'package:markdown_kit/src/widgets/markdown_widget_helpers.dart';

Widget _wrap(
  Widget child, {
  Size size = const Size(420, 680),
  TextDirection textDirection = TextDirection.ltr,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return Directionality(
    textDirection: textDirection,
    child: MediaQuery(
      data: MediaQueryData(size: size, textScaler: textScaler),
      child: _OverlayShell(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: size.width, child: child),
        ),
      ),
    ),
  );
}

class _OverlayShell extends StatefulWidget {
  const _OverlayShell({required this.child});

  final Widget child;

  @override
  State<_OverlayShell> createState() => _OverlayShellState();
}

class _OverlayShellState extends State<_OverlayShell> {
  late final ValueNotifier<Widget> _child = ValueNotifier<Widget>(widget.child);
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => ValueListenableBuilder<Widget>(
      valueListenable: _child,
      builder: (_, child, _) => child,
    ),
  );

  @override
  void didUpdateWidget(covariant _OverlayShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _child.value = widget.child;
  }

  @override
  void dispose() {
    _child.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class _CountingScrollPosition extends ScrollPositionWithSingleContext {
  _CountingScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

class _CountingScrollController extends ScrollController {
  _CountingScrollPosition? lastPosition;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final pos = _CountingScrollPosition(
      physics: physics,
      context: context,
      oldPosition: oldPosition,
    );
    lastPosition = pos;
    return pos;
  }
}

class _TagInlineRule extends MarkdownInlineRule {
  const _TagInlineRule(this.id);

  final int id;

  @override
  Set<int> get triggerCodeUnits => const {0x40}; // '@'

  @override
  MarkdownInlineMatch? matchAt(String text, int index) => null;

  @override
  bool operator ==(Object other) => other is _TagInlineRule && other.id == id;

  @override
  int get hashCode => Object.hash(_TagInlineRule, id);
}

void main() {
  group('SelectableParagraph lazy scroll listeners', () {
    testWidgets(
      'attaches scroll listeners only while hovering a tappable span and detaches on scroll, exit, and content change',
      (tester) async {
        final scrollController = _CountingScrollController();
        addTearDown(scrollController.dispose);

        // Baseline: ScrollView with no SelectableParagraphs.
        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              controller: scrollController,
              child: const SizedBox(height: 1500),
            ),
          ),
        );
        final baselineListeners = scrollController.lastPosition!.listenerCount;

        // Mount 10 SelectableParagraphs containing tappable links. None should
        // attach scroll listeners until a link is actually hovered.
        Widget buildList(String linkLabel) {
          return _wrap(
            SingleChildScrollView(
              controller: scrollController,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < 10; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: SelectableParagraph(
                        documentId: 'doc',
                        blockIndex: i,
                        textOffsetInBlock: 0,
                        text: TextSpan(
                          style: const TextStyle(
                            fontSize: 16,
                            color: Color(0xFF000000),
                          ),
                          children: [
                            TappableTextSpan(
                              text: '$linkLabel $i',
                              onTap: () {},
                              hoverStyle: const TextStyle(
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          );
        }

        await tester.pumpWidget(buildList('Link'));
        final position = scrollController.lastPosition!;
        expect(position.listenerCount, baselineListeners);

        // Hover over the first link -> attaches exactly 1 scroll listener.
        final firstParagraph = find.byType(SelectableParagraph).first;
        final linkCenter = tester.getCenter(firstParagraph);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await tester.pump();

        await mouse.moveTo(linkCenter);
        await tester.pump();
        final renderPara = tester
            .renderObjectList<RenderSelectableParagraph>(
              find.bySubtype<RichText>(),
            )
            .first;
        expect(renderPara.hoveredSpanIndex, 0);
        expect(position.listenerCount, baselineListeners + 1);

        // Scrolling clears hover and detaches the scroll listener.
        scrollController.jumpTo(50);
        await tester.pump();
        expect(renderPara.hoveredSpanIndex, isNull);
        expect(position.listenerCount, baselineListeners);

        // Hover again (after scrolling back to top), then exit -> detaches.
        scrollController.jumpTo(0);
        await tester.pump();
        await mouse.moveTo(linkCenter);
        await tester.pump();
        expect(renderPara.hoveredSpanIndex, 0);
        expect(position.listenerCount, baselineListeners + 1);

        await mouse.moveTo(const Offset(410, 670));
        await tester.pump();
        expect(renderPara.hoveredSpanIndex, isNull);
        expect(position.listenerCount, baselineListeners);

        // Hover again, then change text -> onHoverCleared detaches listener.
        await mouse.moveTo(linkCenter);
        await tester.pump();
        expect(renderPara.hoveredSpanIndex, 0);
        expect(position.listenerCount, baselineListeners + 1);

        await tester.pumpWidget(buildList('Updated'));
        await tester.pump();
        expect(renderPara.hoveredSpanIndex, isNull);
        expect(position.listenerCount, baselineListeners);

        await mouse.removePointer();
      },
    );
  });

  group('RenderSelectableParagraph cached inline code pills', () {
    testWidgets(
      'reuses cached RRects across repaints and invalidates on style, layout, and text changes',
      (tester) async {
        const baseStyle = TextStyle(fontSize: 14, color: Color(0xFF000000));
        Widget buildParagraph({
          String code = 'inline_code',
          MarkdownInlineCodeStyle inlineCodeStyle =
              const MarkdownInlineCodeStyle(
                backgroundColor: Color(0x22000000),
                borderColor: Color(0xFF444444),
                borderWidth: 1.0,
                borderRadius: 4.0,
              ),
          MarkdownInlineCodeStyle? spanOverride,
          double width = 300,
        }) {
          return _wrap(
            SelectableParagraph(
              documentId: 'code-pill-doc',
              blockIndex: 0,
              textOffsetInBlock: 0,
              inlineCodeStyle: inlineCodeStyle,
              text: TextSpan(
                style: baseStyle,
                children: [
                  const TextSpan(text: 'Use '),
                  CodeTextSpan(text: code, codeStyle: spanOverride),
                  const TextSpan(text: ' here.'),
                ],
              ),
            ),
            size: Size(width, 680),
          );
        }

        await tester.pumpWidget(buildParagraph());
        final renderPara = tester.renderObject<RenderSelectableParagraph>(
          find.bySubtype<RichText>(),
        );
        expect(renderPara.inlineCodePillBuildCount, 1);

        // Repeated repaints (including selection highlight changes) reuse cached
        // RRects without re-querying getBoxesForSelection.
        renderPara.setSelectionHighlightRange(
          const TextRange(start: 0, end: 8),
        );
        await tester.pump();
        renderPara.markNeedsPaint();
        await tester.pump();

        // Painting at a shifted offset still draws RRects at the shifted coords
        // without rebuilding geometry.
        final canvas = TestRecordingCanvas();
        const paintOffset = Offset(12, 24);
        renderPara.paint(TestRecordingPaintingContext(canvas), paintOffset);
        final drawRRects = canvas.invocations
            .where((r) => r.invocation.memberName == #drawRRect)
            .toList();
        // Background fill + border stroke = 2 drawRRect calls.
        expect(drawRRects.length, 2);
        final paintedRRect =
            drawRRects.first.invocation.positionalArguments[0] as RRect;
        expect(paintedRRect.left, greaterThanOrEqualTo(paintOffset.dx));
        expect(paintedRRect.top, greaterThanOrEqualTo(paintOffset.dy - 2.0));
        expect(renderPara.inlineCodePillBuildCount, 1);

        // Changing inlineCodeStyle invalidates cached pills.
        await tester.pumpWidget(
          buildParagraph(
            inlineCodeStyle: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x33FF0000),
              borderRadius: 6.0,
            ),
          ),
        );
        expect(renderPara.inlineCodePillBuildCount, 2);

        // Changing width constraints triggers layout invalidation.
        await tester.pumpWidget(
          buildParagraph(
            inlineCodeStyle: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x33FF0000),
              borderRadius: 6.0,
            ),
            width: 140,
          ),
        );
        expect(renderPara.inlineCodePillBuildCount, 3);

        // Changing per-span CodeTextSpan.codeStyle (paint-only) invalidates.
        await tester.pumpWidget(
          buildParagraph(
            inlineCodeStyle: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x33FF0000),
              borderRadius: 6.0,
            ),
            spanOverride: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x4400FF00),
              borderRadius: 8.0,
            ),
            width: 140,
          ),
        );
        expect(renderPara.inlineCodePillBuildCount, 4);

        // Changing text content invalidates.
        await tester.pumpWidget(
          buildParagraph(
            code: 'renamed_symbol',
            inlineCodeStyle: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x33FF0000),
              borderRadius: 6.0,
            ),
            spanOverride: const MarkdownInlineCodeStyle(
              backgroundColor: Color(0x4400FF00),
              borderRadius: 8.0,
            ),
            width: 140,
          ),
        );
        expect(renderPara.inlineCodePillBuildCount, 5);
      },
    );
  });

  group('Shared custom GfmMarkdownParser LRU pool', () {
    setUp(() {
      sharedCustomMarkdownParsers.clear();
    });

    test('reuses pooled parser for equivalent options and bounds LRU at 8', () {
      const optsA = MarkdownParserOptions(
        enableDollarLatex: true,
        inlineRules: [_TagInlineRule(1)],
      );
      const optsAEquivalent = MarkdownParserOptions(
        enableDollarLatex: true,
        inlineRules: [_TagInlineRule(1)],
      );

      final first = resolveMarkdownParser(
        parser: null,
        options: optsA,
        cachedCustomParser: null,
      );
      final second = resolveMarkdownParser(
        parser: null,
        options: optsAEquivalent,
        cachedCustomParser: null,
      );

      expect(identical(first.parser, second.parser), isTrue);
      expect(sharedCustomMarkdownParsers.length, 1);

      // Fill past 8 distinct custom options; pool stays bounded at 8.
      for (var i = 2; i <= 12; i++) {
        resolveMarkdownParser(
          parser: null,
          options: MarkdownParserOptions(inlineRules: [_TagInlineRule(i)]),
          cachedCustomParser: null,
        );
      }
      expect(sharedCustomMarkdownParsers.length, 8);
      expect(sharedCustomMarkdownParsers.containsKey(optsA), isFalse);

      // An active widget that kept its cachedCustomParser re-warms the pool.
      final rewarmed = resolveMarkdownParser(
        parser: null,
        options: optsA,
        cachedCustomParser: first.customParser,
      );
      expect(identical(rewarmed.parser, first.parser), isTrue);
      expect(sharedCustomMarkdownParsers.containsKey(optsA), isTrue);
    });

    testWidgets('MarkdownView shares pooled AST cache for custom options', (
      tester,
    ) async {
      const options = MarkdownParserOptions(enableDollarLatex: true);
      const source = r'Formula $x^2 + y^2 = z^2$ in chat.';

      await tester.pumpWidget(
        _wrap(
          const Column(
            children: [
              MarkdownView(data: source, parserOptions: options),
              MarkdownView(data: source, parserOptions: options),
            ],
          ),
        ),
      );

      expect(sharedCustomMarkdownParsers.length, 1);
      final pooled = sharedCustomMarkdownParsers.get(options);
      expect(pooled, isNotNull);
      expect(pooled!.documentCacheLength, 1);
    });
  });

  group('Clip layer avoidance', () {
    testWidgets('default blockquote (zero borderRadius) omits ClipRRect', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(const MarkdownView(data: '> Quoted paragraph')),
      );
      expect(find.byType(ClipRRect), findsNothing);

      // Non-zero borderRadius wraps in ClipRRect.
      await tester.pumpWidget(
        _wrap(
          MarkdownView(
            data: '> Quoted paragraph',
            theme: MarkdownThemeData.fallback().copyWith(
              blockquoteStyle: const MarkdownBlockquoteStyle(
                borderRadius: BorderRadius.all(Radius.circular(6)),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ClipRRect), findsOneWidget);
    });

    testWidgets(
      'table and code block skip ClipRRect at zero radius and use Clip.hardEdge with border',
      (tester) async {
        const md =
            '```dart\nfinal x = 1;\n```\n\n| A | B |\n| - | - |\n| 1 | 2 |';

        // Default theme has non-zero radius and borderWidth > 0 -> Clip.hardEdge.
        await tester.pumpWidget(_wrap(const MarkdownView(data: md)));
        final clips = tester.widgetList<ClipRRect>(find.byType(ClipRRect));
        expect(clips.length, 2);
        for (final clip in clips) {
          expect(clip.clipBehavior, Clip.hardEdge);
        }

        // Zero radius -> omits ClipRRect entirely.
        await tester.pumpWidget(
          _wrap(
            MarkdownView(
              data: md,
              theme: MarkdownThemeData.fallback().copyWith(
                codeBlockStyle: const MarkdownCodeBlockStyle(
                  borderRadius: BorderRadius.zero,
                ),
                tableStyle: const MarkdownTableStyle(
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ClipRRect), findsNothing);
      },
    );
  });

  group('MarkdownTableWidget measurement cache', () {
    testWidgets(
      'reuses cell measurements across rebuilds, measures only new rows on streaming, and invalidates on metric changes',
      (tester) async {
        debugTableCellMeasurementCount = 0;

        const baseTable =
            '| Col A | Col B |\n| --- | --- |\n| one | two |\n| three | four |';

        Widget buildTable(
          String md, {
          Color selectionColor = const Color(0x440000FF),
          TextScaler textScaler = TextScaler.noScaling,
          TextDirection textDirection = TextDirection.ltr,
        }) {
          return _wrap(
            MarkdownView(
              data: md,
              selectionColor: selectionColor,
              // Fresh builders object forces MarkdownBlockRenderer rebuild and
              // fresh inlineBuilder closure into MarkdownTableWidget.
              builders: MarkdownBuilders(onLinkTap: (_, _) {}),
            ),
            textScaler: textScaler,
            textDirection: textDirection,
          );
        }

        await tester.pumpWidget(buildTable(baseTable));
        // 3 rows (header + 2 body) * 2 columns = 6 cells measured once.
        expect(debugTableCellMeasurementCount, 6);

        // Rebuild with changed selectionColor & fresh builders -> 0 new cell
        // measurements because cell spans did not change layout.
        await tester.pumpWidget(
          buildTable(baseTable, selectionColor: const Color(0x44FF0000)),
        );
        expect(debugTableCellMeasurementCount, 6);

        // Stream an appended row -> only the 2 new cells are measured.
        await tester.pumpWidget(buildTable('$baseTable\n| five | six |'));
        expect(debugTableCellMeasurementCount, 8);

        // Edit one single cell -> only that 1 cell is re-measured.
        await tester.pumpWidget(buildTable('$baseTable\n| five | sixty |'));
        expect(debugTableCellMeasurementCount, 9);

        // Changing textScaler invalidates all 8 cells cleanly.
        await tester.pumpWidget(
          buildTable(
            '$baseTable\n| five | sixty |',
            textScaler: const TextScaler.linear(1.5),
          ),
        );
        expect(debugTableCellMeasurementCount, 17);
      },
    );
  });

  group('Code block single-pass highlight validation', () {
    testWidgets(
      'accepts valid matching TextSpan tree and rejects mismatched or PlaceholderSpan highlights',
      (tester) async {
        const code = 'final x = 42;';
        const md = '```dart\n$code\n```';

        // Valid highlight preserving exact characters.
        await tester.pumpWidget(
          _wrap(
            MarkdownView(
              data: md,
              builders: MarkdownBuilders(
                codeHighlighter: (_, block, base) => [
                  TextSpan(
                    text: 'final ',
                    style: base.copyWith(color: const Color(0xFFFF0000)),
                  ),
                  TextSpan(text: 'x = 42;', style: base),
                ],
              ),
            ),
          ),
        );
        var para = tester.renderObject<RenderSelectableParagraph>(
          find.descendant(
            of: find.byType(SelectableParagraph),
            matching: find.bySubtype<RichText>(),
          ),
        );
        expect(para.offsetMapping.isIdentity, isTrue);
        expect(para.text.toPlainText(), code);
        expect(
          ((para.text as TextSpan).children!.first as TextSpan).style?.color,
          const Color(0xFFFF0000),
        );

        // Highlight containing a WidgetSpan falls back to plain code text.
        await tester.pumpWidget(
          _wrap(
            MarkdownView(
              data: md,
              builders: MarkdownBuilders(
                codeHighlighter: (_, block, base) => [
                  const WidgetSpan(child: SizedBox(width: 4, height: 4)),
                  TextSpan(text: code.substring(1), style: base),
                ],
              ),
            ),
          ),
        );
        para = tester.renderObject<RenderSelectableParagraph>(
          find.descendant(
            of: find.byType(SelectableParagraph),
            matching: find.bySubtype<RichText>(),
          ),
        );
        expect(para.offsetMapping.isIdentity, isTrue);
        expect(para.text.toPlainText(), code);
        expect((para.text as TextSpan).text, code);
      },
    );
  });

  group('MarkdownSelectionScope cached maps and idle didUpdateWidget', () {
    testWidgets(
      'reuses shortcut, action, and gesture maps across rebuilds and switches on platform and selection state',
      (tester) async {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;

        final controller = MarkdownSelectionController();
        addTearDown(controller.dispose);

        Widget buildScope(int tick) {
          return _wrap(
            MarkdownSelectionScope(
              controller: controller,
              child: MarkdownView(
                documentId: 'scope-doc',
                data: 'Hello world $tick',
              ),
            ),
          );
        }

        await tester.pumpWidget(buildScope(0));
        final shortcuts0 = tester
            .widget<Shortcuts>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Shortcuts),
              ),
            )
            .shortcuts;
        final actions0 = tester
            .widget<Actions>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Actions),
              ),
            )
            .actions;
        final gestures0 = tester
            .widget<RawGestureDetector>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(RawGestureDetector),
              ),
            )
            .gestures;

        // Rebuild with no selection -> identical cached maps reused.
        await tester.pumpWidget(buildScope(1));
        final shortcuts1 = tester
            .widget<Shortcuts>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Shortcuts),
              ),
            )
            .shortcuts;
        final actions1 = tester
            .widget<Actions>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Actions),
              ),
            )
            .actions;
        final gestures1 = tester
            .widget<RawGestureDetector>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(RawGestureDetector),
              ),
            )
            .gestures;

        expect(identical(shortcuts0, shortcuts1), isTrue);
        expect(identical(actions0, actions1), isTrue);
        expect(identical(gestures0, gestures1), isTrue);
        expect(actions0.containsKey(DismissIntent), isFalse);

        // Activating selection switches to with-Dismiss actions and adds tap
        // clear recognizer.
        controller.selectAll();
        await tester.pump();
        final actionsSelected = tester
            .widget<Actions>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Actions),
              ),
            )
            .actions;
        final gesturesSelected = tester
            .widget<RawGestureDetector>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(RawGestureDetector),
              ),
            )
            .gestures;
        expect(actionsSelected.containsKey(DismissIntent), isTrue);
        expect(gesturesSelected.length, gestures0.length + 1);

        // Switching platform switches shortcut map dynamically.
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        await tester.pumpWidget(buildScope(2));
        final shortcutsMac = tester
            .widget<Shortcuts>(
              find.descendant(
                of: find.byType(MarkdownSelectionScope),
                matching: find.byType(Shortcuts),
              ),
            )
            .shortcuts;
        expect(identical(shortcuts0, shortcutsMac), isFalse);
      },
    );
  });

  group('block_splitter edge cases', () {
    test('preserves exact bytes across CRLF, lone CR, NBSP blank lines, and spanning definitions', () {
      const mixed = 'First\r\n\r\nSecond\r\rThird\n\u00A0\nFourth';
      final chunks = splitMarkdownBlocks(mixed);
      expect(chunks.join(), mixed);
      expect(chunks.length, 4);

      // Spanning link reference definition prevents splitting.
      const spanning = 'See [foo bar]\n\n[foo\nbar]: https://example.com';
      expect(splitMarkdownBlocks(spanning), [spanning]);

      // Pending table header/delimiter holding during streaming.
      expect(sanitizeStreamingTail('Intro\n\n| A | B'), 'Intro\n\n');
      expect(sanitizeStreamingTail('Intro\n\n| A | B |\n| ---'), 'Intro\n\n');
      expect(
        sanitizeStreamingTail('Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |'),
        'Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |',
      );
    });
  });
}
