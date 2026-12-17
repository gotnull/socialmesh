// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:webview_flutter/webview_flutter.dart';

const Set<WebResourceErrorType> _connectivityErrorTypes = {
  WebResourceErrorType.hostLookup,
  WebResourceErrorType.connect,
  WebResourceErrorType.timeout,
};

/// Whether a web view error means the page itself failed to load, so the
/// screen shows its offline placeholder. A failed main-frame load counts, as
/// does any connectivity failure; a broken image or script on an otherwise
/// loaded page does not.
bool isPageLoadFailure(WebResourceError error) {
  if (error.isForMainFrame ?? false) return true;
  return _connectivityErrorTypes.contains(error.errorType);
}
