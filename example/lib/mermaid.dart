import 'package:flutter/widgets.dart';
import 'package:markdown_kit/markdown_kit.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';

// Drawing Mermaid diagrams with mermaid_flutter.
//
// To markdown_kit a ```mermaid fence is an ordinary code block. This builder
// draws the finished ones as diagrams and leaves every other code block, and
// any diagram that cannot be drawn, as selectable code in the theme's frame.
//
// Pass it to a view:
//
//     MarkdownBuilders(codeBlockBuilder: buildCodeBlockWithMermaid)
//
// Selecting across a diagram and copying it as Markdown gives its source,
// because the selection lives in the document and not in what is on screen.

/// Tallest a diagram is drawn. A larger one is scaled down to fit, so it never
/// needs a scroll view that would compete with the one around it.
const double _maxDiagramHeight = 420;

/// [MarkdownBuilders.codeBlockBuilder]: draws closed ` ```mermaid ` blocks as
/// diagrams, with a button to switch to the source and back.
Widget buildCodeBlockWithMermaid(
  BuildContext context,
  CodeBlock block,
  Widget codeContent,
  MarkdownThemeData theme,
) {
  final style = theme.codeBlockStyle;
  // An unclosed block is still streaming. Drawing it would flicker between
  // parse errors and half a diagram.
  if (block.language?.toLowerCase() != 'mermaid' ||
      !block.closed ||
      !_hasDiagramBody(block.code)) {
    return _CodeFrame(
      language: block.language,
      style: style,
      child: _ScrollingCode(style: style, child: codeContent),
    );
  }
  return _MermaidBlock(block: block, style: style, codeContent: codeContent);
}

final _frontMatter = RegExp(
  r'^\s*---[ \t]*\n.*?\n[ \t]*---[ \t]*(?:\n|$)',
  dotAll: true,
);
final _directive = RegExp(r'%%\{.*?\}%%', dotAll: true);
final _statementEnd = RegExp(r'[\n;]');

/// Whether [source] has anything after the line naming the diagram type.
/// `flowchart TB` alone is valid Mermaid, but draws an empty picture.
bool _hasDiagramBody(String source) {
  final statements = source
      .replaceAll('\r\n', '\n')
      .replaceFirst(_frontMatter, '')
      .replaceAll(_directive, '')
      .split(_statementEnd)
      .map((statement) => statement.trim())
      .where(
        (statement) => statement.isNotEmpty && !statement.startsWith('%%'),
      );
  return statements.length > 1;
}

/// Sources that mermaid_flutter could not draw. Remembering them lets a block
/// that scrolls back into a lazy list start out as code.
final Set<String> _undrawable = <String>{};

/// A closed Mermaid block: the diagram or its source, under a header.
class _MermaidBlock extends StatefulWidget {
  const _MermaidBlock({
    required this.block,
    required this.style,
    required this.codeContent,
  });

  final CodeBlock block;
  final MarkdownCodeBlockStyle style;
  final Widget codeContent;

  @override
  State<_MermaidBlock> createState() => _MermaidBlockState();
}

class _MermaidBlockState extends State<_MermaidBlock> {
  bool _showCode = false;
  int _fontGeneration = 0;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_onFontsChanged);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_onFontsChanged);
    super.dispose();
  }

  /// On the web, fonts for scripts such as Japanese arrive after the text
  /// first needs them. MermaidDiagram measures its labels once per source, so
  /// it is replaced to measure them again.
  void _onFontsChanged() => setState(() => _fontGeneration++);

  /// Shows the code instead of the error. The diagram reports the error while
  /// it is being built, so the frame around it can only follow a frame later.
  Widget _onError(BuildContext context, Object error) {
    if (_undrawable.length > 500) _undrawable.clear();
    _undrawable.add(widget.block.code);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    return widget.codeContent;
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final source = widget.block.code;
    final drawable = !_undrawable.contains(source);
    final dark = style.backgroundColor.computeLuminance() < 0.5;

    return _CodeFrame(
      language: widget.block.language,
      style: style,
      trailing: drawable
          ? _HeaderButton(
              label: _showCode ? 'Diagram' : 'Code',
              semanticLabel: _showCode ? 'Show diagram' : 'Show code',
              style: style,
              onTap: () => setState(() => _showCode = !_showCode),
            )
          : null,
      child: _showCode || !drawable
          ? _ScrollingCode(style: style, child: widget.codeContent)
          : ColoredBox(
              // The light theme paints its diagrams on white.
              color: dark ? style.backgroundColor : const Color(0xFFFFFFFF),
              child: Padding(
                padding: style.padding,
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxHeight: _maxDiagramHeight,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Semantics(
                        image: true,
                        label: 'Mermaid diagram',
                        child: MermaidDiagram(
                          key: ValueKey(_fontGeneration),
                          source: source,
                          theme: dark ? MermaidTheme.darkTheme : null,
                          keepLastGoodSceneOnError: false,
                          errorBuilder: _onError,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Code that scrolls sideways when its lines are wider than the view.
class _ScrollingCode extends StatelessWidget {
  const _ScrollingCode({required this.style, required this.child});

  final MarkdownCodeBlockStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: style.padding,
    child: child,
  );
}

/// The frame markdown_kit draws around a code block, with room for a
/// [trailing] widget in the header.
class _CodeFrame extends StatelessWidget {
  const _CodeFrame({
    required this.language,
    required this.style,
    required this.child,
    this.trailing,
  });

  final String? language;
  final MarkdownCodeBlockStyle style;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final language = this.language;
    final trailing = this.trailing;
    final side = style.borderWidth > 0
        ? BorderSide(color: style.borderColor, width: style.borderWidth)
        : null;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: style.backgroundColor,
        borderRadius: style.borderRadius,
      ),
      // In front, so that a child with a background does not cover it.
      foregroundDecoration: BoxDecoration(
        border: side != null ? Border.fromBorderSide(side) : null,
        borderRadius: style.borderRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (language != null && language.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                color: style.headerBackgroundColor,
                border: side != null ? Border(bottom: side) : null,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: style.headerPadding,
                      child: Text(language, style: style.headerStyle),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          child,
        ],
      ),
    );
  }
}

/// A text button that fits in the header without making it taller.
class _HeaderButton extends StatefulWidget {
  const _HeaderButton({
    required this.label,
    required this.semanticLabel,
    required this.style,
    required this.onTap,
  });

  final String label;
  final String semanticLabel;
  final MarkdownCodeBlockStyle style;
  final VoidCallback onTap;

  @override
  State<_HeaderButton> createState() => _HeaderButtonState();
}

class _HeaderButtonState extends State<_HeaderButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Padding(
            padding: style.headerPadding,
            child: Text(
              widget.label,
              style: style.headerStyle.copyWith(
                color: _hovered ? style.textStyle.color : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
