// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Text that wraps between words and never inside one.
///
/// Flutter breaks a word that is wider than its line between two letters.
/// When the widest word does not fit, this shrinks the text just enough
/// for it to fit, as UIKit labels do with `adjustsFontSizeToFitWidth`.
/// Text whose words all fit keeps its size and wraps as usual.
///
/// It reports intrinsic sizes for the shrunk text, so it works inside
/// [IntrinsicHeight] rows.
class WholeWordText extends StatelessWidget {
  const WholeWordText(this.text, {super.key, this.style, this.textAlign});

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => _FitWords(
    inheritedScaler: MediaQuery.textScalerOf(context),
    child: Text(text, style: style, textAlign: textAlign),
  );
}

class _FitWords extends SingleChildRenderObjectWidget {
  const _FitWords({required this.inheritedScaler, required Text child})
    : super(child: child);

  final TextScaler inheritedScaler;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFitWords(inheritedScaler);

  @override
  void updateRenderObject(BuildContext context, _RenderFitWords renderObject) {
    renderObject.inheritedScaler = inheritedScaler;
  }
}

// Sets the text scale of its paragraph child from the width it is given:
// the inherited scale, reduced until the widest word fits. The child is the
// RenderParagraph of a plain Text, so its span is a single TextSpan.
class _RenderFitWords extends RenderProxyBox {
  _RenderFitWords(this._inheritedScaler);

  static const int _maxFitPasses = 3;
  static const double _fitSlack = 0.5;

  TextScaler _inheritedScaler;
  set inheritedScaler(TextScaler value) {
    if (value == _inheritedScaler) return;
    _inheritedScaler = value;
    markNeedsLayout();
  }

  // Widest word at the inherited scale, for the span it was measured on.
  InlineSpan? _measuredSpan;
  TextScaler? _measuredScaler;
  double _widestAtInherited = 0;

  RenderParagraph get _paragraph => child! as RenderParagraph;
  TextSpan get _span => _paragraph.text as TextSpan;

  TextScaler _scalerFor(double maxWidth) {
    if (!maxWidth.isFinite || maxWidth <= 0) return _inheritedScaler;
    if (_measuredSpan != _span || _measuredScaler != _inheritedScaler) {
      _measuredSpan = _span;
      _measuredScaler = _inheritedScaler;
      _widestAtInherited = _widestWord(_inheritedScaler);
    }
    if (_widestAtInherited <= maxWidth) return _inheritedScaler;
    // Width grows in a straight line with the scale, plus a part that does
    // not scale (letter and word spacing), so each pass solves the line
    // through the last two measurements. A little under the limit leaves
    // room for rounding in line breaking.
    final target = maxWidth - _fitSlack;
    final fontSize = _span.style?.fontSize ?? kDefaultFontSize;
    var lastFactor = _inheritedScaler.scale(fontSize) / fontSize;
    var lastWidth = _widestAtInherited;
    var factor = lastFactor * target / lastWidth;
    var width = _widestWord(TextScaler.linear(factor));
    for (var pass = 0; pass < _maxFitPasses && width > target; pass++) {
      final slope = (width - lastWidth) / (factor - lastFactor);
      if (slope <= 0) break;
      lastFactor = factor;
      lastWidth = width;
      factor += (target - width) / slope;
      width = _widestWord(TextScaler.linear(factor));
    }
    return TextScaler.linear(factor);
  }

  double _widestWord(TextScaler scaler) {
    var widest = 0.0;
    for (final word in (_span.text ?? '').split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      final painter = TextPainter(
        text: TextSpan(text: word, style: _span.style),
        textDirection: _paragraph.textDirection,
        textScaler: scaler,
        locale: _paragraph.locale,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return widest;
  }

  TextPainter _painterFor(TextScaler scaler) => TextPainter(
    text: _span,
    textAlign: _paragraph.textAlign,
    textDirection: _paragraph.textDirection,
    textScaler: scaler,
    textHeightBehavior: _paragraph.textHeightBehavior,
    locale: _paragraph.locale,
  );

  double _heightFor(double width) {
    final painter = _painterFor(_scalerFor(width))..layout(maxWidth: width);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  double _widthAtInherited({required bool min}) {
    final painter = _painterFor(_inheritedScaler)..layout();
    final width = min ? painter.minIntrinsicWidth : painter.maxIntrinsicWidth;
    painter.dispose();
    return width;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _widthAtInherited(min: true);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _widthAtInherited(min: false);

  @override
  double computeMinIntrinsicHeight(double width) => _heightFor(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _heightFor(width);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final painter = _painterFor(_scalerFor(constraints.maxWidth))
      ..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
    final size = constraints.constrain(painter.size);
    painter.dispose();
    return size;
  }

  @override
  void performLayout() {
    final paragraph = _paragraph;
    final scaler = _scalerFor(constraints.maxWidth);
    // The scale is set before the child is laid out in this pass, through
    // the framework's hook for changing a subtree during layout (the one
    // LayoutBuilder uses).
    invokeLayoutCallback<BoxConstraints>((_) => paragraph.textScaler = scaler);
    paragraph.layout(constraints, parentUsesSize: true);
    size = paragraph.size;
  }
}
