/// Splits [text] into top-level Markdown chunks that can be parsed
/// independently without losing cross-block semantics.
///
/// Designed for streaming and incremental block caching: completed prefix
/// chunks remain byte-identical as new tokens arrive, so only the trailing
/// chunk needs to be re-parsed.
///
/// Invariants:
/// - `splitMarkdownBlocks(text).join() == text` for every input (including
///   every prefix of a streamed document).
/// - Each chunk keeps its trailing blank lines and exact line endings.
/// - Returns `[text]` (a single chunk) when the document contains cross-block
///   constructs such as link reference definitions, footnote definitions, or
///   multi-paragraph raw HTML blocks (`<!--`, `<pre>`, `<script>`, `<style>`,
///   `<textarea>`).
/// - Tracks fenced code blocks (```` ``` ```` / `~~~`), display math blocks
///   (`$$` / `\[`), and `<details>` HTML blocks so blank lines inside them
///   never trigger a premature split.
///
/// Pass [ignoreCrossBlockConstructs] to split even when such constructs are
/// present. The chunks then no longer parse to the same result as the whole
/// document (a reference link loses its definition), so this is only for
/// isolating a chunk the parser cannot handle.
///
/// [bracketMath] and [dollarMath] say whether `\[` and `$$` lines open display
/// math, and must match the options of the parser the chunks are meant for.
List<String> splitMarkdownBlocks(
  String text, {
  bool ignoreCrossBlockConstructs = false,
  bool bracketMath = true,
  bool dollarMath = true,
}) {
  if (text.isEmpty) return const [];

  final textLen = text.length;
  final blocks = <String>[];
  var chunkStart = 0;

  _Fence? fence;
  _BlockMathDelimiter? mathBlock;
  var detailsDepth = 0;
  var currentHasListItem = false;
  // Marker of the outermost list of the current block (a bullet character,
  // or the delimiter of an ordered list) and where the content of its items
  // starts. A list item with another marker cannot belong to that list, so
  // after a blank line it starts a block of its own.
  //
  // This follows lists only as far as that needs. Wherever a line could be
  // read two ways without the rest of the parser's rules, the marker is
  // marked unsure and a list item is kept with the current block, as it
  // always was before.
  int? listMarker;
  var listMarkerContentIndent = 0;
  var listMarkerUnsure = false;
  var listMaybeClosed = false;
  var previousLineBlank = true;
  var emptyItemOpen = false;
  // Content column of the list item the line being read can still belong to,
  // or null outside one. Used only to decide if a fence sits inside the item;
  // unlike [currentHasListItem] it is dropped as soon as a block that cannot
  // be item content starts.
  int? listContentIndent;
  var currentHasContent = false;
  var sawBlankAfterContent = false;

  var lineStart = 0;
  while (lineStart < textLen) {
    final (:contentEnd, :lineEnd) = _nextLineSpan(text, lineStart, textLen);

    var firstNonWs = lineStart;
    var indent = 0;
    var hasTabInIndent = false;
    while (firstNonWs < contentEnd) {
      final unit = text.codeUnitAt(firstNonWs);
      if (unit == 0x20) {
        indent++;
        firstNonWs++;
      } else if (unit == 0x09) {
        indent += 4 - (indent % 4);
        hasTabInIndent = true;
        firstNonWs++;
      } else {
        break;
      }
    }
    final isBlank = _isBlankAfterAsciiWs(text, firstNonWs, contentEnd);
    final firstUnit = isBlank ? -1 : text.codeUnitAt(firstNonWs);

    if (fence != null) {
      // A line outside the list item holding the fence ends the item, and
      // the fence with it, even when that line is itself a fence: it then
      // opens a new one below.
      if (fence.isEndedByContainer(indent: indent, isBlank: isBlank)) {
        fence = null;
      } else {
        if (!isBlank &&
            fence.isClosedBySlice(
              text,
              firstNonWs: firstNonWs,
              contentEnd: contentEnd,
              indent: indent,
              firstUnit: firstUnit,
            )) {
          fence = null;
        }
        lineStart = lineEnd;
        continue;
      }
    }

    if (mathBlock != null) {
      if (!isBlank &&
          mathBlock.isClosedBySlice(
            text,
            lineStart: lineStart,
            firstNonWs: firstNonWs,
            contentEnd: contentEnd,
            indent: indent,
            hasTabInIndent: hasTabInIndent,
            firstUnit: firstUnit,
          )) {
        mathBlock = null;
      }
      lineStart = lineEnd;
      continue;
    }

    if (detailsDepth > 0) {
      // A definition inside `<details>` is visible to the whole document.
      if (!ignoreCrossBlockConstructs &&
          !isBlank &&
          (_matchesReferenceDefinitionSlice(
                text,
                lineStart: lineStart,
                firstNonWs: firstNonWs,
                contentEnd: contentEnd,
                firstUnit: firstUnit,
              ) ||
              _startsSpanningDefinitionSlice(
                text,
                lineStart: lineStart,
                firstNonWs: firstNonWs,
                contentEnd: contentEnd,
                lineEnd: lineEnd,
                textLen: textLen,
                firstUnit: firstUnit,
              ))) {
        return [text];
      }
      if (!isBlank) {
        fence = _Fence.tryOpenSlice(
          text,
          firstNonWs: firstNonWs,
          contentEnd: contentEnd,
          indent: indent,
          firstUnit: firstUnit,
          containerIndent: 0,
        );
        if (fence == null) {
          detailsDepth = _updateDetailsDepthSlice(
            detailsDepth,
            text,
            lineStart: lineStart,
            contentEnd: contentEnd,
            indent: indent,
            hasTabInIndent: hasTabInIndent,
            firstUnit: firstUnit,
          );
        }
      }
      lineStart = lineEnd;
      continue;
    }

    // Cross-block definitions and spanning raw HTML blocks disable splitting.
    // Only inspected outside fences, math blocks, and `<details>`.
    if (!ignoreCrossBlockConstructs &&
        !isBlank &&
        (_hasCrossBlockConstructSlice(
              text,
              lineStart: lineStart,
              firstNonWs: firstNonWs,
              contentEnd: contentEnd,
              indent: indent,
              hasTabInIndent: hasTabInIndent,
              firstUnit: firstUnit,
            ) ||
            _startsSpanningDefinitionSlice(
              text,
              lineStart: lineStart,
              firstNonWs: firstNonWs,
              contentEnd: contentEnd,
              lineEnd: lineEnd,
              textLen: textLen,
              firstUnit: firstUnit,
            ))) {
      return [text];
    }

    if (isBlank) {
      if (currentHasContent) sawBlankAfterContent = true;
      // An item with nothing on its marker line ends at a blank line, so
      // what follows is not inside it however far it is indented.
      if (emptyItemOpen) {
        listContentIndent = null;
        emptyItemOpen = false;
      }
      previousLineBlank = true;
      lineStart = lineEnd;
      continue;
    }

    if (sawBlankAfterContent &&
        _startsNewBlockSlice(
          text,
          lineStart: lineStart,
          firstNonWs: firstNonWs,
          contentEnd: contentEnd,
          indent: indent,
          hasTabInIndent: hasTabInIndent,
          firstUnit: firstUnit,
          currentHasListItem: currentHasListItem,
          listMarker: listMarkerUnsure ? null : listMarker,
        )) {
      blocks.add(text.substring(chunkStart, lineStart));
      chunkStart = lineStart;
      currentHasListItem = false;
      listContentIndent = null;
      listMarker = null;
      listMarkerUnsure = false;
      listMaybeClosed = false;
    }
    sawBlankAfterContent = false;
    currentHasContent = true;

    final itemIndent = _listItemContentIndentSlice(
      text,
      lineStart: lineStart,
      contentEnd: contentEnd,
      indent: indent,
      hasTabInIndent: hasTabInIndent,
      firstUnit: firstUnit,
    );
    if (itemIndent != null) {
      currentHasListItem = true;
      listContentIndent = itemIndent;
    } else if (_endsListItemSlice(
      text,
      lineStart: lineStart,
      firstNonWs: firstNonWs,
      contentEnd: contentEnd,
      firstUnit: firstUnit,
    )) {
      listContentIndent = null;
    }
    emptyItemOpen =
        itemIndent != null &&
        _isEmptyListItemSlice(text, lineStart, contentEnd);

    // Only lines in or after a list need a look, so text without lists pays
    // nothing for this.
    if (itemIndent != null || listMarker != null) {
      if (itemIndent != null) {
        if (listMarker == null || indent < listMarkerContentIndent) {
          // An item of the outermost list, or the start of another one.
          final marker = _listMarkerOfSlice(text, firstNonWs);
          if (listMarker != null &&
              marker != listMarker &&
              !previousLineBlank) {
            // Right below other text this may be a new list or, where a list
            // may not interrupt a paragraph, just more of that text.
            listMarkerUnsure = true;
          }
          listMarker = marker;
          listMarkerContentIndent = itemIndent;
          listMaybeClosed = false;
        } else if (listMaybeClosed) {
          // Nested in the list if it is still open, a list of its own if not.
          listMarkerUnsure = true;
        }
      } else if (listMarker != null && indent < listMarkerContentIndent) {
        if (_isThematicBreakSlice(
              text,
              firstNonWs,
              contentEnd,
              indent,
              hasTabInIndent,
            ) ||
            _closesListSlice(
              text,
              lineStart: lineStart,
              contentEnd: contentEnd,
              indent: indent,
              hasTabInIndent: hasTabInIndent,
              firstUnit: firstUnit,
            )) {
          // A rule, heading or quote outside the item ends the list for sure.
          listMarker = null;
          listMarkerUnsure = false;
          listMaybeClosed = false;
        } else {
          // More of the item's paragraph, or a block that ends the list.
          listMaybeClosed = true;
        }
      }
    }
    previousLineBlank = false;

    fence = _Fence.tryOpenSlice(
      text,
      firstNonWs: firstNonWs,
      contentEnd: contentEnd,
      indent: indent,
      firstUnit: firstUnit,
      containerIndent: listContentIndent,
    );
    if (fence != null) {
      // A fence that is not inside the list item ends that item.
      if (fence.containerIndent == null) listContentIndent = null;
      lineStart = lineEnd;
      continue;
    }

    mathBlock = _BlockMathDelimiter.tryOpenSlice(
      text,
      lineStart: lineStart,
      contentEnd: contentEnd,
      indent: indent,
      hasTabInIndent: hasTabInIndent,
      firstUnit: firstUnit,
      bracket: bracketMath,
      dollar: dollarMath,
    );
    if (mathBlock != null) {
      lineStart = lineEnd;
      continue;
    }

    detailsDepth = _updateDetailsDepthSlice(
      detailsDepth,
      text,
      lineStart: lineStart,
      contentEnd: contentEnd,
      indent: indent,
      hasTabInIndent: hasTabInIndent,
      firstUnit: firstUnit,
    );
    lineStart = lineEnd;
  }

  if (chunkStart < textLen) {
    blocks.add(chunkStart == 0 ? text : text.substring(chunkStart));
  }
  return blocks;
}

/// Guards an in-progress streaming Markdown string against incomplete trailing
/// syntax that would otherwise flicker visually as tokens arrive.
///
/// Specifically holds (omits from the returned tail):
/// 1. Outside a fence/math block:
///    - A table header row until its delimiter row is complete.
///    - An alert marker (`> [!NOTE]`) until its closing bracket arrives.
///    - Inline syntax on the last line that is missing its closing half:
///      `**bold`, `~~strike`, a code span, `[label](destination`. The opener
///      must be within 300 characters of the end; older ones are literal.
///    - A trailing line with no newline yet that looks like a partial opening
///      fence (1-2 backticks/tildes, or 3+ backticks/tildes with an incomplete
///      info-string line).
///    - A trailing line with no newline yet that opens display math (`$$` or
///      `\[`) before its first newline arrives.
/// 2. Inside an open fenced code block:
///    - A trailing line with no newline yet containing a partial closing fence
///      run (`1 .. openingLength - 1` matching fence characters, optionally
///      indented), preventing stray `` ` `` / `` `` `` flicker at the bottom of
///      the code block before the closing fence completes.
///    - A final backslash with nothing after it yet (half of an escape, of
///      `\(`, or of a hard break).
/// 3. Inside an open display math block:
///    - A trailing line with no newline yet containing a partial closing
///      delimiter (`$` inside `$$`, or `\` inside `\[`).
///
/// Text without partial trailing syntax is returned unchanged. The result is
/// always a prefix of [text]; once the stream ends, parse the full text
/// without `isStreaming` so nothing stays held.
String sanitizeStreamingTail(
  String text, {
  bool bracketMath = true,
  bool dollarMath = true,
}) {
  if (text.isEmpty) return text;

  final lastLineFeed = text.lastIndexOf('\n');
  final lastCarriageReturn = text.lastIndexOf('\r');
  final lastNewline = lastLineFeed > lastCarriageReturn
      ? lastLineFeed
      : lastCarriageReturn;
  final trailingStart = lastNewline + 1;
  final trailingLine = text.substring(trailingStart);

  // Scan completed lines (everything before trailingLine) directly on [text]
  // without splitting or slicing lines, to know whether we are currently inside
  // an open fenced code block or display math block.
  _Fence? openFence;
  _BlockMathDelimiter? openMath;
  int? listContentIndent;
  var emptyItemOpen = false;
  // Metadata for the last two complete lines outside fences and math, for
  // spotting a table whose delimiter row has not arrived yet.
  var hasLastLine = false;
  var lastLineIsBlank = true;
  var lastLineIsPipe = false;
  var lineBeforeLastIsBlank = true;
  var lastLineStart = 0;

  var lineStart = 0;
  while (lineStart < trailingStart) {
    final (:contentEnd, :lineEnd) = _nextLineSpan(
      text,
      lineStart,
      trailingStart,
    );

    var firstNonWs = lineStart;
    var indent = 0;
    var hasTabInIndent = false;
    while (firstNonWs < contentEnd) {
      final unit = text.codeUnitAt(firstNonWs);
      if (unit == 0x20) {
        indent++;
        firstNonWs++;
      } else if (unit == 0x09) {
        indent += 4 - (indent % 4);
        hasTabInIndent = true;
        firstNonWs++;
      } else {
        break;
      }
    }
    final isBlank = _isBlankAfterAsciiWs(text, firstNonWs, contentEnd);
    final firstUnit = isBlank ? -1 : text.codeUnitAt(firstNonWs);

    if (openFence != null) {
      if (openFence.isEndedByContainer(indent: indent, isBlank: isBlank)) {
        openFence = null;
      } else {
        if (!isBlank &&
            openFence.isClosedBySlice(
              text,
              firstNonWs: firstNonWs,
              contentEnd: contentEnd,
              indent: indent,
              firstUnit: firstUnit,
            )) {
          openFence = null;
          hasLastLine = false;
          lastLineIsBlank = true;
          lastLineIsPipe = false;
          lineBeforeLastIsBlank = true;
        }
        lineStart = lineEnd;
        continue;
      }
    }
    if (openMath != null) {
      if (!isBlank &&
          openMath.isClosedBySlice(
            text,
            lineStart: lineStart,
            firstNonWs: firstNonWs,
            contentEnd: contentEnd,
            indent: indent,
            hasTabInIndent: hasTabInIndent,
            firstUnit: firstUnit,
          )) {
        openMath = null;
      }
      hasLastLine = false;
      lastLineIsBlank = true;
      lastLineIsPipe = false;
      lineBeforeLastIsBlank = true;
      lineStart = lineEnd;
      continue;
    }

    lineBeforeLastIsBlank = !hasLastLine || lastLineIsBlank;
    hasLastLine = true;
    lastLineIsBlank = isBlank;
    lastLineIsPipe =
        !isBlank && !hasTabInIndent && indent <= 3 && firstUnit == 0x7C;
    lastLineStart = lineStart;

    if (isBlank) {
      if (emptyItemOpen) {
        listContentIndent = null;
        emptyItemOpen = false;
      }
      lineStart = lineEnd;
      continue;
    }

    final itemIndent = _listItemContentIndentSlice(
      text,
      lineStart: lineStart,
      contentEnd: contentEnd,
      indent: indent,
      hasTabInIndent: hasTabInIndent,
      firstUnit: firstUnit,
    );
    if (itemIndent != null) {
      listContentIndent = itemIndent;
    } else if (_endsListItemSlice(
      text,
      lineStart: lineStart,
      firstNonWs: firstNonWs,
      contentEnd: contentEnd,
      firstUnit: firstUnit,
    )) {
      listContentIndent = null;
    }
    emptyItemOpen =
        itemIndent != null &&
        _isEmptyListItemSlice(text, lineStart, contentEnd);

    openFence = _Fence.tryOpenSlice(
      text,
      firstNonWs: firstNonWs,
      contentEnd: contentEnd,
      indent: indent,
      firstUnit: firstUnit,
      containerIndent: listContentIndent,
    );
    if (openFence != null) {
      if (openFence.containerIndent == null) listContentIndent = null;
      lineStart = lineEnd;
      continue;
    }
    openMath = _BlockMathDelimiter.tryOpenSlice(
      text,
      lineStart: lineStart,
      contentEnd: contentEnd,
      indent: indent,
      hasTabInIndent: hasTabInIndent,
      firstUnit: firstUnit,
      bracket: bracketMath,
      dollar: dollarMath,
    );
    lineStart = lineEnd;
  }

  if (openFence != null) {
    if (openFence.isPartialClosingRun(trailingLine)) {
      return text.substring(0, trailingStart);
    }
    return text;
  }

  if (openMath != null) {
    if (openMath.isPartialClosingRun(trailingLine)) {
      return text.substring(0, trailingStart);
    }
    return text;
  }

  if (_isPartialOpeningFenceLine(
        trailingLine,
        containerIndent: listContentIndent,
      ) ||
      _isPartialOpeningMathLine(
        trailingLine,
        bracket: bracketMath,
        dollar: dollarMath,
      )) {
    return text.substring(0, trailingStart);
  }

  // A backslash with nothing after it yet is half of an escape, of `\(`, or
  // of a hard break. Hold it until the next character says which: shown
  // alone it flickers, and `package:markdown` throws on a paragraph that
  // starts with `[` and ends with one.
  var trailingBackslashes = 0;
  for (var i = text.length - 1; i >= trailingStart; i--) {
    if (text.codeUnitAt(i) != 0x5C) break;
    trailingBackslashes++;
  }
  var end = trailingBackslashes.isOdd ? text.length - 1 : text.length;
  final trimmedTrailing = end == text.length
      ? trailingLine
      : text.substring(trailingStart, end);

  // A table only becomes a table once its delimiter row is complete. Until
  // then its header would show as a line of raw pipes.
  final tableStart = _pendingTableStart(
    trailingLine: trimmedTrailing,
    trailingStart: trailingStart,
    hasLastLine: hasLastLine,
    lastLineIsBlank: lastLineIsBlank,
    lastLineIsPipe: lastLineIsPipe,
    lastLineStart: lastLineStart,
    lineBeforeLastIsBlank: lineBeforeLastIsBlank,
  );
  if (tableStart != null) return text.substring(0, tableStart);

  // `> [!NO` is an alert marker in the making; shown now it would be a quote
  // holding the text "[!NO".
  if (_partialAlertMarker.hasMatch(trimmedTrailing)) {
    return text.substring(0, trailingStart);
  }

  // Inline syntax still missing its closing half: `**bold`, `` `code ``,
  // `[label](url`. Hold from the opener so the markers never show raw.
  final inlineStart = _unfinishedInlineStart(trimmedTrailing);
  if (inlineStart != null) {
    end = trailingStart + inlineStart;
    // Holding may have exposed a backslash as the last character.
    var backslashes = 0;
    for (var i = end - 1; i >= trailingStart; i--) {
      if (text.codeUnitAt(i) != 0x5C) break;
      backslashes++;
    }
    if (backslashes.isOdd) end--;
  }

  return end == text.length ? text : text.substring(0, end);
}

final _partialAlertMarker = RegExp(r'^ {0,3}>[ \t]*\[(?:![A-Za-z]*)?$');
final _pipeLine = RegExp(r'^ {0,3}\|');
final _partialDelimiterRow = RegExp(r'^[ \t|:\-]*$');

int? _pendingTableStart({
  required String trailingLine,
  required int trailingStart,
  required bool hasLastLine,
  required bool lastLineIsBlank,
  required bool lastLineIsPipe,
  required int lastLineStart,
  required bool lineBeforeLastIsBlank,
}) {
  final previousIsBlank = !hasLastLine || lastLineIsBlank;
  // The header row itself is still being written.
  if (previousIsBlank && _pipeLine.hasMatch(trailingLine)) {
    return trailingStart;
  }
  // The header row is complete and the delimiter row is not.
  if (hasLastLine &&
      lastLineIsPipe &&
      lineBeforeLastIsBlank &&
      _partialDelimiterRow.hasMatch(trailingLine)) {
    return lastLineStart;
  }
  return null;
}

/// How far back an unfinished inline construct may start and still be held.
/// Past this the opener is taken as literal text; without a bound a stray
/// `**` would hide the rest of a long paragraph until its line ends.
const int _inlineHoldLimit = 300;

/// Index in [line] where inline syntax that is still missing its closing
/// half begins, or null when there is none.
int? _unfinishedInlineStart(String line) {
  final length = line.length;
  int? openStrong;
  int? openStrike;
  int? result;

  void hold(int index) {
    if (result == null || index < result!) result = index;
  }

  var i = 0;
  while (i < length) {
    final unit = line.codeUnitAt(i);
    if (unit == 0x5C) {
      i += 2;
      continue;
    }
    if (unit == 0x60) {
      var run = 1;
      while (i + run < length && line.codeUnitAt(i + run) == 0x60) {
        run++;
      }
      final close = _closingBacktickRun(line, i + run, run);
      if (close < 0) {
        hold(i);
        break;
      }
      i = close + run;
      continue;
    }
    final isPair = i + 1 < length && line.codeUnitAt(i + 1) == unit;
    if (unit == 0x2A && isPair) {
      openStrong = openStrong == null ? i : null;
      i += 2;
      continue;
    }
    if (unit == 0x7E && isPair) {
      openStrike = openStrike == null ? i : null;
      i += 2;
      continue;
    }
    // `[!` is an alert marker, never a link.
    if (unit == 0x5B && i + 1 < length && line.codeUnitAt(i + 1) == 0x21) {
      i += 2;
      continue;
    }
    if (unit == 0x5B) {
      final start = i > 0 && line.codeUnitAt(i - 1) == 0x21 ? i - 1 : i;
      final labelEnd = line.indexOf(']', i + 1);
      if (labelEnd < 0) {
        hold(start);
        break;
      }
      if (labelEnd + 1 == length) {
        // `[label]` with nothing after it yet: a `(` may still follow.
        hold(start);
        break;
      }
      if (line.codeUnitAt(labelEnd + 1) == 0x28) {
        final destinationEnd = line.indexOf(')', labelEnd + 2);
        if (destinationEnd < 0) {
          hold(start);
          break;
        }
        i = destinationEnd + 1;
        continue;
      }
      i = labelEnd + 1;
      continue;
    }
    i++;
  }

  if (openStrong != null) hold(openStrong);
  if (openStrike != null) hold(openStrike);
  // A lone `*` or `~` at the very end may be the first half of a pair.
  if (length > 0) {
    final last = line.codeUnitAt(length - 1);
    final previous = length > 1 ? line.codeUnitAt(length - 2) : null;
    final lone =
        (last == 0x2A || last == 0x7E) && previous != last && previous != 0x5C;
    if (lone && result == null) hold(length - 1);
  }

  final start = result;
  if (start == null || length - start > _inlineHoldLimit) return null;
  return start;
}

int _closingBacktickRun(String line, int from, int run) {
  var i = from;
  while (i < line.length) {
    if (line.codeUnitAt(i) != 0x60) {
      i++;
      continue;
    }
    var length = 1;
    while (i + length < line.length && line.codeUnitAt(i + length) == 0x60) {
      length++;
    }
    if (length == run) return i;
    i += length;
  }
  return -1;
}

// Also inside block quotes and list items, and with escaped brackets in the
// label. Matching too much only costs a split; matching too little separates
// a link from its definition.
final _referenceDefinition = RegExp(
  r'^[ \t]*(?:>[ \t]*)*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?\[(?:[^\]\\]|\\.)+\]:',
);
final _spanningHtmlBlock = RegExp(
  r'^ {0,3}<(!--|\?|!\[CDATA\[|![A-Za-z]|(script|pre|style|textarea)([\s>]|$))',
  caseSensitive: false,
);
final _listItem = RegExp(r'^ {0,3}([-*+]|\d{1,9}[.)])([ \t]|$)');
final _listItemParts = RegExp(
  r'^( {0,3})([-*+]|\d{1,9}[.)])(?:( +)(?=[^ ])|[ \t]*$)',
);
final _nonItemBlockStart = RegExp(
  r'^(?:>|#{1,6}(?:[ \t]|$)|<|(?:[-*_][ \t]*){3,}$)',
);
final _closesList = RegExp(r'^ {0,3}(?:>|#{1,6}(?:[ \t]|$))');
final _fenceOpen = RegExp(r'^([ \t]*)(`{3,}|~{3,})(.*)$');
final _partialFenceStart = RegExp(r'^[ \t]*(`{1,2}|~{1,2})$');
final _detailsBlockOpenLine = RegExp(
  r'^ {0,3}<details(?:\s[^>]*)?>',
  caseSensitive: false,
);
final _detailsOpenTag = RegExp(r'<details(?:\s[^>]*)?>', caseSensitive: false);
final _detailsCloseTag = RegExp(r'</details\s*>', caseSensitive: false);
final _dollarMathOnlyLine = RegExp(r'^ {0,3}\$\$[ \t]*$');
final _bracketMathOnlyOpen = RegExp(r'^ {0,3}\\\[[ \t]*$');
final _bracketMathSingleLine = RegExp(r'^ {0,3}\\\[.*\\\][ \t]*$');
final _bracketMathCloseLine = RegExp(r'\\\][ \t]*$');
final _partialDollarClose = RegExp(r'^ {0,3}\$$');
final _partialBracketClose = RegExp(r'^ {0,3}\\$');

/// Finds the end of the line starting at [start] within `[start, limit)`.
/// Splits at `\n`, `\r\n` and a lone `\r`, matching the parser's line endings.
({int contentEnd, int lineEnd}) _nextLineSpan(
  String text,
  int start,
  int limit,
) {
  for (var i = start; i < limit; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A) {
      return (contentEnd: i, lineEnd: i + 1);
    }
    if (unit == 0x0D) {
      final lineEnd = (i + 1 < limit && text.codeUnitAt(i + 1) == 0x0A)
          ? i + 2
          : i + 1;
      return (contentEnd: i, lineEnd: lineEnd);
    }
  }
  return (contentEnd: limit, lineEnd: limit);
}

/// Returns whether `text.substring(firstNonWs, contentEnd).trim().isEmpty`,
/// avoiding substring allocation on the common ASCII fast path.
bool _isBlankAfterAsciiWs(String text, int firstNonWs, int contentEnd) {
  if (firstNonWs >= contentEnd) return true;
  final first = text.codeUnitAt(firstNonWs);
  if (first > 0x20 && first < 0x7F) return false;
  return text.substring(firstNonWs, contentEnd).trim().isEmpty;
}

bool _isReferenceDefinitionStarter(int unit) {
  return unit == 0x5B /* [ */ ||
      unit == 0x3E /* > */ ||
      unit == 0x2D /* - */ ||
      unit == 0x2A /* * */ ||
      unit == 0x2B /* + */ ||
      (unit >= 0x30 && unit <= 0x39);
}

int _indexOfCharInSlice(String text, int charCode, int start, int end) {
  for (var i = start; i < end; i++) {
    if (text.codeUnitAt(i) == charCode) return i;
  }
  return -1;
}

int _indexOfTwoCharsInSlice(
  String text,
  int first,
  int second,
  int start,
  int end,
) {
  final limit = end - 1;
  for (var i = start; i < limit; i++) {
    if (text.codeUnitAt(i) == first && text.codeUnitAt(i + 1) == second) {
      return i;
    }
  }
  return -1;
}

bool _matchesReferenceDefinitionSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int firstUnit,
}) {
  if (!_isReferenceDefinitionStarter(firstUnit)) return false;
  final closeColon = _indexOfTwoCharsInSlice(
    text,
    0x5D /* ] */,
    0x3A /* : */,
    firstNonWs,
    contentEnd,
  );
  if (closeColon < 0) return false;
  return _referenceDefinition.hasMatch(text.substring(lineStart, contentEnd));
}

bool _hasCrossBlockConstructSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
}) {
  if (_matchesReferenceDefinitionSlice(
    text,
    lineStart: lineStart,
    firstNonWs: firstNonWs,
    contentEnd: contentEnd,
    firstUnit: firstUnit,
  )) {
    return true;
  }
  if (!hasTabInIndent && indent <= 3 && firstUnit == 0x3C /* < */ ) {
    return _spanningHtmlBlock.hasMatch(text.substring(lineStart, contentEnd));
  }
  return false;
}

final _emptyListItem = RegExp(r'^ {0,3}(?:[-*+]|\d{1,9}[.)])[ \t]*$');

/// Whether the list item on `text[lineStart..contentEnd)` has nothing after its
/// marker.
bool _isEmptyListItemSlice(String text, int lineStart, int contentEnd) {
  if (contentEnd - lineStart > 14) return false;
  return _emptyListItem.hasMatch(text.substring(lineStart, contentEnd));
}

// A label that is still open at the end of its line, after the same
// prefixes [_referenceDefinition] allows.
final _openLabel = RegExp(
  r'^[ \t]*(?:>[ \t]*)*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?\[[^\]]*$',
);

/// Whether the line at `[lineStart, contentEnd)` opens a reference definition
/// whose label runs on to a later line (`[Foo` / `bar]: /url`). A label cannot
/// hold a blank line, so the search stops at one.
bool _startsSpanningDefinitionSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int lineEnd,
  required int textLen,
  required int firstUnit,
}) {
  if (!_isReferenceDefinitionStarter(firstUnit)) return false;
  final open = _indexOfCharInSlice(text, 0x5B /* [ */, firstNonWs, contentEnd);
  if (open < 0) return false;
  if (_indexOfCharInSlice(text, 0x5D /* ] */, open + 1, contentEnd) >= 0) {
    return false;
  }
  if (!_openLabel.hasMatch(text.substring(lineStart, contentEnd))) {
    return false;
  }
  var nextStart = lineEnd;
  while (nextStart < textLen) {
    final (:contentEnd, :lineEnd) = _nextLineSpan(text, nextStart, textLen);
    var nextFirst = nextStart;
    while (nextFirst < contentEnd) {
      final u = text.codeUnitAt(nextFirst);
      if (u != 0x20 && u != 0x09) break;
      nextFirst++;
    }
    if (_isBlankAfterAsciiWs(text, nextFirst, contentEnd)) return false;
    final close = _indexOfCharInSlice(
      text,
      0x5D /* ] */,
      nextFirst,
      contentEnd,
    );
    if (close < 0) {
      nextStart = lineEnd;
      continue;
    }
    return close + 1 < contentEnd && text.codeUnitAt(close + 1) == 0x3A;
  }
  return false;
}

bool _startsNewBlockSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
  required bool currentHasListItem,
  required int? listMarker,
}) {
  // Indented lines may continue a list item or form an indented code block
  // that merges with the preceding one; keep them with the current block.
  if (firstNonWs > lineStart) return false;
  // A list item after a blank line continues a (loose) list, unless its
  // marker differs from that list's: `1.` after `-` starts another list.
  if (currentHasListItem &&
      _isListItemSlice(
        text,
        lineStart: lineStart,
        firstNonWs: firstNonWs,
        contentEnd: contentEnd,
        indent: indent,
        hasTabInIndent: hasTabInIndent,
        firstUnit: firstUnit,
      )) {
    return listMarker != null &&
        _listMarkerOfSlice(text, firstNonWs) != listMarker;
  }
  return true;
}

/// What tells one list from another: the bullet character of a bullet item,
/// or the delimiter (`.` or `)`) of an ordered one. The line must start a list
/// item at [firstNonWs].
int _listMarkerOfSlice(String text, int firstNonWs) {
  var i = firstNonWs;
  // Past the digits of an ordered item to its delimiter.
  while (text.codeUnitAt(i) >= 0x30 && text.codeUnitAt(i) <= 0x39) {
    i++;
  }
  return text.codeUnitAt(i);
}

bool _isListItemStarter(int unit) {
  return unit == 0x2D /* - */ ||
      unit == 0x2A /* * */ ||
      unit == 0x2B /* + */ ||
      (unit >= 0x30 && unit <= 0x39);
}

/// A line such as `* * *` looks like a list item and is a thematic break.
bool _isListItemSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
}) {
  if (hasTabInIndent || indent > 3 || !_isListItemStarter(firstUnit)) {
    return false;
  }
  if (_isThematicBreakSlice(
    text,
    firstNonWs,
    contentEnd,
    indent,
    hasTabInIndent,
  )) {
    return false;
  }
  return _listItem.hasMatch(text.substring(lineStart, contentEnd));
}

/// Whether `text[firstNonWs..contentEnd)` is three or more `-`, `*` or `_`
/// with nothing but spaces/tabs between them, indented by at most three spaces.
bool _isThematicBreakSlice(
  String text,
  int firstNonWs,
  int contentEnd,
  int indent,
  bool hasTabInIndent,
) {
  if (hasTabInIndent || indent > 3 || firstNonWs >= contentEnd) return false;
  final mark = text.codeUnitAt(firstNonWs);
  if (mark != 0x2D && mark != 0x2A && mark != 0x5F) return false;
  var marks = 0;
  for (var i = firstNonWs; i < contentEnd; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == mark) {
      marks++;
    } else if (unit != 0x20 && unit != 0x09) {
      return false;
    }
  }
  return marks >= 3;
}

/// Column where the content of the list item starting on
/// `text[lineStart..contentEnd)` begins, or null when it does not start one.
int? _listItemContentIndentSlice(
  String text, {
  required int lineStart,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
}) {
  if (hasTabInIndent || indent > 3 || !_isListItemStarter(firstUnit)) {
    return null;
  }
  final line = text.substring(lineStart, contentEnd);
  final match = _listItemParts.firstMatch(line);
  if (match == null) return null;
  if (_isThematicBreakSlice(
    text,
    lineStart + indent,
    contentEnd,
    indent,
    hasTabInIndent,
  )) {
    return null;
  }
  if (!_listItem.hasMatch(line)) return null;
  final spaces = match.group(3)?.length ?? 1;
  // Five or more spaces after the marker start an indented code block inside
  // the item, whose content column is one past the marker.
  return match.group(1)!.length +
      match.group(2)!.length +
      (spaces >= 1 && spaces <= 4 ? spaces : 1);
}

/// Whether an unindented line starts a block that cannot be part of a list
/// item (a quote, heading, rule or raw HTML). A plain text line does not
/// count: it may be a lazy continuation of the item's paragraph.
bool _endsListItemSlice(
  String text, {
  required int lineStart,
  required int firstNonWs,
  required int contentEnd,
  required int firstUnit,
}) {
  if (firstNonWs > lineStart) return false;
  if (firstUnit != 0x3E /* > */ &&
      firstUnit != 0x23 /* # */ &&
      firstUnit != 0x3C /* < */ &&
      firstUnit != 0x2D /* - */ &&
      firstUnit != 0x2A /* * */ &&
      firstUnit != 0x5F /* _ */ ) {
    return false;
  }
  return _nonItemBlockStart.hasMatch(text.substring(lineStart, contentEnd));
}

bool _closesListSlice(
  String text, {
  required int lineStart,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
}) {
  if (hasTabInIndent || indent > 3) return false;
  if (firstUnit != 0x3E /* > */ && firstUnit != 0x23 /* # */ ) return false;
  return _closesList.hasMatch(text.substring(lineStart, contentEnd));
}

bool _isPartialOpeningFenceLine(String line, {required int? containerIndent}) {
  final indent = _indentWidth(_leadingWhitespace(line));
  final inContainer = containerIndent != null && indent >= containerIndent;
  if (!inContainer && indent > 3) return false;
  if (_partialFenceStart.hasMatch(line)) return true;
  final match = _fenceOpen.firstMatch(line);
  if (match == null) return false;
  final marker = match.group(2)!;
  final info = match.group(3)!;
  // Backtick fences cannot contain backticks in the info string (e.g. ```` ```foo` ````).
  if (marker.startsWith('`') && info.contains('`')) return false;
  return true;
}

bool _isPartialOpeningMathLine(
  String line, {
  required bool bracket,
  required bool dollar,
}) {
  return (dollar && _dollarMathOnlyLine.hasMatch(line)) ||
      (bracket && _bracketMathOnlyOpen.hasMatch(line));
}

String _leadingWhitespace(String line) {
  var end = 0;
  while (end < line.length &&
      (line.codeUnitAt(end) == 0x20 || line.codeUnitAt(end) == 0x09)) {
    end++;
  }
  return line.substring(0, end);
}

int _updateDetailsDepthSlice(
  int depth,
  String text, {
  required int lineStart,
  required int contentEnd,
  required int indent,
  required bool hasTabInIndent,
  required int firstUnit,
}) {
  if (depth == 0) {
    if (hasTabInIndent || indent > 3 || firstUnit != 0x3C /* < */ ) {
      return 0;
    }
    final line = text.substring(lineStart, contentEnd);
    if (!_detailsBlockOpenLine.hasMatch(line)) return 0;
    final opens = _detailsOpenTag.allMatches(line).length;
    final closes = _detailsCloseTag.allMatches(line).length;
    final next = opens - closes;
    return next < 0 ? 0 : next;
  }
  final line = text.substring(lineStart, contentEnd);
  final lower = line.toLowerCase();
  if (!lower.contains('<details') && !lower.contains('</details')) {
    return depth;
  }
  final opens = _detailsOpenTag.allMatches(line).length;
  final closes = _detailsCloseTag.allMatches(line).length;
  final next = depth + opens - closes;
  return next < 0 ? 0 : next;
}

class _Fence {
  const _Fence(this.charCode, this.length, this.indent, {this.containerIndent});

  final int charCode;
  final int length;
  final int indent;

  /// Content column of the list item the fence was opened in, or null when it
  /// is not inside one. Zero for `<details>`, which a line cannot leave by
  /// indentation.
  final int? containerIndent;

  /// At the top level a fence opens with at most three spaces of indentation;
  /// four or more make an indented code line whose backticks are just text.
  /// A fence indented at least to the content column of the open list item
  /// ([containerIndent]) belongs to that item, however deep that is.
  static _Fence? tryOpenSlice(
    String text, {
    required int firstNonWs,
    required int contentEnd,
    required int indent,
    required int firstUnit,
    required int? containerIndent,
  }) {
    if (firstUnit != 0x60 /* ` */ && firstUnit != 0x7E /* ~ */ ) return null;
    final inContainer = containerIndent != null && indent >= containerIndent;
    if (!inContainer && indent > 3) return null;
    var run = 1;
    while (firstNonWs + run < contentEnd &&
        text.codeUnitAt(firstNonWs + run) == firstUnit) {
      run++;
    }
    if (run < 3) return null;
    // Backtick fences may not have backticks in the info string.
    if (firstUnit == 0x60) {
      for (var i = firstNonWs + run; i < contentEnd; i++) {
        if (text.codeUnitAt(i) == 0x60) return null;
      }
    }
    return _Fence(
      firstUnit,
      run,
      indent,
      containerIndent: inContainer ? containerIndent : null,
    );
  }

  /// Whether a line leaves the list item this fence was opened in. A fence is
  /// closed by the end of its container even without a closing fence line.
  bool isEndedByContainer({required int indent, required bool isBlank}) {
    final container = containerIndent;
    if (container == null || container == 0 || isBlank) return false;
    return indent < container;
  }

  bool isClosedBySlice(
    String text, {
    required int firstNonWs,
    required int contentEnd,
    required int indent,
    required int firstUnit,
  }) {
    if (firstUnit != charCode) return false;
    final maxIndent = this.indent > 3 ? this.indent : 3;
    if (indent > maxIndent) return false;
    var run = 1;
    while (firstNonWs + run < contentEnd &&
        text.codeUnitAt(firstNonWs + run) == charCode) {
      run++;
    }
    if (run < length) return false;
    for (var i = firstNonWs + run; i < contentEnd; i++) {
      final u = text.codeUnitAt(i);
      if (u != 0x20 && u != 0x09) {
        return _isBlankAfterAsciiWs(text, i, contentEnd);
      }
    }
    return true;
  }

  /// Whether [line] is a partial closing fence run (`1 .. length - 1` matching
  /// characters with optional indentation) that has not yet completed.
  bool isPartialClosingRun(String line) {
    var i = 0;
    while (i < line.length) {
      final code = line.codeUnitAt(i);
      if (code != 0x20 && code != 0x09) break;
      i++;
    }
    if (i >= line.length) return false;

    final maxIndent = indent > 3 ? indent : 3;
    if (_indentWidth(line.substring(0, i)) > maxIndent) return false;

    var runLength = 0;
    while (i < line.length && line.codeUnitAt(i) == charCode) {
      runLength++;
      i++;
    }
    if (i != line.length) return false;
    return runLength > 0 && runLength < length;
  }
}

enum _BlockMathKind { dollar, bracket }

class _BlockMathDelimiter {
  const _BlockMathDelimiter(this.kind);

  final _BlockMathKind kind;

  static _BlockMathDelimiter? tryOpenSlice(
    String text, {
    required int lineStart,
    required int contentEnd,
    required int indent,
    required bool hasTabInIndent,
    required int firstUnit,
    required bool bracket,
    required bool dollar,
  }) {
    if (hasTabInIndent || indent > 3) return null;
    if (dollar && firstUnit == 0x24 /* $ */ ) {
      if (_dollarMathOnlyLine.hasMatch(text.substring(lineStart, contentEnd))) {
        return const _BlockMathDelimiter(_BlockMathKind.dollar);
      }
    }
    if (bracket && firstUnit == 0x5C /* \ */ ) {
      final line = text.substring(lineStart, contentEnd);
      if (_bracketMathOnlyOpen.hasMatch(line) &&
          !_bracketMathSingleLine.hasMatch(line)) {
        return const _BlockMathDelimiter(_BlockMathKind.bracket);
      }
    }
    return null;
  }

  bool isClosedBySlice(
    String text, {
    required int lineStart,
    required int firstNonWs,
    required int contentEnd,
    required int indent,
    required bool hasTabInIndent,
    required int firstUnit,
  }) {
    switch (kind) {
      case _BlockMathKind.dollar:
        if (hasTabInIndent || indent > 3 || firstUnit != 0x24 /* $ */ ) {
          return false;
        }
        return _dollarMathOnlyLine.hasMatch(
          text.substring(lineStart, contentEnd),
        );
      case _BlockMathKind.bracket:
        final closeBracket = _indexOfTwoCharsInSlice(
          text,
          0x5C /* \ */,
          0x5D /* ] */,
          firstNonWs,
          contentEnd,
        );
        if (closeBracket < 0) return false;
        return _bracketMathCloseLine.hasMatch(
          text.substring(lineStart, contentEnd),
        );
    }
  }

  bool isPartialClosingRun(String line) {
    return switch (kind) {
      _BlockMathKind.dollar => _partialDollarClose.hasMatch(line),
      _BlockMathKind.bracket => _partialBracketClose.hasMatch(line),
    };
  }
}

int _indentWidth(String whitespace) {
  var width = 0;
  for (final unit in whitespace.codeUnits) {
    width += unit == 0x09 ? 4 - (width % 4) : 1;
  }
  return width;
}
