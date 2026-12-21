// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/settings/remote_admin_settings_screen.dart';
import 'package:socialmesh/generated/meshtastic/config.pbenum.dart'
    as config_pbenum;
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/app_providers.dart';

// A remote node's Admin Settings lists the same Device and Modules config
// screens as Settings, writing to that node, and leaves out the rows that only
// act on the connected radio.

const _localNode = 0x1001;
const _remoteNode = 0x2002;

class _Remote extends RemoteAdminNotifier {
  _Remote(this.initial);
  final RemoteAdminState initial;

  @override
  RemoteAdminState build() => initial;
}

class _Nodes extends NodesNotifier {
  _Nodes(this.initial);
  final Map<int, MeshNode> initial;

  @override
  Map<int, MeshNode> build() => initial;
}

class _NodeNum extends MyNodeNumNotifier {
  @override
  int? build() => _localNode;
}

Future<void> _pump(
  WidgetTester tester, {
  int? target = _remoteNode,
  String localFirmware = '2.7.15.567b8ea',
  String? remoteFirmware,
}) async {
  tester.view.physicalSize = const Size(1290, 8000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        remoteAdminProvider.overrideWith(
          () => _Remote(
            RemoteAdminState(targetNodeNum: target, targetNodeName: 'Hilltop'),
          ),
        ),
        myNodeNumProvider.overrideWith(_NodeNum.new),
        nodesProvider.overrideWith(
          () => _Nodes({
            _localNode: MeshNode(
              nodeNum: _localNode,
              firmwareVersion: localFirmware,
            ),
            _remoteNode: MeshNode(
              nodeNum: _remoteNode,
              firmwareVersion: remoteFirmware,
            ),
          }),
        ),
        deviceRegionProvider.overrideWith(
          (ref) => Stream.value(config_pbenum.Config_LoRaConfig_RegionCode.ANZ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: const RemoteAdminSettingsScreen(nodeNum: _remoteNode),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('lists every Device and Modules config screen for the node', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.text('Configuring Remote Node'), findsOneWidget);
    for (final title in [
      'Region / Frequency',
      'Device Role & Settings',
      'Radio Configuration',
      'Position & GPS',
      'Display Settings',
      'Bluetooth',
      'Network',
      'Power Management',
      'Security',
      'Device Management',
      'MQTT',
      'Store & Forward',
      'Detection Sensor',
      'External Notification',
      'Ambient Lighting',
      'PAX Counter',
      'Telemetry Intervals',
      'Serial',
      'Traffic Management',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(
      find.text('Set on Hilltop in Radio Configuration'),
      findsOneWidget,
      reason: 'the Region row edits the remote node, not the local radio',
    );
  });

  testWidgets('leaves out rows that act on the connected radio only', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.text('Force Sync'), findsNothing);
    expect(find.text('Device info'), findsNothing);
    expect(find.text('Scan QR Code'), findsNothing);
  });

  testWidgets('module rows follow the remote node firmware', (tester) async {
    await _pump(
      tester,
      localFirmware: '2.7.15.567b8ea',
      remoteFirmware: '2.8.1.0f1e2d3',
    );

    expect(find.text('Range Test'), findsNothing);
    expect(find.text('Mesh Beacon'), findsOneWidget);
  });

  testWidgets('unknown remote firmware keeps every module row', (tester) async {
    await _pump(tester, localFirmware: '2.8.1.0f1e2d3');

    expect(find.text('Range Test'), findsOneWidget);
    expect(find.text('Mesh Beacon'), findsOneWidget);
  });

  testWidgets('shows no rows once the node is no longer the target', (
    tester,
  ) async {
    await _pump(tester, target: null);

    expect(
      find.text('Device not connected. Connect to a device to manage it.'),
      findsOneWidget,
    );
    expect(find.text('Device Role & Settings'), findsNothing);
    expect(find.text('MQTT'), findsNothing);
  });
}
