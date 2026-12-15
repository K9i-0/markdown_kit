// Reproducible comparison between markdown_kit and flutter_markdown_plus on the
// incremental workloads markdown_kit is built for (streaming AI chat replies,
// long-document lazy rendering, and live-preview editing):
//
//     cd tool/compare_benchmark
//     flutter pub get
//     flutter test test/benchmark_test.dart
//
// Times are wall-clock medians in a debug Dart VM and are meaningful relative
// to each other on the same machine, not as release-build absolutes.
import 'dart:convert';

// flutter_markdown_plus reads the legacy Material Theme from flutter/material.dart.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_kit/markdown_kit.dart';

const _section = r'''
## Reading a JSON file, part {n}

Use `dart:convert` and read the file **asynchronously** so the UI stays
responsive. This is paragraph {n} of the reply with an inline link to
[dart:convert docs](https://api.dart.dev/dart-convert).

1. Read the file as a string
2. Decode it with `jsonDecode`
3. Map the result to your own type

```dart
Future<Config> loadConfig{n}(File file) async {
  final text = await file.readAsString();
  final json = jsonDecode(text) as Map<String, Object?>;
  return Config.fromJson(json);
}
```

| Step   | API                 | Throws |
| :----- | :------------------ | :----: |
| Read   | `File.readAsString` |  yes   |
| Decode | `jsonDecode`        |  yes   |

> Tip {n}: Wrap calls in `try` / `on FormatException` to show a friendly error.

''';

String _document(int sections) =>
    [for (var i = 0; i < sections; i++) _section.replaceAll('{n}', '$i')]
        .join();

double _medianUs(List<int> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2].toDouble();
}

double _percentileUs(List<int> values, double p) {
  final sorted = [...values]..sort();
  final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
  return sorted[idx].toDouble();
}

double _ms(double microseconds, {int decimals = 2}) =>
    double.parse((microseconds / 1000).toStringAsFixed(decimals));

Widget _appHost(Widget child) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 420,
      height: 680,
      child: SingleChildScrollView(child: child),
    ),
  ),
);

Widget _sliverAppHost(List<Widget> slivers) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 420,
      height: 680,
      child: CustomScrollView(slivers: slivers),
    ),
  ),
);

void main() {
  final report = <String, Object>{};

  tearDownAll(() {
    // ignore: avoid_print
    print('=== BENCHMARK_JSON ===');
    // ignore: avoid_print
    print(const JsonEncoder.withIndent('  ').convert(report));
  });

  // Workload 1: Streaming a ~6 KB reply in 16-char token chunks.
  testWidgets('1. Streaming ~6KB reply (16-char chunks)', (tester) async {
    final reply = _document(8);
    const chunkSize = 16;
    final steps = <String>[
      for (var end = chunkSize; end < reply.length; end += chunkSize)
        reply.substring(0, end),
      reply,
    ];

    Future<Map<String, Object>> measureFlutterMarkdownPlus({
      required bool selectable,
    }) async {
      final perFrame = <int>[];
      await tester.pumpWidget(const SizedBox());
      final totalWatch = Stopwatch()..start();
      for (final text in steps) {
        final w = Stopwatch()..start();
        final body = MarkdownBody(
          data: text,
          selectable: selectable,
          extensionSet: md.ExtensionSet.gitHubFlavored,
        );
        await tester.pumpWidget(
          _appHost(selectable ? body : SelectionArea(child: body)),
        );
        perFrame.add(w.elapsedMicroseconds);
      }
      totalWatch.stop();
      return {
        'total_ms': _ms(totalWatch.elapsedMicroseconds.toDouble()),
        'frame_median_ms': _ms(_medianUs(perFrame)),
        'frame_p95_ms': _ms(_percentileUs(perFrame, 0.95)),
        'frame_max_ms': _ms(_percentileUs(perFrame, 1.0)),
      };
    }

    Future<Map<String, Object>> measureMarkdownKit() async {
      final perFrame = <int>[];
      final parser = GfmMarkdownParser();
      final controller = MarkdownSelectionController();
      var built = 0;
      var reused = 0;
      await tester.pumpWidget(const SizedBox());
      final totalWatch = Stopwatch()..start();
      for (var i = 0; i < steps.length; i++) {
        final isStreaming = i < steps.length - 1;
        final w = Stopwatch()..start();
        await tester.pumpWidget(
          _appHost(
            MarkdownSelectionScope(
              controller: controller,
              child: MarkdownView(
                data: steps[i],
                isStreaming: isStreaming,
                parser: parser,
                documentId: 'reply',
                onBlockBuilt: (_, _) => built++,
                onBlockReused: (_, _) => reused++,
              ),
            ),
          ),
        );
        perFrame.add(w.elapsedMicroseconds);
      }
      totalWatch.stop();
      controller.dispose();
      return {
        'total_ms': _ms(totalWatch.elapsedMicroseconds.toDouble()),
        'frame_median_ms': _ms(_medianUs(perFrame)),
        'frame_p95_ms': _ms(_percentileUs(perFrame, 0.95)),
        'frame_max_ms': _ms(_percentileUs(perFrame, 1.0)),
        'blocks_built': built,
        'blocks_reused': reused,
      };
    }

    // Warmup
    await measureFlutterMarkdownPlus(selectable: false);
    await measureMarkdownKit();

    final fmpSelectable = await measureFlutterMarkdownPlus(selectable: true);
    final fmpSelectionArea = await measureFlutterMarkdownPlus(
      selectable: false,
    );
    final mk = await measureMarkdownKit();

    report['workload_1_streaming_6kb'] = {
      'chars': reply.length,
      'frames': steps.length,
      'flutter_markdown_plus_selectable': fmpSelectable,
      'flutter_markdown_plus_selection_area': fmpSelectionArea,
      'markdown_kit': mk,
    };
  });

  // Workload 2: Scaling of a single streaming token update by document length.
  testWidgets('2. Single streaming token update vs document length', (
    tester,
  ) async {
    final scaling = <String, Object>{};
    for (final sections in [3, 8, 16, 32]) {
      final base = _document(sections);
      final streamSteps = <String>[];
      var acc = '$base\nStreaming tail: ';
      for (var i = 0; i < 15; i++) {
        acc += 'token_$i ';
        streamSteps.add(acc);
      }

      // flutter_markdown_plus (SelectionArea)
      final fmpAreaTimes = <int>[];
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _appHost(
          SelectionArea(
            child: MarkdownBody(
              data: base,
              selectable: false,
              extensionSet: md.ExtensionSet.gitHubFlavored,
            ),
          ),
        ),
      );
      for (final s in streamSteps) {
        final w = Stopwatch()..start();
        await tester.pumpWidget(
          _appHost(
            SelectionArea(
              child: MarkdownBody(
                data: s,
                selectable: false,
                extensionSet: md.ExtensionSet.gitHubFlavored,
              ),
            ),
          ),
        );
        fmpAreaTimes.add(w.elapsedMicroseconds);
      }

      // flutter_markdown_plus (selectable: true)
      final fmpSelTimes = <int>[];
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _appHost(
          MarkdownBody(
            data: base,
            selectable: true,
            extensionSet: md.ExtensionSet.gitHubFlavored,
          ),
        ),
      );
      for (final s in streamSteps) {
        final w = Stopwatch()..start();
        await tester.pumpWidget(
          _appHost(
            MarkdownBody(
              data: s,
              selectable: true,
              extensionSet: md.ExtensionSet.gitHubFlavored,
            ),
          ),
        );
        fmpSelTimes.add(w.elapsedMicroseconds);
      }

      // markdown_kit
      final mkTimes = <int>[];
      final parser = GfmMarkdownParser();
      final controller = MarkdownSelectionController();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _appHost(
          MarkdownSelectionScope(
            controller: controller,
            child: MarkdownView(
              data: base,
              isStreaming: true,
              parser: parser,
              documentId: 'scale_$sections',
            ),
          ),
        ),
      );
      for (final s in streamSteps) {
        final w = Stopwatch()..start();
        await tester.pumpWidget(
          _appHost(
            MarkdownSelectionScope(
              controller: controller,
              child: MarkdownView(
                data: s,
                isStreaming: true,
                parser: parser,
                documentId: 'scale_$sections',
              ),
            ),
          ),
        );
        mkTimes.add(w.elapsedMicroseconds);
      }
      controller.dispose();

      final kb = (base.length / 1024).toStringAsFixed(1);
      scaling['${sections}_sections_${kb}kb'] = {
        'chars': base.length,
        'flutter_markdown_plus_selectable_median_ms': _ms(
          _medianUs(fmpSelTimes.sublist(2)),
        ),
        'flutter_markdown_plus_selection_area_median_ms': _ms(
          _medianUs(fmpAreaTimes.sublist(2)),
        ),
        'markdown_kit_median_ms': _ms(_medianUs(mkTimes.sublist(2))),
      };
    }
    report['workload_2_streaming_scaling'] = scaling;
  });

  // Workload 3: Cold initial render of a long document (~24 KB, 32 sections).
  testWidgets('3. Cold initial render of a long document (~24KB)', (
    tester,
  ) async {
    final doc = _document(32);

    Future<double> measureCold(Widget Function() builder) async {
      final times = <int>[];
      for (var run = 0; run < 7; run++) {
        await tester.pumpWidget(const SizedBox());
        final w = Stopwatch()..start();
        await tester.pumpWidget(builder());
        times.add(w.elapsedMicroseconds);
      }
      return _ms(_medianUs(times.sublist(2)));
    }

    final fmpSel = await measureCold(
      () => _appHost(
        MarkdownBody(
          data: doc,
          selectable: true,
          extensionSet: md.ExtensionSet.gitHubFlavored,
        ),
      ),
    );
    final fmpArea = await measureCold(
      () => _appHost(
        SelectionArea(
          child: MarkdownBody(
            data: doc,
            selectable: false,
            extensionSet: md.ExtensionSet.gitHubFlavored,
          ),
        ),
      ),
    );
    final mkView = await measureCold(() {
      final parser = GfmMarkdownParser();
      return _appHost(
        MarkdownView(data: doc, parser: parser, documentId: 'cold_view'),
      );
    });
    final mkSliver = await measureCold(() {
      final parser = GfmMarkdownParser();
      return _sliverAppHost([
        SliverMarkdownView(
          data: doc,
          parser: parser,
          documentId: 'cold_sliver',
        ),
      ]);
    });

    report['workload_3_cold_initial_render_24kb'] = {
      'chars': doc.length,
      'flutter_markdown_plus_selectable_ms': fmpSel,
      'flutter_markdown_plus_selection_area_ms': fmpArea,
      'markdown_kit_view_ms': mkView,
      'markdown_kit_sliver_view_ms': mkSliver,
    };
  });

  // Workload 4: Mid-document live edit (typing in the middle of a ~24 KB doc).
  testWidgets('4. Mid-document live edit (~24KB)', (tester) async {
    final before = _document(16);
    final after = _document(16);

    // flutter_markdown_plus (SelectionArea)
    final fmpTimes = <int>[];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _appHost(
        SelectionArea(
          child: MarkdownBody(
            data: '$before\nw\n\n$after',
            selectable: false,
            extensionSet: md.ExtensionSet.gitHubFlavored,
          ),
        ),
      ),
    );
    var typed = 'w';
    for (var i = 0; i < 15; i++) {
      typed += 'word'[i % 4];
      final w = Stopwatch()..start();
      await tester.pumpWidget(
        _appHost(
          SelectionArea(
            child: MarkdownBody(
              data: '$before\n$typed\n\n$after',
              selectable: false,
              extensionSet: md.ExtensionSet.gitHubFlavored,
            ),
          ),
        ),
      );
      fmpTimes.add(w.elapsedMicroseconds);
    }

    // markdown_kit
    final mkTimes = <int>[];
    final parser = GfmMarkdownParser(maxCacheEntries: 0);
    final controller = MarkdownSelectionController();
    var built = 0;
    var reused = 0;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _appHost(
        MarkdownSelectionScope(
          controller: controller,
          child: MarkdownView(
            data: '$before\nw\n\n$after',
            parser: parser,
            documentId: 'editor',
          ),
        ),
      ),
    );
    typed = 'w';
    for (var i = 0; i < 15; i++) {
      typed += 'word'[i % 4];
      final w = Stopwatch()..start();
      await tester.pumpWidget(
        _appHost(
          MarkdownSelectionScope(
            controller: controller,
            child: MarkdownView(
              data: '$before\n$typed\n\n$after',
              parser: parser,
              documentId: 'editor',
              onBlockBuilt: (_, _) => built++,
              onBlockReused: (_, _) => reused++,
            ),
          ),
        ),
      );
      mkTimes.add(w.elapsedMicroseconds);
    }
    controller.dispose();

    report['workload_4_mid_doc_edit_24kb'] = {
      'chars': before.length + after.length,
      'flutter_markdown_plus_selection_area_per_key_median_ms': _ms(
        _medianUs(fmpTimes.sublist(2)),
      ),
      'markdown_kit_per_key_median_ms': _ms(_medianUs(mkTimes.sublist(2))),
      'markdown_kit_blocks_built_15keys': built,
      'markdown_kit_blocks_reused_15keys': reused,
    };
  });
}
