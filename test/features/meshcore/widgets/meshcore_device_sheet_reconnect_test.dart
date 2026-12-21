// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The MeshCore device sheet offers Reconnect while the radio is
// disconnected, so it can be reached from screens without the shell
// banner, such as a chat. While a reconnect runs, the button shows it and
// cannot be pressed again. Scan for Devices leads to the Scanner to choose
// another radio, and while a reconnect runs it cancels it first.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/glass_scaffold.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_device_sheet.dart';
import 'package:socialmesh/providers/app_providers.dart';

import '../../../support/shell_fixture.dart';

void main() {
  // In the app the sheet opens over a shell screen, which shows its
  // snackbars.
  Future<void> pumpSheet(WidgetTester tester) => pumpStandaloneScreen(
    tester,
    GlassScaffold.body(
      title: 'Shell',
      hasScrollBody: true,
      body: MeshCoreDeviceSheetContent(scrollController: ScrollController()),
    ),
  );

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  testWidgets('disconnected: Reconnect is offered', (tester) async {
    await pumpSheet(tester);
    expect(button('Reconnect'), findsOneWidget);
    expect(find.text('Disconnect'), findsNothing);
  });

  testWidgets('Reconnect with no saved radio says so', (tester) async {
    await pumpSheet(tester);
    await tester.tap(button('Reconnect'));
    await tester.pump();
    expect(find.text('No saved device to reconnect to'), findsOneWidget);
  });

  testWidgets('while reconnecting the button shows it and is disabled', (
    tester,
  ) async {
    await pumpSheet(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MeshCoreDeviceSheetContent)),
    );
    container
        .read(autoReconnectStateProvider.notifier)
        .setState(AutoReconnectState.scanning);
    await tester.pump();
    final reconnecting = tester.widget<ButtonStyleButton>(
      button('Reconnecting...'),
    );
    expect(reconnecting.onPressed, isNull);
    // The way to another radio stays open, and says it stops the reconnect.
    expect(button('Cancel reconnect'), findsOneWidget);
  });

  testWidgets('disconnected: Scan for Devices opens the Scanner and stops '
      'reconnecting to the saved radio', (tester) async {
    await pumpSheet(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MeshCoreDeviceSheetContent)),
    );
    container
        .read(autoReconnectStateProvider.notifier)
        .setState(AutoReconnectState.scanning);
    await tester.pump();

    await tester.tap(button('Cancel reconnect'));
    await tester.pump();

    expect(container.read(appInitProvider), AppInitState.needsScanner);
    expect(container.read(userDisconnectedProvider), isTrue);
    expect(container.read(autoReconnectStateProvider), AutoReconnectState.idle);
  });

  testWidgets('disconnected and idle: Scan for Devices is offered', (
    tester,
  ) async {
    await pumpSheet(tester);
    expect(button('Scan for Devices'), findsOneWidget);
  });
}
