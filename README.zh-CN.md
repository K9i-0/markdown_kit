# markdown_kit

[![pub package](https://img.shields.io/pub/v/markdown_kit.svg)](https://pub.dev/packages/markdown_kit)
[![CI](https://github.com/K9i-0/markdown_kit/actions/workflows/check_pr.yml/badge.svg)](https://github.com/K9i-0/markdown_kit/actions/workflows/check_pr.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Live Demo](https://img.shields.io/badge/demo-live-brightgreen.svg)](https://k9i-0.github.io/markdown_kit/)

[English](README.md) | 简体中文

专为 Flutter AI 聊天打造的 Markdown 渲染组件：支持流式安全解析、块级复用，以及在懒加载列表中滚动也不丢失的跨块文本选择。

<p align="center">
  <img src="doc/demo.gif" width="330" alt="聊天回复正在流式输出；长按选中一个词后，将选区跨列表、代码块和表格拖动，在滚动列表时选区依然保持不变。">
</p>

<p align="center">
  <a href="https://k9i-0.github.io/markdown_kit/"><strong>在线体验 Web 演示 →</strong></a>
</p>

<table>
  <tr>
    <td align="center" valign="top"><img src="doc/blocks.png" width="180" alt="包含标题、带行内代码和链接的段落、嵌套有序列表、任务列表、Dart 代码块、对齐表格和警告提示块。"></td>
    <td align="center" valign="top"><img src="doc/selection.png" width="180" alt="从列表开始、贯穿代码块并结束于表格内的跨块选区，带有两个选择手柄以及包含复制、复制为 Markdown 和全选的菜单。"></td>
    <td align="center" valign="top"><img src="doc/extras.png" width="180" alt="行内和块级数学公式排版、Note 与 Tip 提示块、折叠的 details 区域、键盘按键、上下标、嵌套列表引用和脚注。"></td>
    <td align="center" valign="top"><img src="doc/dark.png" width="180" alt="使用内置深色主题绘制的界面效果。"></td>
  </tr>
  <tr>
    <td align="center">内置块级样式与主题</td>
    <td align="center">跨块文本选择</td>
    <td align="center">数学公式、提示块与折叠区</td>
    <td align="center">内置深色主题</td>
  </tr>
</table>

## 为什么选择 `markdown_kit`？

大多数 Markdown 组件是为静态完整文档设计的，而 AI 聊天会在滚动列表中逐 token 流式输出，这正是传统组件的痛点所在：

- **流式输出不闪烁** — 已完成的块仅解析和构建一次；尚未闭合的粗体、链接、行内代码、表格和代码围栏会暂缓显示，待语法完整后再渲染。
- **选区持久不丢失** — 选区锚定在文档模型而非单个 Widget 上，在懒加载列表滚动、重建或持续流式追加内容时都能保持高亮。
- **贴合触控的选择手柄** — 不透明的 44pt 命中区域可避免误触列表滚动或系统返回手势，拖至边缘时会自动滚动列表。
- **干净的复制体验** — 默认复制无列表符号和代码块标题栏的纯净文本，也支持**复制为 Markdown**以保留原有结构。

仅依赖 `package:flutter/widgets.dart`（不引入 Material 或 Cupertino），颜色、文本样式、手柄、菜单及各类块组件均可完全替换。它最初为编程 Agent 客户端 [Sozoro](https://github.com/K9i-0/sozoro) 打造，并已在 iOS、Android、macOS、Linux 和 Windows 上经过生产环境实战检验。

## 性能基准测试

在 Flutter 组件测试中，每次最多追加 16 个字符，分 383 次更新同一条约 6 KB 的回复（6,120 个字符）。下表统计 Debug 模式下组件更新的耗时，不包含模型推理和网络传输时间。各项耗时均取 [5 次独立运行](https://github.com/K9i-0/markdown_kit/blob/main/tool/compare_benchmark/results/1.0.3-apple-m4.json) 的中位数，相对速度按总耗时计算。

| 方案 | 总耗时 | 单次更新中位数 | 单次更新 p95 | 单次更新最大值 | 相对速度 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `flutter_markdown_plus` (`selectable: true`) | 19,483 ms | 47.12 ms | 92.54 ms | 306.79 ms | 1.0× |
| `SelectionArea` + `flutter_markdown_plus` | 3,891 ms | 9.55 ms | 19.01 ms | 213.05 ms | 5.0× |
| **`markdown_kit`** (`isStreaming: true`) | **483 ms** | **1.03 ms** | **4.75 ms** | **6.19 ms** | **40.3×**（为 `SelectionArea` 方案的 8.1 倍） |

在这 383 次更新中，`markdown_kit` 共构建了 345 个顶层块，复用了 9,090 个块（**块复用率 96.3%**）。

<details>
<summary>更多基准测试（长度扩展、首次冷渲染、实时编辑）与复现步骤</summary>

`flutter_markdown_plus` 在输入变化时会重新解析整个文档。对于只渲染一次的静态文档，两者的耗时差距较小。

使用 [`tool/compare_benchmark/`](tool/compare_benchmark) 在同一台 Apple M4 上测量（Flutter 3.50.3、Dart 3.14.3、`markdown` 7.4.0、`flutter_markdown_plus` 1.1.0、`markdown_kit` 1.0.3）。测试容器设为 420×680，受默认测试画面高度限制，实际视口为 420×600。结果适合同机相对比较，不能用于预测 Release 模式下的帧耗时。

### 随回复增长的单次流式追加开销（单次更新中位数）

| 文档大小 | `flutter_markdown_plus` (`selectable: true`) | `SelectionArea` + `flutter_markdown_plus` | **`markdown_kit`** | 相对 `SelectionArea` |
| --- | ---: | ---: | ---: | ---: |
| 2.2 KB（3 节） | 32.39 ms | 6.34 ms | **0.93 ms** | 6.8× |
| 6.0 KB（8 节） | 83.48 ms | 15.78 ms | **1.50 ms** | 10.5× |
| 12.0 KB（16 节） | 192.21 ms | 38.33 ms | **3.21 ms** | 11.9× |
| 24.0 KB（32 节） | 391.08 ms | 77.08 ms | **6.53 ms** | 11.8× |

### 首次冷渲染与文档中段实时编辑（24 KB 文档）

| 测试场景 | `flutter_markdown_plus` (`selectable: true`) | `SelectionArea` + `flutter_markdown_plus` | **`markdown_kit`** | 相对 `SelectionArea` |
| --- | ---: | ---: | ---: | ---: |
| 首次冷渲染（`MarkdownView`） | 599.24 ms | 86.83 ms | **60.41 ms** | 1.4× |
| 首次冷渲染（`SliverMarkdownView`） | — | 86.83 ms | **11.76 ms** | 7.4× |
| 实时编辑（每次按键中位数） | — | 69.56 ms | **5.43 ms** | 12.8× |

在实时编辑测试（15 次按键）中，`markdown_kit` 构建了 15 个块，复用了 2,880 个块（**块复用率 99.5%**）。可用以下命令在本地运行这四项测试。

```sh
cd tool/compare_benchmark
flutter pub get
for run in 1 2 3 4 5; do
  flutter test --no-pub -r expanded test/benchmark_test.dart
done
```

</details>

## 快速开始

> **环境要求：** Flutter 3.50+（Dart 3.14），且组件树上方需存在 `Overlay`（带有 `home` 或路由的 `MaterialApp`、`CupertinoApp`、`WidgetsApp` 均默认提供）。

```sh
flutter pub add markdown_kit
```

渲染单篇文档时，直接使用 `MarkdownView` 即可，它会自动管理当前文档的文本选择：

```dart
MarkdownView(data: markdownText)
```

### 在流式聊天中使用

在列表外层包裹一个 `MarkdownSelectionScope`，每条回复使用一个 `MarkdownView`：

```dart
final controller = MarkdownSelectionController(
  // 聊天场景下通常希望选区限制在单条消息内。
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
        // 流式输出时仅重新解析和构建末尾正在写入的块。
        isStreaming: message.isStreaming,
        // 稳定的 id 可在列表回收滚动及流式结束切换时保留选区。
        documentId: message.id,
        documentOrder: index,
        builders: MarkdownBuilders(
          onLinkTap: (url, title) {
            // 打开链接。
          },
        ),
      );
    },
  ),
)
```

- 同一个 `MarkdownSelectionScope` 下的 `MarkdownView`、`SliverMarkdownView` 和 `SelectablePlainText` 共享选择管理；用户发送的纯文本消息可使用 `SelectablePlainText`。
- `isStreaming` 为 `true` 时会暂缓显示未闭合的末尾语法；回复完成后设为 `false` 即可完整渲染。
- 页面销毁时请调用 `controller.dispose()`。Controller 会缓存解析过的文档，以便选区覆盖已滚出视口的消息（如需关闭，可在对应视图设置 `keepDocumentOnDispose: false`）。

[`example/`](example) 目录包含一个三标签可运行演示（**Chat**、**Editor**、**Showcase**），执行 `cd example && flutter run -d chrome` 即可在浏览器中运行（如需运行移动端或桌面端，请先在 `example/` 内执行一次 `flutter create .`）。

## 自定义与扩展

### 主题样式

```dart
MarkdownTheme(
  data: MarkdownThemeData.dark().copyWith(
    bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
  ),
  child: child,
)
```

`MarkdownThemeData` 为每种语法元素（代码块、行内代码、引用、提示块、表格、折叠区、脚注、数学公式）提供了独立样式配置，并支持按值比较，主题未变化时不会触发多余重建。

### Builder 与扩展点

通过 `MarkdownBuilders` 可以按需替换任意部分：

| Builder | 替换内容 |
| --- | --- |
| `codeHighlighter` | 代码块内的高亮 Span（返回的 Span 纯文本需与源码一致）。 |
| `codeBlockBuilder` | 代码块外框（标题栏、复制按钮等）。 |
| `inlineCodeBuilder`、`inlineLinkBuilder`、`customInlineBuilder` | 行内 Span。 |
| `imageBuilder` | 图片渲染（默认加载 `http(s)` 链接，其余显示为标签芯片）。 |
| `tableBuilder`、`alertBuilder` | 表格和提示块组件。 |
| `blockLatexBuilder`、`inlineLatexBuilder` | LaTeX 数学公式（返回 `null` 可回退到内置 Unicode 文本显示）。 |
| `onLinkTap` | 链接点击回调（未设置时链接不可点击）。 |

- **LaTeX 数学公式**：内置解析 `\(…\)` 和 `\[…\]` 并以可读 Unicode 文本展示，不捆绑排版引擎。接入 [flutter_math_fork](https://pub.dev/packages/flutter_math_fork) 可直接参考并复制 [`example/lib/math.dart`](example/lib/math.dart)。`$…$` 语法默认关闭，可通过 `MarkdownParserOptions(enableDollarLatex: true)` 开启（避免价格等常规文本被误识别为公式）。
- **Mermaid 图表**：` ```mermaid ` 围栏默认按普通代码块显示，可通过 `codeBlockBuilder` 渲染为图表。接入 [mermaid_flutter](https://pub.dev/packages/mermaid_flutter) 可直接参考并复制 [`example/lib/mermaid.dart`](example/lib/mermaid.dart)。
- **自定义行内语法**：继承 `MarkdownInlineRule` 并传入 `MarkdownParserOptions.inlineRules`，再通过 `customInlineBuilder` 渲染生成的 `CustomInline`（例如文件路径、@提及、Issue 编号等）。
- **右键/选择菜单与桌面端交互**：未设置 `contextMenuBuilder` 时会使用内置菜单（复制、复制为 Markdown、全选，见 `MarkdownDefaultContextMenu`，支持文案本地化）；传入 `contextMenuBuilder` 后可结合 `MarkdownSelectionScopeState` 绘制平台原生工具栏。桌面端开箱支持鼠标拖拽、双击选词、三击选块、Shift+方向键以及系统复制/全选快捷键。

## 长文档与实时预览编辑器

- **长文档（`SliverMarkdownView`）**：置于 `CustomScrollView` 中时仅构建视口附近的块，同时仍保持全文可选（需在滚动视图上方放置 `MarkdownSelectionScope`）。
- **实时预览编辑器**：凭借增量块解析、源码位置映射（`blockSourceRanges` / `blockIndexAtSourceOffset`）以及顶层块包装（`blockWrapper`），可以轻松实现编辑器与预览区的联动同步。

<p align="center">
  <img src="doc/editor.png" width="560" alt="左侧为带语法高亮的 Markdown 源码且光标位于代码块中；右侧为同步滚动到同一位置的渲染预览，并在该代码块旁显示高亮指示条。">
</p>

<details>
<summary>编辑器集成示例</summary>

```dart
// 编辑器复用同一个解析器。每次按键都会产生新文本，因此关闭整篇文档缓存。
final parser = GfmMarkdownParser(maxCacheEntries: 0);

final document = parser.parse(controller.text);

MarkdownView(
  document: document,
  builders: builders, // 每次 build 保持同一个实例
  blockWrapper: wrapBlock, // (index, block, child) => 包裹该块的 Widget
)
```

- 仅重新解析并构建当前正在编辑的块；在文档中间增删块时，后续块的状态和布局都会被保留。
- `document.blockSourceRanges[i]` 返回第 `i` 个块对应的源码区间，`document.blockIndexAtSourceOffset(caret)` 返回光标所在的块索引（中间没有空行的相邻块共享同一区间）。
- `blockWrapper` 用于包裹每个顶层块，方便实现滚动定位、高亮当前编辑块或点击预览跳回源码。

完整实现见 [`example/lib/editor.dart`](example/lib/editor.dart)（`flutter run -t lib/editor.dart`）。在 macOS Profile 模式下编辑 24 KB 文档时，单次按键总耗时 9 ms，其中 Flutter 文本输入框占 6 ms，解析器耗时不到 1 ms。

</details>

## 注意事项与取舍

### 什么时候应该选择其他方案

- **需要渲染完整 HTML 文档** — 与多数 Flutter Markdown 组件一样，`<div>`、`<span>` 等布局类 HTML 会按纯文本显示，仅映射了编程 Agent 常输出的一小部分标签（详见下方）。渲染 HTML 请使用 [flutter_widget_from_html](https://pub.dev/packages/flutter_widget_from_html)；如需支持更广泛的 HTML 标签，可考虑 [gpt_markdown](https://pub.dev/packages/gpt_markdown)。
- **需要零配置 LaTeX 数学排版** — 本包未内置数学排版引擎；如需配合 `flutter_math_fork` 使用，可直接复制 [`example/lib/math.dart`](example/lib/math.dart)。
- **Flutter 版本低于 3.50** — 测试套件在 Flutter 3.47 上无法通过。

<details>
<summary>值得了解的行为细节（HTML 标签、复制规则、流式窗口与边界情况）</summary>

- **支持的 HTML 标签**：`<br>`、`<b>`/`<strong>`、`<i>`/`<em>`、`<u>`、`<s>`/`<del>`、`<sub>`、`<sup>`、`<kbd>`、`<a>`、`<img>` 以及 `<details>`/`<summary>`。HTML 注释会被隐藏，其余原始 HTML 按纯文本显示。
- **复制为 Markdown**：基于已解析的文档树重建 Markdown。完整选中的块保留原有格式，首尾仅部分选中的块按纯文本复制；字面字符不会重新转义，数学公式统一使用 `$` 分隔符。
- **折叠的 `<details>`**：仍属于文档的一部分，跨过它的选区会一并复制其隐藏的正文内容。
- **流式暂缓窗口**：未闭合语法仅在最后一行且距末尾 300 个字符以内时暂缓渲染，更早出现的未闭合起始符会作为普通文本显示。
- **文档内容替换**：当文档文本被整体替换（而非末尾追加）时，会尝试在附近匹配相同词语以延续选区；若原词被删除但出现在其他位置，选区会移动至该处。
- **深层嵌套**：嵌套深度超过 500 层的内容将直接作为纯文本渲染。
- **`<sub>` / `<sup>`**：依赖字体的 OpenType 特性；若字体不支持，则仅以较小字号显示。
- **解析容错**：底层基于 [`package:markdown`](https://pub.dev/packages/markdown)。遇到会导致解析器抛异常的极端输入时，`markdown_kit` 会将该片段按原始文本展示，而不会崩溃。

</details>

## 测试质量、生产应用与许可证

- **测试覆盖**：约 1,900 项测试，涵盖解析、流式渲染、布局绘制、文本选择、RTL 从右到左排版、大字号缩放与恶意极端输入。CI 会运行 CommonMark 规范全部 652 个示例：其中 573 个完全匹配，其余差异及原因（主要为按设计以纯文本展示的原始 HTML）均记录在 `test/commonmark_spec/baseline.json` 中。
- **生产应用**：[Sozoro](https://github.com/K9i-0/sozoro) 使用 `markdown_kit` 渲染所有聊天消息、计划和文件预览。其[适配层代码](https://github.com/K9i-0/sozoro/blob/main/apps/mobile/lib/widgets/markdown/ccpocket_markdown.dart)提供了接入 Material 应用的完整参考（主题映射、平台原生选择工具栏、代码高亮、可点击文件路径与图片处理）。
- **支持平台**：纯 Flutter Widget 实现，不含平台原生代码；CI 在 Linux 上运行测试，示例应用已构建并部署至 Web（`example/web/`）。
- **许可证**：MIT。一项测试夹具采用其他许可证，详见 [NOTICE.md](NOTICE.md)。
