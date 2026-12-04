// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/services/transport/usb_transport.dart';
import 'package:usb_serial/usb_serial.dart';

const _settings = MethodChannel('com.socialmesh/settings');
const _serial = MethodChannel('usb_serial');
const _usbEvents = EventChannel('usb_serial/usb_events');
const _port = MethodChannel('usb_serial/test_port');
const _portEvents = EventChannel('usb_serial/test_port/stream');
const _radio = {
  'deviceName': '/dev/bus/usb/001/004',
  'vid': 0x303a,
  'pid': 0x1001,
  'productName': 'USB radio\u0000',
  'deviceId': 4,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MockStreamHandlerEventSink events;
  late List<Map<String, Object>> devices;
  late List<int> serialDeviceIds;
  late List<String> portCalls;
  late bool portOpens;

  setUp(() {
    devices = [_radio];
    serialDeviceIds = [4];
    portCalls = [];
    portOpens = true;
    messenger.setMockMethodCallHandler(_settings, (call) async {
      expect(call.method, 'getUsbSerialDeviceIds');
      return serialDeviceIds;
    });
    messenger.setMockMethodCallHandler(_serial, (call) async {
      if (call.method == 'listDevices') return devices;
      expect(call.method, 'create');
      expect(call.arguments['deviceId'], 4);
      return _port.name;
    });
    messenger.setMockMethodCallHandler(_port, (call) async {
      portCalls.add(call.method);
      return call.method != 'open' || portOpens;
    });
    messenger.setMockStreamHandler(
      _usbEvents,
      MockStreamHandler.inline(onListen: (_, sink) => events = sink),
    );
    messenger.setMockStreamHandler(
      _portEvents,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    for (final channel in [_settings, _serial, _port]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    messenger.setMockStreamHandler(_usbEvents, null);
    messenger.setMockStreamHandler(_portEvents, null);
  });

  test('lists only serial ports and refreshes on attach and detach', () async {
    devices = [
      {..._radio, 'deviceId': 7, 'productName': 'USB keyboard'},
      _radio,
    ];
    final snapshots = StreamIterator(watchUsbDevices());
    addTearDown(snapshots.cancel);

    expect(await snapshots.moveNext(), isTrue);
    final device = snapshots.current.single;
    expect(device.name, 'USB radio');
    expect(device.type, TransportType.usb);
    expect(device.serviceUuids, isEmpty);

    devices.remove(_radio);
    serialDeviceIds = [];
    events.success({..._radio, 'event': UsbEvent.ACTION_USB_DETACHED});
    expect(await snapshots.moveNext(), isTrue);
    expect(snapshots.current, isEmpty);

    final reattached = {..._radio, 'deviceId': 9};
    devices.add(reattached);
    serialDeviceIds = [9];
    events.success({...reattached, 'event': UsbEvent.ACTION_USB_ATTACHED});
    expect(await snapshots.moveNext(), isTrue);
    expect(snapshots.current.single, isNot(device));
  });

  test('closes the connected port when that device detaches', () async {
    final transport = UsbTransport();
    addTearDown(transport.dispose);
    await transport.connect(await transport.scan().single);
    expect(transport.isConnected, isTrue);
    expect(transport.requiresFraming, isTrue);

    final disconnected = transport.stateStream.firstWhere(
      (state) => state == DeviceConnectionState.disconnected,
    );
    events.success({..._radio, 'event': UsbEvent.ACTION_USB_DETACHED});
    await disconnected;
    expect(portCalls, containsAllInOrder(['open', 'close']));
    expect(transport.isConnected, isFalse);
  });

  test('closes the allocated port when opening fails', () async {
    final transport = UsbTransport();
    addTearDown(transport.dispose);
    portOpens = false;

    await expectLater(
      transport.connect(await transport.scan().single),
      throwsException,
    );
    expect(transport.state, DeviceConnectionState.error);
    expect(portCalls, ['open', 'close']);
  });
}
