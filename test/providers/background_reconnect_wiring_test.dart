// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Android background reconnect manager only runs while it observes the
// transport, so every path that completes a Meshtastic BLE connect must wire
// it, and cleanup inside a connect attempt must not stop the foreground
// service (which disposes the manager). Driving these paths end to end needs
// the Bluetooth stack, so the contract is pinned at source level.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _body(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, isNonNegative, reason: 'missing $signature');
  // The next member at class indentation ends the body.
  final end = source.indexOf(RegExp(r'\n  [A-Za-z@/]'), start + 1);
  return source.substring(start, end == -1 ? source.length : end);
}

void main() {
  late String connection;
  late String app;
  late String ble;

  setUpAll(() async {
    connection = await File('lib/providers/connection_providers.dart')
        .readAsString();
    app = await File('lib/providers/app_providers.dart').readAsString();
    ble = await File('lib/services/transport/ble_transport.dart')
        .readAsString();
  });

  test('a radio picked in the Scanner wires the manager', () {
    expect(
      _body(connection, 'void markAsPaired('),
      contains('observeBackgroundReconnect(device)'),
    );
  });

  test('a startup or resume reconnect wires the manager', () {
    expect(
      _body(connection, 'Future<void> _connectToDevice('),
      contains('observeBackgroundReconnect(device)'),
    );
  });

  test('the scan-based reconnect loop wires the manager', () {
    final start = app.indexOf('Future<void> _performReconnect(');
    expect(start, isNonNegative);
    final end = app.indexOf('\n}\n', start);
    expect(
      app.substring(start, end),
      contains('.observeBackgroundReconnect(foundDevice)'),
    );
  });

  test('the manager is wired only for BLE with a foreground service', () {
    final wiring = _body(
      connection,
      'void observeBackgroundReconnect(DeviceInfo device)',
    );
    final guard = wiring.indexOf('supportsForegroundService');
    final observe = wiring.indexOf('reconnectManager.observe(');
    expect(wiring, contains('transport.type != TransportType.ble'));
    expect(guard, isNonNegative);
    expect(guard, lessThan(observe));
  });

  test('the manager reads the auto-reconnect setting', () {
    expect(
      _body(connection, 'void observeBackgroundReconnect(DeviceInfo device)'),
      contains('isAutoReconnectEnabled: () =>'),
    );
  });

  test('callers rely on the guard inside the wiring', () {
    // Every call site goes through the single check, so no connect path can
    // wire the manager on a platform without a foreground service.
    expect(
      _body(connection, 'void markAsPaired('),
      isNot(contains('supportsForegroundService')),
    );
    expect(
      _body(connection, 'Future<void> _connectToDevice('),
      isNot(contains('supportsForegroundService')),
    );
  });

  test('cleanup inside connect keeps the foreground service', () {
    final connect = _body(ble, 'Future<void> connect(DeviceInfo device)');
    expect(connect, isNot(contains('await disconnect();')));
    expect(connect, contains('_disconnect(stopBackgroundService: false)'));
  });

  test('an explicit disconnect still stops the foreground service', () {
    expect(
      ble,
      contains(
        'Future<void> disconnect() => '
        '_disconnect(stopBackgroundService: true);',
      ),
    );
  });
}
