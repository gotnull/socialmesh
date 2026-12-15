// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/services/meshcore/meshcore_receiver_restart.dart';

void main() {
  test('a move of 20 MHz or more stops the receiver', () {
    // RadioLib recalibrates an SX126x at a 20 MHz step.
    expect(meshCoreRetuneStopsReceiver(918000, 898000), isTrue);
    expect(meshCoreRetuneStopsReceiver(918000, 898001), isFalse);
    expect(meshCoreRetuneStopsReceiver(918000, 433650), isTrue);
    expect(meshCoreRetuneStopsReceiver(918000, 915800), isFalse);
    expect(meshCoreRetuneStopsReceiver(918000, 918000), isFalse);
  });

  test('an unknown starting frequency counts as one that stops it', () {
    expect(meshCoreRetuneStopsReceiver(null, 918000), isTrue);
  });
}
