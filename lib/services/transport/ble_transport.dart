// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../../core/ble_system_devices.dart';
import '../../core/constants.dart';
import '../../core/logging.dart';
import '../../core/meshcore_constants.dart';
import '../../core/transport.dart';
import '../../generated/meshtastic/mesh.pb.dart' as pb;
import '../../utils/text_sanitizer.dart';
import '../storage/storage_service.dart';
import 'background_ble_service.dart';

/// Exception thrown when Meshtastic BLE service is not found on a device.
///
/// This typically occurs when connecting to a device that runs a different
/// protocol (e.g., MeshCore) or is not a mesh radio at all.
class MeshtasticServiceNotFoundException implements Exception {
  final String message;
  const MeshtasticServiceNotFoundException(this.message);

  @override
  String toString() => 'MeshtasticServiceNotFoundException: $message';
}

/// BLE implementation of DeviceTransport
class BleTransport implements DeviceTransport, ReceiveDiagnosticsSupport {
  final StreamController<DeviceConnectionState> _stateController;
  final StreamController<List<int>> _dataController;
  final StreamController<pb.LogRecord> _deviceLogController;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _txCharacteristic;
  BluetoothCharacteristic? _rxCharacteristic;
  BluetoothCharacteristic? _fromNumCharacteristic;
  BluetoothCharacteristic? _logRadioCharacteristic;

  /// Present only on firmware that can speak through the node's buzzer.
  /// Absent everywhere else, so nothing may treat it as required.
  BluetoothCharacteristic? _speechCharacteristic;
  StreamSubscription? _deviceStateSubscription;
  StreamSubscription? _characteristicSubscription;
  StreamSubscription? _fromNumSubscription;
  StreamSubscription? _logRadioSubscription;
  Timer? _pollingTimer;

  DeviceConnectionState _state = DeviceConnectionState.disconnected;

  /// Timestamp of the last fromNum notification received.
  /// Used by the protocol-layer health check to detect a stalled
  /// notification path (iOS/Android can silently drop BLE subscriptions
  /// while the GATT connection remains alive).
  DateTime? _lastNotificationAt;

  /// When the last fromNum notification was received, or `null` if none
  /// has been received in this session.
  @override
  DateTime? get lastNotificationAt => _lastNotificationAt;

  /// Diagnostic counter: number of fromNum notification events delivered
  /// by the BLE stack since this transport was created.
  int _fromNumNotificationCount = 0;
  @override
  int get fromNumNotificationCount => _fromNumNotificationCount;

  /// Diagnostic counter: number of non-empty `fromRadio` reads observed
  /// since this transport was created. One fromNum notification can yield
  /// multiple reads as the drain-loop consumes the queue.
  int _rxBytesReadCount = 0;
  @override
  int get rxBytesReadCount => _rxBytesReadCount;

  /// Diagnostic counter: number of `fromRadio` read failures since this
  /// transport was created. Authentication errors are counted but also
  /// trigger an `error` state transition.
  int _rxReadFailureCount = 0;
  @override
  int get rxReadFailureCount => _rxReadFailureCount;

  /// Diagnostic counter: number of accepted `refreshNotifications()`
  /// invocations since this transport was created. Calls that bail out
  /// on `_refreshInFlight` do not increment this counter.
  int _refreshNotificationsCount = 0;
  @override
  int get refreshNotificationsCount => _refreshNotificationsCount;

  /// Diagnostic counter: number of `refreshNotifications()` failures
  /// since this transport was created. A failure preserves the existing
  /// subscription (`setNotifyValue` failure) or transitions to
  /// `disconnected` (post-cancel listener-install failure); either way
  /// it never silently leaves the transport in a "connected, no
  /// subscription" state.
  int _refreshNotificationsFailureCount = 0;
  @override
  int get refreshNotificationsFailureCount => _refreshNotificationsFailureCount;

  // Window of fromRadio read timings since the last takeReadStats().
  TransportReadStats _readStats = TransportReadStats.empty;

  @override
  TransportReadStats takeReadStats() {
    final window = _readStats;
    _readStats = TransportReadStats.empty;
    return window;
  }

  // Every fromRadio read passes through here so the handshake stats can
  // state how many round trips each frame cost and how long each took.
  Future<List<int>> _readFromRadio({required bool viaPoll}) async {
    final stopwatch = Stopwatch()..start();
    final data = await _rxCharacteristic!.read();
    stopwatch.stop();
    _readStats = _readStats.recordRead(
      byteCount: data.length,
      latencyMs: stopwatch.elapsedMilliseconds,
      viaPoll: viaPoll,
    );
    return data;
  }

  /// Reads fromRadio through [read] until the radio returns an empty
  /// payload, handing every non-empty frame to [onFrame] in order, and
  /// returns the number of frames delivered.
  ///
  /// The firmware produces config and NodeDB frames one per read, on
  /// demand, and does not raise a fromNum notification for them. A
  /// caller that reads once and then waits therefore pays its whole wait
  /// interval for every frame of the handshake. Every read path drains
  /// through this loop so the wait is only ever paid between bursts.
  /// A read failure propagates to the caller after the frames already
  /// read have been delivered.
  @visibleForTesting
  static Future<int> drainUntilEmpty(
    Future<List<int>> Function() read,
    void Function(List<int> frame) onFrame,
  ) async {
    var frames = 0;
    while (true) {
      final data = await read();
      if (data.isEmpty) return frames;
      frames++;
      onFrame(data);
    }
  }

  // Shared drain for the notification, refresh and poll read paths. Counts
  // and publishes each frame; the caller owns the failure counter and the
  // authentication-error policy for its path.
  Future<int> _drainFromRadio({required bool viaPoll}) {
    return drainUntilEmpty(() => _readFromRadio(viaPoll: viaPoll), (data) {
      _rxBytesReadCount++;
      AppLogging.ble(
        'BLE_RX_RAW len=${data.length} ts=${DateTime.now().toIso8601String()}',
      );
      _dataController.add(data);
    });
  }

  /// Concurrency guard for `refreshNotifications()`. Prevents two
  /// concurrent refresh attempts from racing into a double-`listen()`
  /// on the fromNum characteristic.
  bool _refreshInFlight = false;

  /// Concurrency guard for `_adoptOsLevelReconnect()`. Prevents two
  /// OS-level `connected` events from racing into a double bring-up.
  bool _osReconnectAdoptInFlight = false;

  /// When the current session reached `connected`, for teardown uptime.
  DateTime? _connectedAt;

  /// Pending app-side initiator tag for the next `disconnect()` call.
  String? _pendingDisconnectCause;

  BleDisconnectDetail? _lastDisconnectDetail;
  @override
  BleDisconnectDetail? get lastDisconnectDetail => _lastDisconnectDetail;

  /// True once the current teardown has been recorded. Reset on the
  /// next connected transition so exactly one origin site (the first
  /// observer) records each teardown - an app `disconnect()` running
  /// as cleanup after an OS-initiated drop must not relabel it.
  /// [_lastDisconnectDetail] itself deliberately survives reconnects:
  /// a bug report filed after recovery should still say what ended the
  /// previous session.
  bool _teardownRecorded = false;

  @override
  void noteDisconnectCause(String cause) {
    _pendingDisconnectCause = cause;
  }

  /// Records one teardown snapshot and emits its `BLE_DISCONNECT` line.
  void _recordDisconnect(
    String origin, {
    int? platformCode,
    String? platformDescription,
    String? appCause,
  }) {
    if (_teardownRecorded) return;
    _teardownRecorded = true;
    final now = DateTime.now();
    final connectedAt = _connectedAt;
    final lastNotif = _lastNotificationAt;
    final detail = BleDisconnectDetail(
      origin: origin,
      at: now,
      platformCode: platformCode,
      platformDescription: platformDescription,
      uptime: connectedAt != null ? now.difference(connectedAt) : null,
      lastNotificationAge: lastNotif != null ? now.difference(lastNotif) : null,
      appCause: appCause,
    );
    _lastDisconnectDetail = detail;
    AppLogging.ble('BLE_DISCONNECT ${detail.toLogPayload()}');
  }

  /// Name of the currently-connected device, used for the foreground
  /// service notification and logging.
  String _connectedDeviceName = '';

  // Meshtastic BLE service and characteristic UUIDs (from official docs)
  // https://meshtastic.org/docs/development/device/client-api/
  static const String _serviceUuid = MeshtasticBleUuids.serviceUuid;
  static const String _toRadioUuid = 'f75c76d2-129e-4dad-a1dd-7866124401e7';
  static const String _fromRadioUuid =
      '2c55e69e-4993-11ed-b878-0242ac120002'; // lint-allow: hardcoded-string
  static const String _fromNumUuid = 'ed9da18c-a800-4f66-a670-aa7547e34453';
  // LogRadio characteristic - streams LogRecord protobufs from device firmware
  /// Conditioned 8-bit PCM for the node's buzzer. Not part of stock
  /// Meshtastic: only firmware built to speak exposes it.
  static const String _speechUuid = '7b1e8a40-2c9f-4d3b-9f27-6c1a5b0e3d11';

  static const String _logRadioUuid =
      '5a3d6e49-06e6-4423-9944-e9de8cdf9547'; // lint-allow: hardcoded-string

  // Device Information Service UUIDs (standard BLE)
  static const String _deviceInfoServiceUuid =
      '180a'; // lint-allow: hardcoded-string
  static const String _modelNumberUuid = '2a24'; // lint-allow: hardcoded-string
  static const String _manufacturerNameUuid =
      '2a29'; // lint-allow: hardcoded-string

  // Cached device info from Device Information Service
  String? _bleModelNumber;
  String? _bleManufacturerName;

  // Last error captured during connect() - kept so that the
  // transport-state-listener path in DeviceConnectionNotifier can route
  // BLE-layer pairing failures (apple-code 14, "Peer removed pairing
  // information") through handlePairingInvalidation instead of
  // downgrading them to a generic unexpectedDisconnect. The connect
  // exception travels through the scanner's catch, but the listener
  // path runs in parallel with no error context. Cleared at the start
  // of every connect() and on successful link-up so a stale error
  // cannot poison a later session.
  Object? _lastDisconnectError;

  /// Get the BLE model number read from Device Information Service
  @override
  String? get bleModelNumber => _bleModelNumber;

  /// Get the BLE manufacturer name read from Device Information Service
  @override
  String? get bleManufacturerName => _bleManufacturerName;

  /// Last error captured during connect(); null when there is no
  /// outstanding error. Consumers must inspect this via
  /// `isPairingInvalidationError` only at the moment a disconnect is
  /// observed. Cleared on connect-start and on successful link-up.
  Object? get lastDisconnectError => _lastDisconnectError;

  /// Clear the captured connect error. Called by
  /// DeviceConnectionNotifier after the error is consumed (routed to
  /// pairing invalidation or otherwise handled) so a follow-up reconnect
  /// does not see a stale value.
  void clearLastDisconnectError() {
    _lastDisconnectError = null;
  }

  BleTransport()
    : _stateController = StreamController<DeviceConnectionState>.broadcast(),
      _dataController = StreamController<List<int>>.broadcast(),
      _deviceLogController = StreamController<pb.LogRecord>.broadcast();

  @override
  TransportType get type => TransportType.ble;

  /// Stream of device firmware log records (from LogRadio BLE characteristic)
  Stream<pb.LogRecord> get deviceLogStream => _deviceLogController.stream;

  @override
  bool get requiresFraming => false; // BLE uses raw protobufs, no framing

  @override
  bool get requiresWakeSequence => false;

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

  void _updateState(DeviceConnectionState newState) {
    if (_state != newState) {
      _state = newState;
      _stateController.add(newState);
      AppLogging.ble('BLE state changed to: $newState');

      // Start the Android foreground service when BLE connects so the OS
      // keeps the Dart isolate (and therefore the BLE link) alive.
      // Also clear any captured connect-error: a successful link means
      // any prior pairing-invalidation no longer applies.
      if (newState == DeviceConnectionState.connected) {
        _lastDisconnectError = null;
        _startBackgroundService();
      }
    }
  }

  /// Whether `startScan` should refuse to run while the system Location
  /// switch is off. Android up to 11 (API 30) returns no BLE scan results
  /// with Location off, so the plugin's check turns a silent empty scan
  /// into an error the scanner can explain. From Android 12 (API 31) the
  /// manifest declares BLUETOOTH_SCAN with `neverForLocation`, scanning
  /// works with Location off, and the check would block it for nothing.
  /// An unknown SDK level keeps the check (iOS ignores the option).
  @visibleForTesting
  static bool scanRequiresLocationServices(int? androidSdkInt) =>
      androidSdkInt == null || androidSdkInt < 31;

  /// Display name for a scan result: the name in the current
  /// advertisement, or the platform name when the advertisement carries
  /// none. iOS keeps a peripheral's name from earlier sightings, so after
  /// a radio is re-flashed the platform name can still be the old
  /// firmware's (a Meshtastic radio listed under its MeshCore name).
  /// Empty when neither is known.
  static String scanResultName(ScanResult result) => preferAdvertisedName(
    advertisedName: result.advertisementData.advName,
    platformName: result.device.platformName,
  );

  @visibleForTesting
  static String preferAdvertisedName({
    required String advertisedName,
    required String platformName,
  }) => advertisedName.isNotEmpty ? advertisedName : platformName;

  /// The first settled adapter state (`on` or `off`) from [states], or
  /// `unknown` if none arrives within [timeout]. Straight after launch
  /// the adapter reports `unknown` until the platform delivers its real
  /// state, so reading the stream's first value then misreads a working
  /// adapter as unavailable.
  static Future<BluetoothAdapterState> settledAdapterState(
    Stream<BluetoothAdapterState> states, {
    Duration timeout = const Duration(seconds: 3),
  }) {
    return states
        .where(
          (s) =>
              s == BluetoothAdapterState.on || s == BluetoothAdapterState.off,
        )
        .first
        .timeout(timeout, onTimeout: () => BluetoothAdapterState.unknown);
  }

  static Future<int?> _androidSdkInt() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    } catch (e) {
      AppLogging.ble('BLE_TRANSPORT: Android SDK level unavailable: $e');
      return null;
    }
  }

  /// Maps an Android scan refusal onto the typed [BleScanFailure] the UI
  /// layer can localise and pace retries from. Returns null for anything
  /// else (adapter-off and every iOS error keep their existing handling).
  ///
  /// Android `ScanCallback` codes:
  ///  - 2 SCAN_FAILED_APPLICATION_REGISTRATION_FAILED
  ///  - 3 SCAN_FAILED_INTERNAL_ERROR
  ///  - 5 SCAN_FAILED_OUT_OF_HARDWARE_RESOURCES
  ///    → the Bluetooth stack itself is wedged; app-side retries do not
  ///      help and each one burns a slot in the OS scan-start throttle
  ///      (5 starts per 30 s), so these are surfaced without retrying.
  ///  - 6 SCAN_FAILED_SCANNING_TOO_FREQUENTLY
  ///    → throttled; a backed-off retry succeeds on its own.
  ///
  /// The Android plugin refuses `startScan` preconditions with a bare
  /// [PlatformException] (code `startScan`, no numeric code) before the
  /// OS scanner is touched: system Location switched off, or a scan
  /// permission not granted. Those map to `locationServicesOff` and
  /// `permissionDenied`.
  static BleScanFailure? classifyAndroidScanFailure(Object error) {
    if (error is PlatformException) {
      if (error.code != 'startScan') return null;
      final message = error.message ?? '';
      if (message.startsWith('Location services are required')) {
        return const BleScanFailure(
          kind: BleScanFailureKind.locationServicesOff,
        );
      }
      if (message.startsWith('Permission ') &&
          message.endsWith('required to scan devices')) {
        return const BleScanFailure(kind: BleScanFailureKind.permissionDenied);
      }
      return null;
    }
    if (error is! FlutterBluePlusException) return null;
    if (error.platform != ErrorPlatform.android) return null;
    // Scan-level failures only: connect-path exceptions reuse the same
    // numeric range with different meanings (e.g. android-code 5 is
    // GATT_INSUFFICIENT_AUTHENTICATION on connect but
    // OUT_OF_HARDWARE_RESOURCES on scan).
    if (error.function != 'scan' && error.function != 'startScan') {
      return null;
    }
    switch (error.code) {
      case 2:
      case 3:
      case 5:
        return BleScanFailure(
          kind: BleScanFailureKind.stackFailure,
          platformCode: error.code!,
        );
      case 6:
        return BleScanFailure(
          kind: BleScanFailureKind.throttled,
          platformCode: error.code!,
        );
      default:
        return null;
    }
  }

  @override
  Stream<DeviceInfo> scan({Duration? timeout, bool scanAll = false}) {
    AppLogging.ble('BLE_TRANSPORT: scan() called (scanAll: $scanAll)');

    // Use a StreamController so we can properly cancel the scan
    // The old await for approach didn't exit when stopScan() was called,
    // causing race conditions where multiple scans interfered with each other
    final controller = StreamController<DeviceInfo>();
    StreamSubscription<List<ScanResult>>? scanSubscription;
    Timer? timeoutTimer;
    int deviceCount = 0;
    bool scanStarted = false;

    // Start the scan asynchronously
    () async {
      try {
        // Check if Bluetooth is supported
        AppLogging.ble('BLE_TRANSPORT: Checking if BT is supported...');
        if (!await FlutterBluePlus.isSupported) {
          AppLogging.ble('BLE_TRANSPORT: Bluetooth not supported');
          controller.addError(
            Exception('Bluetooth is not supported on this device'),
          );
          return;
        }
        AppLogging.ble('BLE_TRANSPORT: BT is supported');

        // Wait for Bluetooth adapter to be ready (up to 3 seconds)
        AppLogging.ble('BLE_TRANSPORT: Checking adapter state...');
        final adapterState = await settledAdapterState(
          FlutterBluePlus.adapterState,
        );

        AppLogging.ble('BLE_TRANSPORT: Adapter state = $adapterState');

        if (adapterState == BluetoothAdapterState.off) {
          AppLogging.ble('BLE_TRANSPORT: Bluetooth is turned off');
          controller.addError(
            Exception('Please turn on Bluetooth to scan for devices'),
          );
          return;
        }

        if (adapterState == BluetoothAdapterState.unknown) {
          AppLogging.ble(
            'BLE_TRANSPORT: Bluetooth state unknown, attempting scan anyway...',
          );
        }

        final scanDuration = timeout ?? const Duration(seconds: 10);
        AppLogging.ble(
          'BLE_TRANSPORT: Scan duration = ${scanDuration.inSeconds}s',
        );

        // Stop any existing scan first
        AppLogging.ble('BLE_TRANSPORT: Stopping any existing scan...');
        try {
          await FlutterBluePlus.stopScan();
        } catch (e) {
          AppLogging.ble('BLE_TRANSPORT: stopScan error (ignored): $e');
        }

        // Small delay to let BLE subsystem settle
        AppLogging.ble('BLE_TRANSPORT: Waiting 300ms for BLE to settle...');
        await Future.delayed(const Duration(milliseconds: 300));

        // Check if controller was closed while waiting
        if (controller.isClosed) {
          AppLogging.ble('BLE_TRANSPORT: Controller closed during setup');
          return;
        }

        final checkLocationServices = scanRequiresLocationServices(
          await _androidSdkInt(),
        );

        // Try to start scan with retry for transient states
        int retryCount = 0;
        const maxRetries = 3;
        AppLogging.ble(
          'BLE_TRANSPORT: Starting scan (max $maxRetries retries)...',
        );

        while (retryCount < maxRetries) {
          try {
            // MESHCORE_ENABLED gates whether MeshCore radios appear
            // alongside Meshtastic in the default (non "show all") list.
            final meshCoreEnabled = AppFeatureFlags.isMeshCoreEnabled;
            final defaultServiceFilters = <String>[
              _serviceUuid,
              if (meshCoreEnabled) MeshCoreBleUuids.serviceUuid,
            ];
            final serviceFilters = scanAll ? <String>[] : defaultServiceFilters;
            AppLogging.ble(
              'BLE_TRANSPORT: Calling FlutterBluePlus.startScan() '
              '(attempt ${retryCount + 1}, scanAll=$scanAll, '
              'meshCoreEnabled=$meshCoreEnabled, '
              'checkLocationServices=$checkLocationServices, '
              'serviceFilters=${serviceFilters.isEmpty ? "NONE" : serviceFilters})...',
            );
            await FlutterBluePlus.startScan(
              timeout: scanDuration,
              withServices: scanAll
                  ? const <Guid>[]
                  : defaultServiceFilters.map(Guid.new).toList(),
              androidCheckLocationServices: checkLocationServices,
            );
            AppLogging.ble('BLE_TRANSPORT: startScan() completed successfully');
            scanStarted = true;
            break; // Success, exit retry loop
          } catch (e) {
            retryCount++;
            final errorStr = e.toString();
            AppLogging.ble('BLE_TRANSPORT: startScan() error: $errorStr');

            // Android scanner-service rejection (registration failed,
            // internal error, out of resources, throttled). Do NOT
            // retry here: a wedged stack does not recover between
            // immediate retries, and every startScan attempt counts
            // toward the OS scan-start throttle. The scanner surface
            // paces retries with backoff and shows recovery guidance.
            final scanFailure = classifyAndroidScanFailure(e);
            if (scanFailure != null) {
              AppLogging.ble(
                'BLE_TRANSPORT: Android scan failure '
                'kind=${scanFailure.kind.name} '
                'code=${scanFailure.platformCode} - not retrying',
              );
              controller.addError(scanFailure);
              return;
            }

            // iOS Core Bluetooth surfaces a few distinct state codes
            // through the same `bluetooth must be turned on` umbrella
            // exception. They mean very different things to the user.
            //
            //  - CBManagerStateUnauthorized: app does NOT have BT
            //    permission. Retry will not help; user must grant it
            //    in iOS Settings -> SocialMesh -> Bluetooth.
            //  - CBManagerStatePoweredOff: the user really did turn
            //    BT off in Settings -> Bluetooth.
            //  - CBManagerStateUnknown / generic "must be turned on"
            //    without a specific subcode: transient init window
            //    after a process resume; retry is the correct fix.
            //
            // Detecting the unauthorized case lets us emit a precise
            // recovery message instead of the misleading "ensure
            // Bluetooth is enabled" copy.
            final isUnauthorized = errorStr.contains(
              'CBManagerStateUnauthorized',
            );
            final isPoweredOff = errorStr.contains('CBManagerStatePoweredOff');

            if (isUnauthorized) {
              AppLogging.ble(
                'BLE_TRANSPORT: BLE permission denied '
                '(CBManagerStateUnauthorized) - retries will not help',
              );
              controller.addError(
                Exception(
                  'Bluetooth permission denied. Enable it in Settings > SocialMesh > Bluetooth.', // lint-allow: hardcoded-string
                ),
              );
              return;
            }

            if (isPoweredOff) {
              AppLogging.ble(
                'BLE_TRANSPORT: BLE powered off '
                '(CBManagerStatePoweredOff) - retries will not help',
              );
              controller.addError(
                Exception(
                  'Bluetooth is turned off. Turn it on in Settings > Bluetooth.', // lint-allow: hardcoded-string
                ),
              );
              return;
            }

            // Handle transient Bluetooth states
            if (errorStr.contains('CBManagerStateUnknown') ||
                errorStr.contains('bluetooth must be turned on') ||
                errorStr.contains('Bluetooth adapter is not available')) {
              if (retryCount < maxRetries) {
                AppLogging.ble(
                  'BLE_TRANSPORT: Bluetooth not ready (attempt $retryCount/$maxRetries), retrying...',
                );
                await Future.delayed(Duration(milliseconds: 500 * retryCount));
                continue;
              }
              // All retries exhausted
              controller.addError(
                Exception(
                  'Bluetooth is not ready. Please ensure Bluetooth is enabled and try again.', // lint-allow: hardcoded-string
                ),
              );
              return;
            }
            controller.addError(e);
            return;
          }
        }

        // Set up timeout timer
        timeoutTimer = Timer(
          scanDuration + const Duration(milliseconds: 500),
          () {
            AppLogging.ble('BLE_TRANSPORT: Scan timeout timer fired');
            _finishScan(
              controller,
              scanSubscription,
              timeoutTimer,
              deviceCount,
              scanStarted,
            );
          },
        );

        // Subscribe to scan results
        AppLogging.ble('BLE_TRANSPORT: Listening to scanResults stream...');
        scanSubscription = FlutterBluePlus.scanResults.listen(
          (results) {
            if (controller.isClosed) return;

            AppLogging.ble(
              'BLE_TRANSPORT: scanResults batch received, ${results.length} items',
            );
            for (final r in results) {
              deviceCount++;
              // Extract advertisement data
              final serviceUuids = r.advertisementData.serviceUuids
                  .map((guid) => guid.toString().toLowerCase())
                  .toList();
              final manufacturerData = r.advertisementData.manufacturerData.map(
                (key, value) => MapEntry(key, value.toList()),
              );
              AppLogging.ble(
                'BLE_TRANSPORT: Found device #$deviceCount: ${r.device.remoteId} '
                '(${r.device.platformName}) services: $serviceUuids',
              );
              final name = scanResultName(r);
              controller.add(
                DeviceInfo(
                  id: r.device.remoteId.toString(),
                  name: name.isNotEmpty ? name : 'Unknown Device',
                  type: TransportType.ble,
                  address: r.device.remoteId.toString(),
                  rssi: r.rssi,
                  serviceUuids: serviceUuids,
                  manufacturerData: manufacturerData,
                ),
              );
            }
          },
          onError: (e) {
            AppLogging.ble('BLE_TRANSPORT: scanResults error: $e');
            if (!controller.isClosed) {
              // Android delivers scanner-service failures through the
              // results stream (onScanFailed) as well as from
              // startScan itself - classify both paths identically.
              controller.addError(classifyAndroidScanFailure(e) ?? e);
            }
          },
          onDone: () {
            AppLogging.ble('BLE_TRANSPORT: scanResults stream done');
            _finishScan(
              controller,
              scanSubscription,
              timeoutTimer,
              deviceCount,
              scanStarted,
            );
          },
        );
      } catch (e) {
        AppLogging.ble('BLE_TRANSPORT: BLE scan error: $e');
        if (!controller.isClosed) {
          controller.addError(e);
          controller.close();
        }
      }
    }();

    // Handle cancellation when the stream subscription is cancelled
    controller.onCancel = () async {
      AppLogging.ble('BLE_TRANSPORT: Scan stream cancelled');
      await _finishScan(
        controller,
        scanSubscription,
        timeoutTimer,
        deviceCount,
        scanStarted,
      );
    };

    return controller.stream;
  }

  Future<void> _finishScan(
    StreamController<DeviceInfo> controller,
    StreamSubscription<List<ScanResult>>? scanSubscription,
    Timer? timeoutTimer,
    int deviceCount,
    bool scanStarted,
  ) async {
    if (controller.isClosed) return;

    AppLogging.ble(
      'BLE_TRANSPORT: Finishing scan, found $deviceCount devices total',
    );

    timeoutTimer?.cancel();
    await scanSubscription?.cancel();

    if (scanStarted) {
      AppLogging.ble('BLE_TRANSPORT: Stopping hardware scan...');
      try {
        await FlutterBluePlus.stopScan();
      } catch (e) {
        AppLogging.ble('BLE_TRANSPORT: stopScan error (ignored): $e');
      }
      AppLogging.ble('BLE_TRANSPORT: Scan stopped');
    }

    if (!controller.isClosed) {
      await controller.close();
    }
  }

  @override
  Future<void> connect(DeviceInfo device) async {
    // Force cleanup any stale state before connecting
    // This fixes issues where PIN cancellation leaves BLE in a weird state
    if (_state == DeviceConnectionState.connecting) {
      AppLogging.ble('Already connecting - forcing cleanup first');
      await _disconnect(stopBackgroundService: false);
      await Future.delayed(const Duration(milliseconds: 300));
    } else if (_state == DeviceConnectionState.connected) {
      AppLogging.ble('Already connected');
      return;
    } else if (_state == DeviceConnectionState.error) {
      AppLogging.ble('Was in error state - cleaning up first');
      await _disconnect(stopBackgroundService: false);
      await Future.delayed(const Duration(milliseconds: 300));
    }

    _updateState(DeviceConnectionState.connecting);
    _connectedDeviceName = device.name;
    _lastDisconnectError = null;

    try {
      AppLogging.ble('Connecting to ${device.name}...');

      // Cancel any OS-level pending reconnect left over from a background
      // drop. An explicit connect supersedes it, and a stale registration
      // for a previous device would otherwise let flutter_blue_plus
      // silently reconnect to it later - only `device.disconnect()`
      // clears the registration.
      final staleDevice = _device;
      if (staleDevice != null && staleDevice.isAutoConnectEnabled) {
        AppLogging.ble(
          'BLE_OS_RECONNECT cancelling stale pending reconnect for '
          '${staleDevice.remoteId}',
        );
        try {
          await staleDevice.disconnect();
        } catch (e) {
          AppLogging.ble('Stale pending-reconnect cancel failed: $e');
        }
      }

      // Find the device
      final List<BluetoothDevice> systemDevices = await meshSystemDevices();
      try {
        _device = systemDevices.firstWhere(
          (d) => d.remoteId.toString() == device.id,
        );

        // If device is already connected from another app or stale connection, disconnect first
        if (_device!.isConnected) {
          AppLogging.ble('Device already connected, forcing disconnect...');
          try {
            await _device!.disconnect();
          } catch (e) {
            AppLogging.ble('Pre-connect disconnect error (ignored): $e');
          }
          await Future.delayed(const Duration(milliseconds: 500));
        }
      } catch (e) {
        _device = BluetoothDevice.fromId(device.id);
      }

      // Connect to device with longer timeout and no auto MTU
      // Status 5 disconnects happen when the device drops connection during MTU negotiation
      AppLogging.ble('Initiating BLE connection...');
      await _device!.connect(
        license: License.free,
        autoConnect: false,
        mtu: null, // Skip auto MTU request - we'll do it manually with retry
        timeout: const Duration(
          seconds: 15,
        ), // Give device more time to stabilize
      );

      // Longer delay to let connection fully stabilize before ANY operations
      // The device seems to drop connection if hit too fast after GATT connect
      await Future.delayed(const Duration(milliseconds: 500));

      // Device is now connected, check if still connected before proceeding
      if (!_device!.isConnected) {
        throw Exception('Device disconnected during connection setup');
      }

      AppLogging.ble('Connection established, discovering services...');

      // Discover services FIRST - gives connection more time to stabilize
      await _discoverServices();

      // Request the MTU only after service discovery has proven the link
      // stable; some radios drop a connection hit with an MTU request
      // straight after the GATT connect.
      await negotiateMeshBleMtu(
        requestMtu: _device!.requestMtu,
        isConnected: () => _device!.isConnected,
      );

      // Set up listener for disconnection events. The subscription
      // survives unexpected drops (only `disconnect()` cancels it), so it
      // also observes OS-level reconnections completed by Core Bluetooth
      // while no explicit connect() owns the flow.
      _deviceStateSubscription = _device!.connectionState.listen((state) {
        AppLogging.ble('Connection state changed: $state');
        if (state == BluetoothConnectionState.disconnected) {
          AppLogging.ble('Device disconnected');
          final reason = _device?.disconnectReason;
          _recordDisconnect(
            'os_state_change',
            platformCode: reason?.code,
            platformDescription: reason?.description,
          );
          _updateState(DeviceConnectionState.disconnected);
          unawaited(_maybeArmOsPendingReconnect());
        } else if (state == BluetoothConnectionState.connected &&
            _state == DeviceConnectionState.disconnected) {
          // A pending reconnect (armed below, or re-issued by
          // flutter_blue_plus once the registration exists) completed at
          // OS level. Adopt it: rediscover services and bring the session
          // back up.
          unawaited(_adoptOsLevelReconnect());
        }
      });
    } catch (e) {
      AppLogging.ble('Connection error: $e');
      _lastDisconnectError = e;
      await _disconnect(stopBackgroundService: false);
      _updateState(DeviceConnectionState.error);
      rethrow;
    }
  }

  /// Arm an OS-level pending reconnect after an unexpected disconnect
  /// while the app is backgrounded (iOS only).
  ///
  /// iOS freezes Dart timers when the app suspends, so the scan-based
  /// foreground auto-reconnect pipeline cannot run in the background.
  /// Core Bluetooth, however, honours a pending connect indefinitely at
  /// the OS level: when the radio advertises again, iOS re-establishes
  /// the link and wakes the app (`bluetooth-central` background mode).
  /// The resulting `connected` event reaches the transport state
  /// listener, which adopts the link via [_adoptOsLevelReconnect].
  ///
  /// Once a device is registered (`autoConnect: true`), flutter_blue_plus
  /// re-issues the pending connect itself after every later disconnect
  /// until `disconnect()` clears the registration, so arming is skipped
  /// when the registration already exists.
  Future<void> _maybeArmOsPendingReconnect() async {
    if (!shouldArmOsPendingReconnect(
      platform: defaultTargetPlatform,
      lifecycleState: SchedulerBinding.instance.lifecycleState,
      hasDevice: _device != null,
      registrationExists: _device?.isAutoConnectEnabled ?? false,
      transportState: _state,
    )) {
      return;
    }

    // A pending reconnect is automatic, so it needs both user settings:
    // auto-reconnect and, since the app is backgrounded here, the
    // background connection toggle shared with the Android foreground
    // service.
    if (!osLevelReconnectPermitted(
      backgrounded: true,
      backgroundConnectionEnabled:
          await BackgroundBleService.isBackgroundBleEnabled(),
      autoReconnectEnabled: await SettingsService.isAutoReconnectEnabled(),
    )) {
      AppLogging.ble(
        'BLE_OS_RECONNECT arm skipped: auto-reconnect or background '
        'connection disabled',
      );
      return;
    }

    // Re-check after the pref read - an explicit connect()/disconnect()
    // may have taken ownership during the await.
    final device = _device;
    if (device == null || _state != DeviceConnectionState.disconnected) {
      return;
    }

    try {
      // Returns as soon as the request is registered - the connection
      // itself completes whenever the radio reappears, even days later.
      await device.connect(license: License.free, autoConnect: true, mtu: null);
      AppLogging.ble(
        'BLE_OS_RECONNECT armed: pending reconnect registered for '
        '"$_connectedDeviceName" (${device.remoteId})',
      );
    } catch (e) {
      AppLogging.ble('BLE_OS_RECONNECT arm failed: $e');
    }
  }

  /// Whether the user's settings allow an OS-level reconnect, which
  /// happens without any tap. Auto-reconnect must be on; in the
  /// background the background connection toggle must be on as well.
  @visibleForTesting
  static bool osLevelReconnectPermitted({
    required bool backgrounded,
    required bool backgroundConnectionEnabled,
    required bool autoReconnectEnabled,
  }) {
    if (!autoReconnectEnabled) return false;
    return !backgrounded || backgroundConnectionEnabled;
  }

  /// Whether an unexpected disconnect should arm an OS-level pending
  /// reconnect. Pure so the guard matrix is unit-testable without the
  /// Bluetooth stack.
  ///
  /// - iOS only: Android keeps the Dart isolate alive with a foreground
  ///   service and runs [BackgroundReconnectManager]; a second reconnect
  ///   path there would race it.
  /// - Background only (`lifecycleState != resumed`): in the foreground
  ///   the scan-based auto-reconnect pipeline owns recovery, with UI. A
  ///   null lifecycle state counts as background - it means no frame has
  ///   been produced yet, which never coincides with an interactive
  ///   foreground session.
  /// - Skipped when the flutter_blue_plus registration already exists:
  ///   the plugin re-issues the pending connect itself on every
  ///   disconnect once registered.
  @visibleForTesting
  static bool shouldArmOsPendingReconnect({
    required TargetPlatform platform,
    required AppLifecycleState? lifecycleState,
    required bool hasDevice,
    required bool registrationExists,
    required DeviceConnectionState transportState,
  }) {
    if (platform != TargetPlatform.iOS) return false;
    if (lifecycleState == AppLifecycleState.resumed) return false;
    if (!hasDevice) return false;
    if (registrationExists) return false;
    return transportState == DeviceConnectionState.disconnected;
  }

  /// Adopt an OS-level reconnection that landed while no explicit
  /// `connect()` owned the flow (transport state still `disconnected`).
  ///
  /// This happens when a pending reconnect armed by
  /// [_maybeArmOsPendingReconnect] completes, or when flutter_blue_plus
  /// re-issues a registered pending connect after a later drop. The GATT
  /// link is up but the session is cold: services undiscovered,
  /// characteristic handles stale, no notify subscription. Re-run the
  /// bring-up tail of `connect()`; `_discoverServices()` emits
  /// `connected`, and the provider layer's transport state listener then
  /// restores the protocol session through the canonical
  /// RestoreSessionCoordinator path.
  Future<void> _adoptOsLevelReconnect() async {
    if (_osReconnectAdoptInFlight) return;
    if (_state != DeviceConnectionState.disconnected) return;
    final device = _device;
    if (device == null) return;

    _osReconnectAdoptInFlight = true;
    try {
      AppLogging.ble('BLE_OS_RECONNECT adopting OS-level reconnection...');

      // Honour settings changed after the registration was armed: drop
      // the link instead of resurrecting the session behind the user's
      // back. The background connection toggle only governs background
      // behaviour; auto-reconnect governs every OS-level reconnect.
      final backgrounded =
          SchedulerBinding.instance.lifecycleState != AppLifecycleState.resumed;
      if (!osLevelReconnectPermitted(
        backgrounded: backgrounded,
        backgroundConnectionEnabled:
            await BackgroundBleService.isBackgroundBleEnabled(),
        autoReconnectEnabled: await SettingsService.isAutoReconnectEnabled(),
      )) {
        AppLogging.ble(
          'BLE_OS_RECONNECT adoption declined: auto-reconnect or background '
          'connection disabled - cancelling registration',
        );
        try {
          await device.disconnect();
        } catch (_) {}
        return;
      }
      if (_state != DeviceConnectionState.disconnected) return;

      // Claim the flow so a concurrent explicit connect() sees ownership
      // and runs its force-cleanup path instead of racing the bring-up.
      _updateState(DeviceConnectionState.connecting);

      // Same stabilisation delay as the explicit connect() path - the
      // device drops the link if hit too fast after GATT connect.
      await Future.delayed(const Duration(milliseconds: 500));
      if (!identical(_device, device) || !device.isConnected) {
        AppLogging.ble('BLE_OS_RECONNECT adoption aborted: link gone');
        if (_state == DeviceConnectionState.connecting) {
          _updateState(DeviceConnectionState.disconnected);
        }
        return;
      }

      // Stale-session hygiene: cancel leftover subscriptions from before
      // the drop so the restore path re-installs them cleanly instead of
      // double-listening.
      _pollingTimer?.cancel();
      _pollingTimer = null;
      final fromNumSub = _fromNumSubscription;
      _fromNumSubscription = null;
      await fromNumSub?.cancel();
      final logRadioSub = _logRadioSubscription;
      _logRadioSubscription = null;
      await logRadioSub?.cancel();

      await _discoverServices();
      AppLogging.ble('BLE_OS_RECONNECT bring-up complete');
    } catch (e) {
      // _discoverServices() already tore down (disconnect + error state)
      // on failure; nothing further to unwind here.
      AppLogging.ble('BLE_OS_RECONNECT bring-up failed: $e');
    } finally {
      _osReconnectAdoptInFlight = false;
    }
  }

  Future<void> _discoverServices() async {
    try {
      AppLogging.ble('Discovering services...');

      List<BluetoothService> services;
      try {
        services = await _device!.discoverServices();
      } on PlatformException catch (e) {
        AppLogging.ble('PlatformException during discoverServices: $e');
        throw Exception('Bluetooth discovery failed: ${e.message ?? e}');
      } on FlutterError catch (e) {
        AppLogging.ble('FlutterError during discoverServices: $e');
        throw Exception('Bluetooth discovery failed: $e');
      } catch (e) {
        AppLogging.ble('Unknown error during discoverServices: $e');
        throw Exception('Bluetooth discovery failed: $e');
      }

      // Log all discovered services and characteristics
      AppLogging.ble('Found ${services.length} services');
      for (final svc in services) {
        AppLogging.ble('Service: ${svc.uuid}');
        for (final char in svc.characteristics) {
          AppLogging.ble('  Characteristic: ${char.uuid}');
        }
      }

      // Try to read model number from Device Information Service (0x180A)
      await _readDeviceModelNumber(services);

      // Find Meshtastic service
      final service = services.cast<BluetoothService?>().firstWhere(
        (s) => s?.uuid.toString().toLowerCase() == _serviceUuid.toLowerCase(),
        orElse: () => null,
      );

      if (service == null) {
        // Meshtastic service not found - this device may be MeshCore or another protocol
        AppLogging.ble('Meshtastic service not found (UUID: $_serviceUuid)');
        AppLogging.ble(
          'This device may use a different protocol (e.g., MeshCore). '
          'Discovered services:',
        );
        for (final svc in services) {
          AppLogging.ble('  - ${svc.uuid}');
        }
        throw MeshtasticServiceNotFoundException(
          'Meshtastic BLE service not found. This device may be running '
          'a different protocol (e.g., MeshCore) or is not a mesh radio.',
        );
      }

      // Find characteristics
      for (final characteristic in service.characteristics) {
        final uuid = characteristic.uuid.toString().toLowerCase();
        AppLogging.ble('Checking characteristic: $uuid');

        if (uuid == _toRadioUuid.toLowerCase()) {
          _txCharacteristic = characteristic;
          AppLogging.ble('Found TX characteristic (toRadio)');
        } else if (uuid == _fromRadioUuid.toLowerCase()) {
          _rxCharacteristic = characteristic;
          AppLogging.ble('Found RX characteristic (fromRadio)');
        } else if (uuid == _fromNumUuid.toLowerCase()) {
          _fromNumCharacteristic = characteristic;
          AppLogging.ble('Found fromNum characteristic');
        } else if (uuid == _logRadioUuid.toLowerCase()) {
          _logRadioCharacteristic = characteristic;
          AppLogging.ble('Found logRadio characteristic (device logs)');
        } else if (uuid == _speechUuid.toLowerCase()) {
          _speechCharacteristic = characteristic;
          AppLogging.ble('Found speech characteristic (buzzer PCM)');
        }
      }

      if (_txCharacteristic != null && _rxCharacteristic != null) {
        // Fresh session: re-arm teardown recording so the first
        // observer of the NEXT teardown records it. The previous
        // detail is kept for post-recovery bug reports.
        _connectedAt = DateTime.now();
        _teardownRecorded = false;
        _pendingDisconnectCause = null;
        _updateState(DeviceConnectionState.connected);
        AppLogging.ble('Connected successfully');

        // Perform initial read from fromRadio to wake up the device
        if (_rxCharacteristic != null) {
          try {
            final initialData = await _readFromRadio(viaPoll: true);
            if (initialData.isNotEmpty) {
              _dataController.add(initialData);
            }
          } catch (e) {
            AppLogging.ble('Initial read error (ignored): $e');
          }
        }

        // If fromNum is not available, fall back to polling
        if (_fromNumCharacteristic == null) {
          AppLogging.ble('fromNum not available, using polling fallback');
          _startPolling();
        }
      } else {
        final missing = <String>[];
        if (_txCharacteristic == null) missing.add('TX');
        if (_rxCharacteristic == null) missing.add('RX');
        AppLogging.ble('Missing characteristics: ${missing.join(", ")}');
        throw Exception(
          'Missing ${missing.join(" and ")} characteristic(s). '
          'Try power cycling the device.',
        );
      }
    } catch (e) {
      AppLogging.ble('Service discovery error: $e');
      await _disconnect(stopBackgroundService: false);
      _updateState(DeviceConnectionState.error);
      rethrow;
    }
  }

  /// Read device info from Device Information Service (0x180A)
  Future<void> _readDeviceModelNumber(List<BluetoothService> services) async {
    AppLogging.ble('Searching for Device Information Service (0x180A)...');
    try {
      // Find Device Information Service
      final deviceInfoService = services.cast<BluetoothService?>().firstWhere(
        (s) => s?.uuid.toString().toLowerCase() == _deviceInfoServiceUuid,
        orElse: () => null,
      );

      if (deviceInfoService == null) {
        AppLogging.ble('Device Information Service (0x180A) not found');
        return;
      }
      AppLogging.ble('Found Device Information Service');

      // Read all characteristics for debugging
      for (final char in deviceInfoService.characteristics) {
        try {
          final data = await char.read();
          // Strip whitespace and embedded quotes - some devices (e.g. Heltec
          // MeshPocket) return model number as '"1.0"' with literal quote
          // bytes in the BLE characteristic value.
          final value = sanitizeExternalText(
            String.fromCharCodes(data).trim().replaceAll('"', ''),
          );
          AppLogging.ble('Device Info ${char.uuid}: "$value" (raw: $data)');

          final uuid = char.uuid.toString().toLowerCase();
          if (uuid == _modelNumberUuid) {
            _bleModelNumber = value;
          } else if (uuid == _manufacturerNameUuid) {
            _bleManufacturerName = value;
          }
        } catch (e) {
          AppLogging.ble('Could not read ${char.uuid}: $e');
        }
      }

      AppLogging.ble(
        'Model="$_bleModelNumber", '
        'Manufacturer="$_bleManufacturerName"',
      );
    } catch (e) {
      AppLogging.ble('Device Info read error: $e');
    }
  }

  /// Check if an error indicates BLE authentication/pairing failure
  bool _isAuthenticationError(dynamic error) {
    final errorStr = error.toString().toLowerCase();
    return errorStr.contains('authentication') ||
        errorStr.contains('encryption') ||
        errorStr.contains('insufficient') ||
        errorStr.contains('pairing');
  }

  /// Enable fromNum notifications after initial config download
  /// Per Meshtastic docs, this should be called AFTER config is received
  @override
  Future<void> enableNotifications() async {
    if (_fromNumCharacteristic == null) {
      AppLogging.ble(
        'Cannot enable notifications: fromNum characteristic not found',
      );
      return;
    }

    try {
      final canNotify = _fromNumCharacteristic!.properties.notify;
      final canIndicate = _fromNumCharacteristic!.properties.indicate;

      if (!canNotify && !canIndicate) {
        AppLogging.ble('fromNum does not support notifications');
        return;
      }

      await _fromNumCharacteristic!
          .setNotifyValue(true)
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              AppLogging.ble(
                'setNotifyValue timed out after 10s, continuing...',
              );
              return false;
            },
          );
      AppLogging.ble('BLE_NOTIFY_SUBSCRIBED fromNum');

      _fromNumSubscription = _fromNumCharacteristic!.lastValueStream.listen(
        (value) async {
          // fromNum value is just a counter - read fromRadio regardless
          if (_rxCharacteristic != null) {
            _lastNotificationAt = DateTime.now();
            _fromNumNotificationCount++;
            AppLogging.ble('fromNum notified, reading fromRadio');
            try {
              await _drainFromRadio(viaPoll: false);
            } catch (e) {
              _rxReadFailureCount++;
              AppLogging.ble('Error reading fromRadio: $e');
              if (_isAuthenticationError(e)) {
                AppLogging.ble(
                  'Authentication error - PIN may have been cancelled',
                );
                _updateState(DeviceConnectionState.error);
              }
            }
          }
        },
        onError: (error) {
          AppLogging.ble('fromNum error: $error');
          if (_isAuthenticationError(error)) {
            AppLogging.ble(
              'Authentication error in notification - PIN may have been cancelled',
            );
            _updateState(DeviceConnectionState.error);
          }
        },
        onDone: () {
          AppLogging.ble(
            'fromNum notification stream completed - '
            'BLE subscription lost while connection may still be alive',
          );
          // Treat a closed notification stream as a disconnect so the
          // auto-reconnect path fires. The BLE GATT connection may still
          // be alive, but without notifications we cannot receive data.
          _recordDisconnect('notify_stream_closed');
          _updateState(DeviceConnectionState.disconnected);
        },
      );
      AppLogging.ble('fromNum notifications enabled');

      // Subscribe to logRadio for device firmware debug logs
      await _subscribeToLogRadio();
    } catch (e) {
      AppLogging.ble('Error enabling notifications: $e');
      if (_isAuthenticationError(e)) {
        AppLogging.ble(
          'Authentication error enabling notifications - PIN cancelled',
        );
        _updateState(DeviceConnectionState.error);
        rethrow;
      }
    }
  }

  @override
  Future<void> refreshNotifications() async {
    if (_fromNumCharacteristic == null) {
      AppLogging.ble('refreshNotifications: no fromNum characteristic');
      return;
    }
    if (_state != DeviceConnectionState.connected) {
      AppLogging.ble('refreshNotifications: not connected, skipping');
      return;
    }
    if (_refreshInFlight) {
      AppLogging.ble('refreshNotifications: already in flight - skip');
      return;
    }
    _refreshInFlight = true;
    _refreshNotificationsCount++;
    AppLogging.ble('BLE_NOTIF: refresh attempted');
    try {
      AppLogging.ble('Refreshing fromNum notification subscription');

      // Step 1: re-enable BLE-level notification BEFORE cancelling the
      // existing listener. If `setNotifyValue` throws or times out, the
      // existing subscription is still good - preserve it and bail with
      // a recoverable warning. This is the
      // "preserve previous working subscription" branch from the plan's
      // failure semantics.
      try {
        await _fromNumCharacteristic!
            .setNotifyValue(true)
            .timeout(
              const Duration(seconds: 10),
              onTimeout: () {
                AppLogging.ble(
                  'refreshNotifications: setNotifyValue timed out',
                );
                throw TimeoutException(
                  'setNotifyValue timed out',
                  const Duration(seconds: 10),
                );
              },
            );
      } catch (e) {
        _refreshNotificationsFailureCount++;
        AppLogging.ble('BLE_NOTIF: refresh failed err=$e');
        AppLogging.ble(
          'refreshNotifications: setNotifyValue failed: $e - '
          'preserving existing subscription',
        );
        return;
      }

      // Step 2: cancel the old listener and install the new one. If the
      // listener install fails after the cancel, we transition to
      // `disconnected` so the auto-reconnect path establishes a fresh
      // session - never leave the transport "connected, no subscription".
      await _fromNumSubscription?.cancel();
      _fromNumSubscription = null;

      try {
        _fromNumSubscription = _fromNumCharacteristic!.lastValueStream.listen(
          (value) async {
            if (_rxCharacteristic != null) {
              _lastNotificationAt = DateTime.now();
              _fromNumNotificationCount++;
              AppLogging.ble('fromNum notified, reading fromRadio');
              try {
                await _drainFromRadio(viaPoll: false);
              } catch (e) {
                _rxReadFailureCount++;
                AppLogging.ble('Error reading fromRadio: $e');
                if (_isAuthenticationError(e)) {
                  _updateState(DeviceConnectionState.error);
                }
              }
            }
          },
          onError: (error) {
            AppLogging.ble('fromNum error: $error');
            if (_isAuthenticationError(error)) {
              _updateState(DeviceConnectionState.error);
            }
          },
          onDone: () {
            AppLogging.ble(
              'fromNum notification stream completed - '
              'BLE subscription lost while connection may still be alive',
            );
            _recordDisconnect('notify_stream_closed_refresh');
            _updateState(DeviceConnectionState.disconnected);
          },
        );
      } catch (e) {
        _refreshNotificationsFailureCount++;
        AppLogging.ble('BLE_NOTIF: refresh failed err=$e');
        AppLogging.ble(
          'refreshNotifications: failed to install new listener - '
          'declaring disconnect for auto-reconnect: $e',
        );
        _recordDisconnect('refresh_install_failed');
        _updateState(DeviceConnectionState.disconnected);
        return;
      }

      AppLogging.ble('BLE_NOTIF: refresh ok');
      AppLogging.ble('fromNum notifications refreshed');

      // After re-subscribing, do one drain of fromRadio in case data
      // accumulated while the subscription was dead.
      if (_rxCharacteristic != null) {
        try {
          final frames = await _drainFromRadio(viaPoll: true);
          if (frames > 0) _lastNotificationAt = DateTime.now();
        } catch (e) {
          _rxReadFailureCount++;
          AppLogging.ble('Error draining fromRadio after refresh: $e');
        }
      }
    } finally {
      _refreshInFlight = false;
    }
  }

  /// Start a polling-based fallback for reading fromRadio.
  ///
  /// This is only used when the `fromNum` characteristic is not available
  /// on the device (rare). On iOS, [Timer.periodic] is suspended when the
  /// app is backgrounded; incoming data then relies entirely on the
  /// `fromNum` characteristic notification path (see [enableNotifications]).
  /// Since standard Meshtastic radios expose `fromNum`, background data
  /// delivery is unaffected.
  void _startPolling() {
    AppLogging.ble('Starting polling for fromRadio characteristic');

    // Poll every 100ms for new data
    _pollingTimer = Timer.periodic(const Duration(milliseconds: 100), (
      _,
    ) async {
      if (_rxCharacteristic == null ||
          _state != DeviceConnectionState.connected) {
        _pollingTimer?.cancel();
        return;
      }

      try {
        final value = await _readFromRadio(viaPoll: true);
        if (value.isNotEmpty) {
          AppLogging.ble('Polled ${value.length} bytes');
          _dataController.add(value);
        }
      } catch (e) {
        AppLogging.ble('Polling error: $e');
      }
    });
  }

  /// Subscribe to the LogRadio characteristic for device firmware debug logs
  Future<void> _subscribeToLogRadio() async {
    if (_logRadioCharacteristic == null) {
      AppLogging.ble('logRadio characteristic not found, skipping');
      return;
    }

    try {
      final canNotify = _logRadioCharacteristic!.properties.notify;
      if (!canNotify) {
        AppLogging.ble('logRadio does not support notifications');
        return;
      }

      await _logRadioCharacteristic!.setNotifyValue(true);
      AppLogging.ble('BLE_NOTIFY_SUBSCRIBED logRadio');

      _logRadioSubscription = _logRadioCharacteristic!.lastValueStream.listen(
        (value) {
          if (value.isEmpty) return;

          try {
            // Parse the LogRecord protobuf
            final logRecord = pb.LogRecord.fromBuffer(value);
            AppLogging.ble(
              'DEVICE_LOG [${logRecord.level.name}] ${logRecord.source}: ${logRecord.message}',
            );
            _deviceLogController.add(logRecord);
          } catch (e) {
            AppLogging.ble('Error parsing LogRecord: $e');
          }
        },
        onError: (error) {
          AppLogging.ble('logRadio error: $error');
        },
      );
      AppLogging.ble('logRadio notifications enabled (device logs)');
    } catch (e) {
      AppLogging.ble('Error enabling logRadio notifications: $e');
    }
  }

  /// Track consecutive auth errors for polling
  int _consecutiveAuthErrors = 0;

  @override
  Future<void> pollOnce() async {
    if (_rxCharacteristic == null ||
        _state != DeviceConnectionState.connected) {
      return;
    }

    try {
      await _drainFromRadio(viaPoll: true);
      _consecutiveAuthErrors = 0; // Reset on success
    } catch (e) {
      AppLogging.ble('Polling error: $e');
      if (_isAuthenticationError(e)) {
        _consecutiveAuthErrors++;
        AppLogging.ble(
          'Authentication error during poll (count: $_consecutiveAuthErrors)',
        );
        // After 3 consecutive auth errors, assume PIN was cancelled
        if (_consecutiveAuthErrors >= 3) {
          AppLogging.ble(
            'Multiple auth errors - PIN likely cancelled, transitioning to error state',
          );
          _updateState(DeviceConnectionState.error);
        }
      }
    }
  }

  @override
  Future<void> disconnect() => _disconnect(stopBackgroundService: true);

  // Cleanup inside connect() keeps the Android foreground service running:
  // a failed or superseded attempt is part of a reconnect, and stopping the
  // service there also disposes the background reconnect manager, so the
  // reconnect would end after its first failed attempt.
  Future<void> _disconnect({required bool stopBackgroundService}) async {
    // Don't skip cleanup based on state - force full cleanup every time
    // This fixes issues where PIN cancellation leaves stale BLE state
    final wasDisconnected = _state == DeviceConnectionState.disconnected;

    // Consume the pending initiator tag either way; a cleanup call on an
    // already-torn-down link must not leave a stale cause for the next
    // session.
    final cause = _pendingDisconnectCause;
    _pendingDisconnectCause = null;

    if (!wasDisconnected) {
      _recordDisconnect('app_requested', appCause: cause ?? 'unspecified');
      _updateState(DeviceConnectionState.disconnecting);
    }

    try {
      _pollingTimer?.cancel();
      _pollingTimer = null;
      // Null-set each subscription field BEFORE awaiting its cancel: a
      // concurrent connect() can assign fresh subscriptions between the
      // awaits, and a late bulk null-set would orphan them.
      final characteristicSub = _characteristicSubscription;
      _characteristicSubscription = null;
      await characteristicSub?.cancel();
      final fromNumSub = _fromNumSubscription;
      _fromNumSubscription = null;
      if (fromNumSub != null) {
        await fromNumSub.cancel();
        AppLogging.ble('BLE_NOTIFY_UNSUBSCRIBED fromNum');
      }
      final logRadioSub = _logRadioSubscription;
      _logRadioSubscription = null;
      if (logRadioSub != null) {
        await logRadioSub.cancel();
        AppLogging.ble('BLE_NOTIFY_UNSUBSCRIBED logRadio');
      }
      final deviceStateSub = _deviceStateSubscription;
      _deviceStateSubscription = null;
      await deviceStateSub?.cancel();

      if (_device != null) {
        try {
          await _device!.disconnect();
        } catch (e) {
          AppLogging.ble('Device disconnect error (ignored): $e');
        }
      }

      _device = null;
      _txCharacteristic = null;
      _speechCharacteristic = null;
      _rxCharacteristic = null;
      _logRadioCharacteristic = null;
      _consecutiveAuthErrors = 0;
      _lastNotificationAt = null;
      _connectedAt = null;

      // Stop the Android foreground service on disconnect.
      if (stopBackgroundService) {
        await BackgroundBleService.instance.stop();
      }

      if (!wasDisconnected) {
        _updateState(DeviceConnectionState.disconnected);
        AppLogging.ble('Disconnected');
      }
    } catch (e) {
      AppLogging.ble('Disconnect error: $e');
      // Still clean up state even on error
      _device = null;
      _txCharacteristic = null;
      _speechCharacteristic = null;
      _rxCharacteristic = null;
      if (stopBackgroundService) {
        await BackgroundBleService.instance.stop();
      }
      _updateState(DeviceConnectionState.disconnected);
    }
  }

  /// Start the Android foreground service if the user has not disabled
  /// background BLE in settings.
  Future<void> _startBackgroundService() async {
    final enabled = await BackgroundBleService.isBackgroundBleEnabled();
    if (!enabled) {
      AppLogging.ble(
        'Background BLE disabled by user, skipping foreground service',
      );
      return;
    }
    await BackgroundBleService.instance.start(
      deviceName: _connectedDeviceName,
      transport: this,
    );
  }

  /// True when the connected node runs firmware that can speak. Stock
  /// Meshtastic does not expose the characteristic, so callers must check
  /// this rather than assume it.
  bool get supportsSpeech => _speechCharacteristic != null;

  /// Writes a framed utterance (see `BuzzerSpeechCodec.frame`) to the node,
  /// which plays it through its buzzer.
  ///
  /// Chunked into MTU-sized acknowledged writes. Acknowledged deliberately:
  /// unacknowledged writes drop packets under load, and the firmware needs the
  /// declared length to arrive before it will play anything. It recovers from
  /// a short utterance rather than wedging, but a dropped chunk still costs
  /// audible words.
  Future<void> sendSpeech(List<int> framed) async {
    if (_state != DeviceConnectionState.connected) {
      throw const TransportSendError('Not connected');
    }
    final characteristic = _speechCharacteristic;
    if (characteristic == null) {
      throw const TransportSendError(
        'This node is not running firmware that can speak',
      );
    }

    // Leave room for the 3-byte ATT write header.
    final mtu = _device?.mtuNow ?? 23;
    final chunk = (mtu - 3).clamp(20, 512);

    try {
      AppLogging.ble(
        'Speech: sending \${framed.length} bytes in \$chunk-byte writes',
      );
      for (var offset = 0; offset < framed.length; offset += chunk) {
        final end = (offset + chunk).clamp(0, framed.length);
        await characteristic.write(
          framed.sublist(offset, end),
          withoutResponse: false,
        );
      }
      AppLogging.ble('Speech: sent');
    } catch (e) {
      AppLogging.ble('Speech send failed: \$e');
      rethrow;
    }
  }

  @override
  Future<void> send(List<int> data) async {
    if (_state != DeviceConnectionState.connected) {
      throw const TransportSendError('Not connected');
    }

    if (_txCharacteristic == null) {
      throw const TransportSendError('TX characteristic not available');
    }

    try {
      AppLogging.ble('Sending ${data.length} bytes');

      // Use flutter_blue_plus's built-in long write support.
      // Meshtastic expects complete ToRadio protobuf messages in a single
      // logical write operation. The BLE stack handles ATT-layer chunking
      // via the "Prepare Write" / "Execute Write" protocol when needed.
      // allowLongWrite: true enables this for data > MTU size.
      await _txCharacteristic!.write(
        data,
        withoutResponse: false,
        allowLongWrite: true,
      );

      AppLogging.ble('Sent successfully');
    } catch (e) {
      // Mid-send failures classify into two buckets:
      //   1. Disconnect mid-send: device dropped during the write.
      //      Clean up state (callers observe via stateStream) and
      //      swallow the exception - rethrowing here funnels through
      //      PlatformDispatcher.onError as [D 5dd688f9].
      //   2. Other write errors (encoding, MTU mismatch): rethrow as
      //      TransportSendError so callers can distinguish from the
      //      pre-send guard throws above.
      final errorStr = e.toString().toLowerCase();
      final looksLikeDisconnect =
          errorStr.contains('disconnect') ||
          errorStr.contains('not connected') ||
          errorStr.contains('connection') ||
          errorStr.contains('invalid') ||
          errorStr.contains('peripheral');

      if (looksLikeDisconnect) {
        AppLogging.ble(
          '[D 5dd688f9] BleTransport: device disconnected during send: $e',
        );
        if (_state == DeviceConnectionState.connected) {
          _txCharacteristic = null;
          _speechCharacteristic = null;
          _rxCharacteristic = null;
          _device = null;
          _updateState(DeviceConnectionState.disconnected);
        }
        return;
      }

      AppLogging.ble('Send error (non-disconnect): $e');
      throw TransportSendError('BleTransport write failed: $e');
    }
  }

  @override
  Future<int?> readRssi() async {
    if (_device == null || _state != DeviceConnectionState.connected) {
      return null;
    }

    try {
      final rssi = await _device!.readRssi();
      return rssi;
    } catch (e) {
      AppLogging.ble('Failed to read RSSI: $e');
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _dataController.close();
    await _deviceLogController.close();
  }
}
