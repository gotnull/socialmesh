// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Disconnected from its MeshCore radio, the shell banner offers Scanner as
// well as Reconnect, so another radio can be chosen without waiting for a
// reconnect to the saved one to time out.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/navigation/meshcore_shell.dart';
import 'package:socialmesh/providers/app_providers.dart';

import '../../support/shell_fixture.dart';

void main() {
  const scanner = ValueKey('meshcore-shell-banner-scanner');

  testWidgets('the disconnected banner offers Scanner and Reconnect', (
    tester,
  ) async {
    await pumpMeshCoreShell(tester);
    expect(find.byKey(scanner), findsOneWidget);
    expect(find.text('Reconnect'), findsWidgets);
  });

  testWidgets('Scanner opens the Scanner and stops reconnecting', (
    tester,
  ) async {
    await pumpMeshCoreShell(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MeshCoreShell)),
    );

    await tester.tap(find.byKey(scanner));
    await tester.pump();

    expect(container.read(appInitProvider), AppInitState.needsScanner);
    expect(container.read(userDisconnectedProvider), isTrue);
  });
}
