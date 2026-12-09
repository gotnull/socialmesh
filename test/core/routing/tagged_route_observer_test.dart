// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/routing/notification_routes.dart';
import 'package:socialmesh/core/routing/tagged_route_observer.dart';

void main() {
  late List<String> events;
  late TaggedRouteObserver observer;

  setUp(() {
    events = [];
    observer = TaggedRouteObserver(
      onOpened: (name) => events.add('open $name'),
      onClosed: (name) => events.add('close $name'),
    );
  });

  Future<NavigatorState> pumpApp(WidgetTester tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [observer],
        home: const Text('home'),
      ),
    );
    return key.currentState!;
  }

  testWidgets('path routes such as the initial route are ignored', (
    tester,
  ) async {
    final navigator = await pumpApp(tester);
    navigator.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings'),
        builder: (_) => const Text('settings'),
      ),
    );
    await tester.pumpAndSettle();
    expect(events, isEmpty);
  });

  testWidgets('a tagged route opens on push and closes after its exit', (
    tester,
  ) async {
    final navigator = await pumpApp(tester);
    final tag = nodeDetailRouteName(7);
    navigator.push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: tag),
        builder: (_) => const Text('node'),
      ),
    );
    expect(events, ['open $tag'], reason: 'reported before the first frame');
    await tester.pumpAndSettle();

    navigator.pop();
    await tester.pump();
    expect(events, ['open $tag'], reason: 'still on screen while it exits');
    await tester.pumpAndSettle();
    expect(events, ['open $tag', 'close $tag']);
  });
}
