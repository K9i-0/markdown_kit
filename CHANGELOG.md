# Changelog

## 1.0.3

Dependency update (no public API changes):

- Require `package:markdown ^7.4.0`, picking up upstream fixes for parser
  exceptions (`AssertionError` on alert markers followed by table delimiters,
  `RangeError` on trailing backslashes and unclosed `<` link destinations),
  nested lists inside alerts, quadratic parsing cases, and 128-level nesting
  guards.

## 1.0.2

Performance optimizations for scrolling, streaming, and rendering (no public
API changes):

- Attach `SelectableParagraph` ancestor `ScrollPosition` listeners lazily only
  while a tappable span is hovered, eliminating per-frame scroll callbacks
  across idle and touch-scrolled paragraphs.
- Cache merged inline code pill `RRect`s and reuse `Paint` instances in
  `RenderSelectableParagraph` across repaints, invalidating on layout, text,
  and inline code style changes.
- Pool `GfmMarkdownParser` instances in a bounded 8-entry LRU cache keyed by
  `MarkdownParserOptions` so widgets with equivalent custom options share
  parsed AST and block caches.
- Skip `ClipRRect` layers when `borderRadius` is `BorderRadius.zero`
  (including default blockquotes) and use `Clip.hardEdge` on bordered rounded
  code blocks and tables.
- Cache per-cell `TextPainter` column width measurements in
  `MarkdownTableWidget` across rebuilds and incremental streaming rows.
- Validate syntax-highlighted code spans in a single allocation-free pass
  without redundant plain-text flattening.
- Reuse constant/cached shortcut, action, and gesture maps in
  `MarkdownSelectionScope` and skip idle overlay syncs in `didUpdateWidget`
  when no selection is active.
- Optimize `splitMarkdownBlocks`, `sanitizeStreamingTail`, and
  `GfmMarkdownParser` syntax reuse to avoid per-line substring/RegExp
  allocations during streaming and live editing (~2.4x faster streaming and
  live-edit parsing in `tool/benchmark.dart`).

## 1.0.1

Documentation update (no code changes):

- Restructured the README with a prominent live demo link, collapsible detail
  sections, and pub/CI/license badges.
- Added streaming and live-edit benchmarks comparing `markdown_kit` against
  `flutter_markdown` and `SelectionArea`.
- Added a Simplified Chinese README (`README.zh-CN.md`).

## 1.0.0

First public release.

- Markdown AST, GFM parser (on `package:markdown`) with alerts, footnotes,
  `<details>`, inline HTML and math hooks, and a streaming-safe block splitter.
- `MarkdownView`, `SliverMarkdownView` and `SelectablePlainText`.
- Document-anchored selection across blocks and documents with touch handles,
  magnifier, edge autoscroll, keyboard and mouse support, and copy as plain
  text or Markdown.
- `MarkdownThemeData` and `MarkdownBuilders` for appearance and custom
  rendering, and a built-in context menu.
- For editors with a live preview: `MarkdownDocument.blockSourceRanges` and
  `blockIndexAtSourceOffset` link the source to its blocks, `blockWrapper`
  wraps each block of a view, and a block typed into the middle of a document
  keeps the blocks after it.
