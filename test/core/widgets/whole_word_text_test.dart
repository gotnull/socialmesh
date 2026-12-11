// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/info_table.dart';
import 'package:socialmesh/core/widgets/whole_word_text.dart';

// Labels wrap between words and never inside one: a word wider than its
// space shrinks to fit instead. The test font draws every glyph as a
// square one font size wide and one font size tall.

const _size = 14.0;

Future<void> _pump(WidgetTester tester, Widget child, {double? width}) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            // Line height of one font size, so a line count is height
            // over font size.
            child: DefaultTextStyle.merge(
              style: const TextStyle(height: 1),
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );

Finder _label(String text) => find.text(text);

// The font size drawn, after any shrinking.
double _fontSize(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(_label(text)).textScaler.scale(_size);

void main() {
  testWidgets('a word wider than its space shrinks onto one line', (
    tester,
  ) async {
    await _pump(
      tester,
      const WholeWordText('Classification', style: TextStyle(fontSize: _size)),
      width: 98,
    );
    final size = _fontSize(tester, 'Classification');
    expect(size, lessThan(_size));
    expect(
      tester.getSize(_label('Classification')).height,
      closeTo(size, 0.5),
      reason: 'one line, not the word broken over two',
    );
  });

  testWidgets('words that fit keep their size and wrap between words', (
    tester,
  ) async {
    await _pump(
      tester,
      const WholeWordText('Last heard', style: TextStyle(fontSize: _size)),
      width: 84,
    );
    expect(_fontSize(tester, 'Last heard'), _size);
    expect(tester.getSize(_label('Last heard')).height, _size * 2);
  });

  testWidgets('without a width limit the text keeps its size', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            WholeWordText('Classification', style: TextStyle(fontSize: _size)),
          ],
        ),
      ),
    );
    expect(_fontSize(tester, 'Classification'), _size);
  });

  testWidgets('an InfoTable label never breaks inside a word', (tester) async {
    await _pump(
      tester,
      InfoTable(
        rows: [InfoTableRow(label: 'Classification', value: 'Contact')],
      ),
      width: 280,
    );
    final size = _fontSize(tester, 'Classification');
    expect(
      tester.getSize(_label('Classification')).height,
      closeTo(size, 0.5),
      reason: 'one line, not the word broken over two',
    );
    // The row sizes itself from the label's intrinsic height: one line of
    // value text and its 14-point padding above and below.
    expect(tester.getSize(find.byType(IntrinsicHeight)).height, _size + 2 * 14);
  });
}
