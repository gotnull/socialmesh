// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:usb_serial/usb_serial.dart';

import '../../core/logging.dart';
import '../../core/transport.dart';
import '../../utils/text_sanitizer.dart';

const _settingsChannel = MethodChannel('com.socialmesh/settings');

/// Conditional-import factory entrypoint. Native builds resolve this
/// symbol; the web build resolves the stub in `usb_transport_stub.dart`.
/// Always called via `usb_transport_factory.dart` so the call site stays
/// platform-neutral.
DeviceTransport createUsbTransport() => UsbTransport();

/// Lists attached serial devices, then refreshes on USB attach and detach.
Stream<List<DeviceInfo>> watchUsbDevices() => Stream<void>.multi((events) {
  final subscription = UsbSerial.usbEventStream?.listen(
    (_) => events.add(null),
    onError: events.addError,
  );
  events.onCancel = subscription?.cancel;
  events.add(null);
}).asyncMap((_) => _listSerialDevices());

String _usbId(UsbDevice device) =>
    '${device.vid}:${device.pid}:${device.deviceId}';

Future<List<DeviceInfo>> _listSerialDevices() async {
  final supportedIds = await _settingsChannel.invokeListMethod<int>(
    'getUsbSerialDeviceIds',
  );
  final devices = await UsbSerial.listDevices();
  return [
    for (final device in devices)
      if (supportedIds?.contains(device.deviceId) ?? false)
        DeviceInfo(
          id: _usbId(device),
          name: sanitizeExternalText(device.productName ?? '').trim(),
          type: TransportType.usb,
          address: device.deviceName,
        ),
  ];
}

/// USB Serial implementation of DeviceTransport
class UsbTransport implements DeviceTransport {
  final StreamController<DeviceConnectionState> _stateController;
  final StreamController<List<int>> _dataController;

  UsbPort? _port;
  StreamSubscription<Uint8List>? _portSubscription;
  StreamSubscription<UsbEvent>? _usbSubscription;
  int _connectionGeneration = 0;

  DeviceConnectionState _state = DeviceConnectionState.disconnected;

  UsbTransport()
    : _stateController = StreamController<DeviceConnectionState>.broadcast(),
      _dataController = StreamController<List<int>>.broadcast();

  @override
  TransportType get type => TransportType.usb;

  @override
  bool get requiresFraming => true; // USB Serial requires packet framing

  @override
  bool get requiresWakeSequence => true; // Serial UART needs the 0xC3 wake preamble

  @override
  TransportReconnectMode get reconnectMode => TransportReconnectMode.scanBased;

  @override
  DeviceConnectionState get state => _state;

  @override
  Stream<DeviceConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<List<int>> get dataStream => _dataController.stream;

  @override
  bool get isConnected => _state == DeviceConnectionState.connected;

  @override
  String? get bleModelNumber => null; // Not available for USB transport

  @override
  String? get bleManufacturerName => null; // Not available for USB transport

  void _updateState(DeviceConnectionState newState) {
    if (_state != newState) {
      _state = newState;
      if (!_stateController.isClosed) _stateController.add(newState);
      AppLogging.debug('USB state changed to: $newState');
    }
  }

  @override
  Stream<DeviceInfo> scan({Duration? timeout, bool scanAll = false}) async* {
    AppLogging.debug('Scanning for USB devices...');

    try {
      yield* Stream.fromIterable(await _listSerialDevices());
    } catch (e) {
      AppLogging.debug('USB scan error: $e');
    }
  }

  @override
  Future<void> connect(DeviceInfo device) async {
    if (_state == DeviceConnectionState.connected ||
        _state == DeviceConnectionState.connecting ||
        _state == DeviceConnectionState.disconnecting) {
      AppLogging.debug('USB connection already active or changing state');
      return;
    }

    final generation = ++_connectionGeneration;
    _updateState(DeviceConnectionState.connecting);

    try {
      AppLogging.debug('Connecting to ${device.name}...');

      // Find the device
      final devices = await UsbSerial.listDevices();
      if (generation != _connectionGeneration) {
        throw StateError('USB device disconnected during connection');
      }
      final selected = devices.firstWhere(
        (candidate) => _usbId(candidate) == device.id,
        orElse: () =>
            throw StateError('USB device disconnected during connection'),
      );
      _usbSubscription = UsbSerial.usbEventStream?.listen(
        (event) {
          if (event.event == UsbEvent.ACTION_USB_DETACHED &&
              event.device?.deviceName == selected.deviceName) {
            AppLogging.debug('USB device detached');
            unawaited(disconnect());
          }
        },
        onError: (Object error) => AppLogging.debug('USB event error: $error'),
      );

      final port = await selected.create();
      if (generation != _connectionGeneration) {
        await port?.close();
        throw StateError('USB device disconnected during connection');
      }
      if (port == null) {
        throw Exception('Failed to create USB port');
      }
      _port = port;

      // Open port with standard settings
      final opened = await port.open();
      if (!opened) {
        throw Exception('Failed to open USB port');
      }

      // Configure port for Meshtastic (115200 baud, 8N1)
      await port.setDTR(true);
      await port.setRTS(true);
      await port.setPortParameters(
        115200,
        UsbPort.DATABITS_8,
        UsbPort.STOPBITS_1,
        UsbPort.PARITY_NONE,
      );
      if (generation != _connectionGeneration) {
        throw StateError('USB device disconnected during connection');
      }

      // Listen to data
      _portSubscription = port.inputStream?.listen(
        (data) {
          if (data.isNotEmpty) {
            AppLogging.debug('USB received ${data.length} bytes');
            _dataController.add(data.toList());
          }
        },
        onError: (error) {
          AppLogging.debug('Port error: $error');
          unawaited(disconnect());
        },
        onDone: () {
          AppLogging.debug('Port closed');
          unawaited(disconnect());
        },
      );

      _updateState(DeviceConnectionState.connected);
      AppLogging.debug('Connected successfully');
    } catch (e) {
      AppLogging.debug('Connection error: $e');
      if (generation == _connectionGeneration) {
        await _closePort();
        if (generation == _connectionGeneration) {
          _updateState(DeviceConnectionState.error);
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    if (_state == DeviceConnectionState.disconnected ||
        _state == DeviceConnectionState.disconnecting) {
      return;
    }

    _connectionGeneration++;
    _updateState(DeviceConnectionState.disconnecting);
    await _closePort();
    _updateState(DeviceConnectionState.disconnected);
    AppLogging.debug('Disconnected');
  }

  Future<void> _closePort() async {
    final usbSubscription = _usbSubscription;
    final portSubscription = _portSubscription;
    final port = _port;
    _usbSubscription = null;
    _portSubscription = null;
    _port = null;

    try {
      await Future.wait([
        if (usbSubscription != null) usbSubscription.cancel(),
        if (portSubscription != null) portSubscription.cancel(),
      ]);
    } catch (e) {
      AppLogging.debug('USB subscription cleanup error: $e');
    }
    try {
      await port?.close();
    } catch (e) {
      AppLogging.debug('USB port cleanup error: $e');
    }
  }

  @override
  Future<void> send(List<int> data) async {
    if (_state != DeviceConnectionState.connected) {
      throw Exception('Not connected');
    }

    if (_port == null) {
      throw Exception('Port not available');
    }

    try {
      AppLogging.debug('USB sending ${data.length} bytes');
      await _port!.write(Uint8List.fromList(data));
      AppLogging.debug('USB sent successfully');
    } catch (e) {
      AppLogging.debug('Send error: $e');
      rethrow;
    }
  }

  @override
  Future<void> refreshNotifications() async {
    // No-op for USB. BLE-only concept.
  }

  @override
  Future<void> pollOnce() async {
    // USB serial uses continuous stream, no polling needed
  }

  @override
  Future<void> enableNotifications() async {
    // USB doesn't use BLE notifications
  }

  @override
  Future<int?> readRssi() async {
    // USB doesn't support RSSI
    return null;
  }

  @override
  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _dataController.close();
  }
}
