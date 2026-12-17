// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';

import '../../../core/l10n/l10n_extension.dart';

/// Label for a phone-to-radio location feed interval, such as "30 seconds"
/// or "5 minutes".
String phoneLocationIntervalLabel(BuildContext context, int seconds) {
  if (seconds < 60) {
    return context.l10n.settingsProvideLocationIntervalSeconds(seconds);
  }
  return context.l10n.settingsProvideLocationIntervalMinutes(seconds ~/ 60);
}
