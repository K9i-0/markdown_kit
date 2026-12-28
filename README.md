# markdown_kit

[![pub package](https://img.shields.io/pub/v/markdown_kit.svg)](https://pub.dev/packages/markdown_kit)
[![CI](https://github.com/K9i-0/markdown_kit/actions/workflows/check_pr.yml/badge.svg)](https://github.com/K9i-0/markdown_kit/actions/workflows/check_pr.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Live Demo](https://img.shields.io/badge/demo-live-brightgreen.svg)](https://k9i-0.github.io/markdown_kit/)

English | [简体中文](https://github.com/K9i-0/markdown_kit/blob/main/README.zh-CN.md)

Markdown for AI chat in Flutter: streaming-safe parsing, block-level reuse, and
text selection across blocks that survives lazy-list scrolling.

<p align="center">
  <img src="doc/demo.gif" width="330" alt="A reply streams into a chat; a word is selected with a long-press, the selection is dragged across a list, a code block and a table, and the list is scrolled with the selection kept.">
</p>

<p align="center">
  <a href="https://k9i-0.github.io/markdown_kit/"><strong>Try the live web demo →</strong></a>
</p>

<table>
  <tr>
    <td align="center" valign="top"><img src="doc/blocks.png" width="180" alt="A heading, a paragraph with inline code and a link, a nested ordered list, a task list, a Dart code block, a table with aligned columns and a warning alert."></td>
    <td align="center" valign="top"><img src="doc/selection.png" width="180" alt="A selection that starts in a list, runs through a code block and ends inside a table, with two handles and a menu offering Copy, Copy as Markdown and Select all."></td>
    <td align="center" valign="top"><img src="doc/extras.png" width="180" alt="Inline and display math typeset as formulas, a note and a tip alert, a collapsed details section, keyboard keys, subscript and superscript, a quote with a nested list and a footnote."></td>
    <td align="center" valign="top"><img src="doc/dark.png" width="180" alt="The first picture drawn with the built-in dark theme."></td>
  </tr>
  <tr>
    <td align="center">Blocks &amp; built-in theme</td>
    <td align="center">Selection across blocks</td>
    <td align="center">Math, alerts &amp; details</td>
    <td align="center">Built-in dark theme</td>
  </tr>
</table>

## Why `markdown_kit`?

Most Markdown widgets are built for finished documents. AI chat streams token
by token inside a scrolling list — and that is where they hurt:

- **Streaming without flicker** — Finished blocks are parsed and built once.
  Unclosed bold, links, inline code, tables and fences are held back until they
  are complete.
- **Selection that survives** — Anchored in the document model rather than
  widgets, so highlights stay intact across lazy-list scrolling, rebuilds and
  incoming tokens.
- **Touch-friendly handles** — Opaque 44pt hit targets prevent accidental list
  scrolling or back swipes, and dragging near an edge auto-scrolls the list.
- **Clean copy** — Copies clean text without bullet glyphs or code-block
  headers, or **Copy as Markdown** when you want the structure back.

Built on `package:flutter/widgets.dart` only (no Material or Cupertino import),
so every colour, style, handle, menu and block can be replaced. Written for and
battle-tested in [Sozoro](https://github.com/K9i-0/sozoro), a coding-agent
client shipping on iOS, Android, macOS, Linux and Windows.

## Benchmarks

A Flutter widget test streams the same 6 KB reply (6,120 characters) in
383 updates of up to 16 characters each. Timings cover widget updates in
the debug Dart VM and exclude model inference and network latency. Each
timing is the median of [five runs](https://github.com/K9i-0/markdown_kit/blob/main/tool/compare_benchmark/results/1.0.3-apple-m4.json).
Relative speeds use total time.

| Setup | Total | Update median | Update p95 | Update max | Relative |
| --- | ---: | ---: | ---: | ---: | ---: |
| `flutter_markdown_plus` (`selectable: true`) | 19,483 ms | 47.12 ms | 92.54 ms | 306.79 ms | 1.0× |
| `SelectionArea` + `flutter_markdown_plus` | 3,891 ms | 9.55 ms | 19.01 ms | 213.05 ms | 5.0× |
| **`markdown_kit`** (`isStreaming: true`) | **483 ms** | **1.03 ms** | **4.75 ms** | **6.19 ms** | **40.3×** (8.1× vs `SelectionArea`) |

Across those 383 updates, `markdown_kit` built 345 top-level blocks and reused
9,090 (**96.3% reuse**).

<details>
<summary>More benchmarks (scaling, cold render, live edit) &amp; reproduction steps</summary>

`flutter_markdown_plus` parses the whole document when its input changes.
The gap is smaller when rendering a finished document once.

Measured with [`tool/compare_benchmark/`](tool/compare_benchmark) on an
Apple M4 using Flutter 3.50.3, Dart 3.14.3, `markdown` 7.4.0,
`flutter_markdown_plus` 1.1.0 and `markdown_kit` 1.0.3. The default test
surface constrains the 420×680 box to a 420×600 viewport. These wall-clock
times are useful for comparisons on the same machine. Release builds on
real devices will differ.

### Cost of appending one chunk as the reply grows (median per update)

| Document size | `flutter_markdown_plus` (`selectable: true`) | `SelectionArea` + `flutter_markdown_plus` | **`markdown_kit`** | vs `SelectionArea` |
| --- | ---: | ---: | ---: | ---: |
| 2.2 KB (3 sections) | 32.39 ms | 6.34 ms | **0.93 ms** | 6.8× |
| 6.0 KB (8 sections) | 83.48 ms | 15.78 ms | **1.50 ms** | 10.5× |
| 12.0 KB (16 sections) | 192.21 ms | 38.33 ms | **3.21 ms** | 11.9× |
| 24.0 KB (32 sections) | 391.08 ms | 77.08 ms | **6.53 ms** | 11.8× |

### Cold initial render and mid-document live edit (24 KB document)

| Workload | `flutter_markdown_plus` (`selectable: true`) | `SelectionArea` + `flutter_markdown_plus` | **`markdown_kit`** | vs `SelectionArea` |
| --- | ---: | ---: | ---: | ---: |
| Cold render (`MarkdownView`) | 599.24 ms | 86.83 ms | **60.41 ms** | 1.4× |
| Cold render (`SliverMarkdownView`) | — | 86.83 ms | **11.76 ms** | 7.4× |
| Live edit (per keystroke, median) | — | 69.56 ms | **5.43 ms** | 12.8× |

On the live-edit run (15 keystrokes), `markdown_kit` built 15 blocks and reused
2,880 (99.5% reuse). Run all four workloads locally with these commands.

```sh
cd tool/compare_benchmark
flutter pub get
for run in 1 2 3 4 5; do
  flutter test --no-pub -r expanded test/benchmark_test.dart
done
```

</details>

## Quick Start

> **Requirements:** Flutter 3.50+ (Dart 3.14) and an `Overlay` ancestor
> (provided by `MaterialApp`, `CupertinoApp`, or `WidgetsApp` with routes/home).

```sh
flutter pub add markdown_kit
```

For a single document, `MarkdownView` works on its own and manages its own
selection:

```dart
MarkdownView(data: markdownText)
```

### In a streaming chat

Place one `MarkdownSelectionScope` above the list and one `MarkdownView` per
reply:

```dart
final controller = MarkdownSelectionController(
  // Keep selection inside one message in a chat UI.
  allowCrossDocumentSelection: false,
);

MarkdownSelectionScope(
  controller: controller,
  child: ListView.builder(
    reverse: true,
    itemCount: messages.length,
    itemBuilder: (context, index) {
      final message = messages[messages.length - 1 - index];
      return MarkdownView(
        data: message.text,
        // Only the block still being written is re-parsed and rebuilt.
        isStreaming: message.isStreaming,
        // Stable id keeps selection across lazy scrolling and stream finish.
        documentId: message.id,
        documentOrder: index,
        builders: MarkdownBuilders(
          onLinkTap: (url, title) {
            // Open the link.
          },
        ),
      );
    },
  ),
)
```

- Every `MarkdownView`, `SliverMarkdownView` and `SelectablePlainText` under
  the scope shares selection. Use `SelectablePlainText` for user messages.
- While `isStreaming` is `true`, incomplete trailing syntax is held back; set
  `isStreaming: false` once the reply finishes to render the full text.
- Dispose `controller` when the screen closes. It retains parsed documents so
  selections can reach messages scrolled out of a lazy list (opt out per view
  with `keepDocumentOnDispose: false`).

A runnable three-tab demo (**Chat**, **Editor**, **Showcase**) lives in
[`example/`](example) (`cd example && flutter run -d chrome`; run
`flutter create .` inside `example/` once for mobile or desktop targets).

## Customization

### Theme

```dart
MarkdownTheme(
  data: MarkdownThemeData.dark().copyWith(
    bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
  ),
  child: child,
)
```

`MarkdownThemeData` configures every construct (code blocks, inline code,
quotes, alerts, tables, details, footnotes, math) and compares by value, so an
unchanged theme triggers no rebuilds.

### Builders & extension points

`MarkdownBuilders` lets you replace individual pieces:

| Builder | Replaces |
| --- | --- |
| `codeHighlighter` | Spans of a code block (return spans whose text equals the code). |
| `codeBlockBuilder` | Frame around a code block (header, copy button). |
| `inlineCodeBuilder`, `inlineLinkBuilder`, `customInlineBuilder` | Inline spans. |
| `imageBuilder` | Images (default loads `http(s)` URLs and shows a chip otherwise). |
| `tableBuilder`, `alertBuilder` | Those block widgets. |
| `blockLatexBuilder`, `inlineLatexBuilder` | LaTeX math (return `null` to fall back to built-in Unicode text). |
| `onLinkTap` | Link tap handler (links are not tappable without it). |

- **LaTeX math**: `\(…\)` and `\[…\]` are parsed and rendered as readable
  Unicode text until you plug in a renderer. See
  [`example/lib/math.dart`](example/lib/math.dart) for a drop-in
  [flutter_math_fork](https://pub.dev/packages/flutter_math_fork) integration.
  `$…$` is opt-in via `MarkdownParserOptions(enableDollarLatex: true)` so prose
  with prices is not treated as math.
- **Mermaid diagrams**: ` ```mermaid ` fences are ordinary code blocks until you
  draw them from `codeBlockBuilder`. See
  [`example/lib/mermaid.dart`](example/lib/mermaid.dart) for a drop-in
  [mermaid_flutter](https://pub.dev/packages/mermaid_flutter) integration.
- **Custom inline syntax**: Subclass `MarkdownInlineRule`, pass it in
  `MarkdownParserOptions.inlineRules`, and render `CustomInline` via
  `customInlineBuilder` (e.g. file paths, mentions, issue numbers).
- **Context menu & desktop**: Without `contextMenuBuilder`, a built-in menu
  provides Copy, Copy as Markdown and Select all (`MarkdownDefaultContextMenu`,
  localizable). Supply `contextMenuBuilder` to render the platform toolbar from
  `MarkdownSelectionScopeState`. Desktop mouse drag, double/triple-click,
  Shift+arrows and copy/select-all shortcuts work out of the box.

## Long documents & Live editor

- **Long documents (`SliverMarkdownView`)**: Inside a `CustomScrollView`,
  builds only blocks near the viewport while keeping the entire document
  selectable (requires a `MarkdownSelectionScope` above the scroll view).
- **Live-preview editor**: Incremental block parsing, source-range mapping
  (`blockSourceRanges` / `blockIndexAtSourceOffset`), and per-block wrapping
  (`blockWrapper`) make it straightforward to keep a preview synced with a text
  editor.

<p align="center">
  <img src="doc/editor.png" width="560" alt="Markdown source on the left with its syntax coloured and the caret in a code block; on the right the rendered document scrolled to the same place, with a bar beside that code block.">
</p>

<details>
<summary>Editor integration example</summary>

```dart
// One parser for the editor. Every keystroke is new text, so disable whole-doc caching.
final parser = GfmMarkdownParser(maxCacheEntries: 0);

final document = parser.parse(controller.text);

MarkdownView(
  document: document,
  builders: builders, // keep the same instance across builds
  blockWrapper: wrapBlock, // (index, block, child) => a widget around child
)
```

- Only the edited block is re-parsed and rebuilt; adding or removing a block in
  the middle preserves state and layout for blocks after it.
- `document.blockSourceRanges[i]` gives the source span of block `i`, and
  `document.blockIndexAtSourceOffset(caret)` returns the block at the caret
  (blocks without a blank line between them share a range).
- `blockWrapper` wraps each top-level block so you can scroll to it, highlight
  the active block, or jump back to source on tap.

See [`example/lib/editor.dart`](example/lib/editor.dart)
(`flutter run -t lib/editor.dart`). On a 24 KB document in profile mode on
macOS, a keystroke took 9 ms total — 6 ms in Flutter's text field and under
1 ms in the parser.

</details>

## Notes & Trade-offs

### When to use something else

- **Rendering HTML documents** — Like most Flutter Markdown widgets, layout
  HTML such as `<div>` and `<span>` is shown as text. Only a curated set of
  tags emitted by coding agents is mapped (see below). For HTML layout use
  [flutter_widget_from_html](https://pub.dev/packages/flutter_widget_from_html);
  for broader tag coverage use
  [gpt_markdown](https://pub.dev/packages/gpt_markdown).
- **Zero-config LaTeX typesetting** — No math engine is bundled; copy
  [`example/lib/math.dart`](example/lib/math.dart) if you want `flutter_math_fork`.
- **Flutter older than 3.50** — The test suite fails on Flutter 3.47.

<details>
<summary>Behaviour worth knowing (HTML tags, copy rules, streaming &amp; edge cases)</summary>

- **Supported inline/block HTML tags**: `<br>`, `<b>`/`<strong>`, `<i>`/`<em>`,
  `<u>`, `<s>`/`<del>`, `<sub>`, `<sup>`, `<kbd>`, `<a>`, `<img>`, and
  `<details>`/`<summary>`. HTML comments are hidden; all other raw HTML is
  shown as text.
- **Copy as Markdown**: Rebuilds Markdown from the parsed AST. Fully selected
  blocks keep their structure; partly selected first/last blocks copy as plain
  text. Literal characters are not re-escaped, and math uses `$` delimiters.
- **Collapsed `<details>`**: Still belongs to the document, so a selection
  spanning it copies its hidden body as well.
- **Streaming hold-back window**: Unfinished syntax is held only on the last
  line and within 300 characters of the end; openers further back render as
  plain text.
- **Document replacement**: When text is replaced rather than appended,
  selection is carried over by matching nearby words; if removed and present
  elsewhere, selection moves there.
- **Deep nesting**: Nesting deeper than 500 levels renders as plain text.
- **`<sub>` / `<sup>`**: Rely on OpenType font features; fonts without them
  render smaller text only.
- **Parser resilience**: Built on [`package:markdown`](https://pub.dev/packages/markdown).
  If an input causes it to throw, `markdown_kit` displays that section unparsed
  instead of crashing.

</details>

## Quality, Production & License

- **Tested**: ~1,900 tests covering parsing, streaming, rendering, selection,
  RTL, large text scales and hostile inputs. All 652 CommonMark spec examples
  run in CI: 573 match, and `test/commonmark_spec/baseline.json` documents
  every difference and why (mostly raw HTML shown as text by design).
- **Used in production**: [Sozoro](https://github.com/K9i-0/sozoro) renders
  every chat message, plan and file preview with `markdown_kit`. Its
  [adapter layer](https://github.com/K9i-0/sozoro/blob/main/apps/mobile/lib/widgets/markdown/ccpocket_markdown.dart)
  is a full Material integration reference (theme mapping, platform toolbar,
  syntax highlighting, tappable file paths, image handling).
- **Platforms**: Pure Flutter widgets with no platform-specific code; tested on
  Linux in CI and built for the web (`example/web/`).
- **License**: MIT. One test fixture is licensed differently; see
  [NOTICE.md](NOTICE.md).
