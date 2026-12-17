// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/net/web_page_load_error.dart';
import 'package:webview_flutter/webview_flutter.dart';

WebResourceError _error({WebResourceErrorType? type, bool? isForMainFrame}) =>
    WebResourceError(
      errorCode: -1,
      description: 'error',
      errorType: type,
      isForMainFrame: isForMainFrame,
    );

void main() {
  test('a failed main-frame load is a page load failure', () {
    expect(
      isPageLoadFailure(
        _error(type: WebResourceErrorType.unknown, isForMainFrame: true),
      ),
      isTrue,
    );
  });

  test('a connectivity failure counts even off the main frame', () {
    for (final type in [
      WebResourceErrorType.hostLookup,
      WebResourceErrorType.connect,
      WebResourceErrorType.timeout,
    ]) {
      expect(
        isPageLoadFailure(_error(type: type, isForMainFrame: false)),
        isTrue,
        reason: '$type',
      );
    }
  });

  test('a broken sub-resource on a loaded page is not', () {
    expect(
      isPageLoadFailure(
        _error(type: WebResourceErrorType.fileNotFound, isForMainFrame: false),
      ),
      isFalse,
    );
    expect(isPageLoadFailure(_error()), isFalse);
  });
}
