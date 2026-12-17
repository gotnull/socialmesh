// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/layout/adaptive_layout.dart';
import 'package:socialmesh/features/meshcore/screens/widgets/meshcore_contact_list_panel.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// The MeshCore map on two-pane windows, as the Meshtastic map: the contact
// list sits beside the map instead of sliding over it, can be hidden, and
// the map keeps its state when the layout changes (K-C36). Phones keep the
// list over the map.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _panelLeft = AdaptiveLayout.railWidth;
const _panelRight =
    AdaptiveLayout.railWidth + AdaptiveLayout.listPreferredWidth;

MeshCoreContact _contact(int seed, String name, double lat, double lon) =>
    MeshCoreContact(
      publicKey: Uint8List.fromList(List.generate(32, (i) => seed + i)),
      name: name,
      type: 1,
      pathLength: 0,
      path: Uint8List(0),
      latitude: lat,
      longitude: lon,
      lastSeen: DateTime(2026, 12, 11, 9),
    );

class _Contacts extends MeshCoreContactsNotifier {
  @override
  MeshCoreContactsState build() => MeshCoreContactsState(
    contacts: [
      _contact(0x10, 'Map Fixture A', -37.81, 144.96),
      _contact(0x40, 'Map Fixture B', -37.82, 144.98),
    ],
  );
}

Future<void> _pumpMap(WidgetTester tester, Viewport v) async {
  v.applyTo(tester);
  await pumpMeshCoreShell(
    tester,
    adaptiveLayout: true,
    overrides: [
      meshCoreContactsProvider.overrideWith(_Contacts.new),
      linkStatusProvider.overrideWithValue(
        const LinkStatus(
          protocol: LinkProtocol.meshcore,
          status: LinkConnectionStatus.connected,
          deviceName: 'Radio Fixture',
        ),
      ),
    ],
  );
  await tester.tap(find.text('Map').last);
  await tester.pump(const Duration(seconds: 1));
}

Rect _rect(WidgetTester tester, Finder f) => tester.getRect(f);

void main() {
  testWidgets('a two-pane window shows the contact list beside the map', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    final list = _rect(tester, find.byType(MeshCoreContactListPanel));
    expect(list.left, greaterThanOrEqualTo(_panelLeft));
    expect(list.right, lessThanOrEqualTo(_panelRight));
    expect(
      _rect(tester, find.byType(FlutterMap)).left,
      greaterThanOrEqualTo(_panelRight),
    );
    await unmountShell(tester);
  });

  testWidgets('a phone keeps the list hidden over a full-width map', (
    tester,
  ) async {
    await _pumpMap(tester, _phone);
    expect(_rect(tester, find.byType(FlutterMap)).width, _phone.size.width);
    expect(
      _rect(tester, find.byType(MeshCoreContactListPanel)).right,
      lessThanOrEqualTo(0),
    );
    await unmountShell(tester);
  });

  testWidgets('hiding the list widens the map', (tester) async {
    await _pumpMap(tester, _wide);
    await tester.tap(
      find.descendant(
        of: find.byType(MeshCoreContactListPanel),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MeshCoreContactListPanel), findsNothing);
    expect(
      _rect(tester, find.byType(FlutterMap)).left,
      AdaptiveLayout.railWidth,
    );
    await unmountShell(tester);
  });

  testWidgets('the map keeps its state when the layout changes', (
    tester,
  ) async {
    await _pumpMap(tester, _wide);
    final original = tester.state(find.byType(FlutterMap));

    _phone.applyTo(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(tester.state(find.byType(FlutterMap)), original), isTrue);
    await unmountShell(tester);
  });
}
