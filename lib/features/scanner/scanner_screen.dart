// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
// lint-allow: scaffold - BLE connecting state with animated fullscreen overlay
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/ble_system_devices.dart';
import '../../core/constants.dart';
import '../../core/logging.dart';
import '../../core/meshcore_constants.dart';
import '../../core/safety/error_handler.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../providers/connection_providers.dart' as conn;
import '../../providers/scanner_lifecycle_providers.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/transport.dart';
import '../../core/theme.dart';
import '../../core/widgets/connecting_content.dart';
import '../../core/widgets/app_bottom_sheet.dart';
import '../../core/widgets/animations.dart';
import '../../core/widgets/animated_empty_state.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/ico_help_system.dart';
import '../../core/widgets/section_header.dart';
import '../../core/widgets/status_banner.dart';
import '../../core/platform/platform_capabilities.dart';
import '../../core/platform/platform_capabilities_provider.dart';
import '../../models/mesh_device.dart';
import '../../services/meshcore/meshcore_detector.dart';
import '../../providers/meshcore_providers.dart';
import '../../utils/permissions.dart';
import '../../utils/snackbar.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/app_providers.dart';
import '../../services/storage/storage_service.dart';
import 'widgets/protocol_badge.dart';
import '../../generated/meshtastic/config.pbenum.dart' as config_pbenum;
import 'widgets/connecting_animation.dart';
import 'widgets/mdns_discovery_section.dart';
import 'widgets/network_connection_section.dart';
import 'widgets/scan_failure_card.dart';
import '../onboarding/meshtastic_onboarding_flow.dart';
import '../onboarding/meshtastic_onboarding_state.dart';

/// Rescan pacing for the scanner's continuous scan loop. Healthy scans
/// restart on the normal short cadence; after a scanner-level failure
/// the interval doubles per consecutive failure (5, 10, 20, 40, then
/// capped at 60 seconds) so the retry loop stays far below Android's
/// scan-start throttle of five starts per 30 seconds - repeatedly
/// re-registering against a wedged or throttled scanner only prolongs
/// the failure state.
@visibleForTesting
Duration scannerRescanDelay(int failureStreak) {
  if (failureStreak <= 0) return const Duration(seconds: 3);
  final shift = failureStreak - 1;
  final seconds = shift >= 4 ? 60 : 5 << shift;
  return Duration(seconds: seconds);
}

/// Completed scan cycles a listed device may go unseen before the
/// scanner drops it. One missed 10 s cycle can be a radio between
/// advertisements; two means it is off, out of range, or connected
/// elsewhere.
@visibleForTesting
const int scannerMissedCyclesBeforeRemoval = 2;

/// Drops the devices in [devices] that no scan has reported for
/// [scannerMissedCyclesBeforeRemoval] completed cycles, given the cycle
/// that just completed. Rescans keep the list between cycles, so without
/// this a radio that was switched off stayed listed with its last signal
/// reading. [lastSeenCycle] records the cycle that last reported each
/// device and is pruned with it.
@visibleForTesting
void pruneUnseenScannerDevices(
  List<DeviceInfo> devices,
  Map<DeviceInfo, int> lastSeenCycle,
  int completedCycle,
) {
  devices.removeWhere((device) {
    final seen = lastSeenCycle[device];
    final gone =
        seen == null ||
        completedCycle - seen >= scannerMissedCyclesBeforeRemoval;
    if (gone) lastSeenCycle.remove(device);
    return gone;
  });
}

/// Orders two radios of the same protocol by when each was first heard
/// ([order]); a radio missing from [order] sorts after the others, by id.
@visibleForTesting
int scannerCompareFirstHeard(
  DeviceInfo a,
  DeviceInfo b,
  Map<DeviceInfo, int> order,
) {
  final first = order[a];
  final second = order[b];
  if (first != null && second != null) return first.compareTo(second);
  if (first != null) return -1;
  if (second != null) return 1;
  return a.id.compareTo(b.id);
}

/// Whether the saved radio's placeholder row is listed. It stands in for
/// the radio while the first scan cycle looks for it, and through an
/// auto-reconnect attempt. Once a cycle has completed without it, the
/// "not found" banner reports that, and the rescans that follow must not
/// bring the row back: showing it at the start of every 10 s cycle and
/// hiding it at the end made a switched-off radio blink in and out.
@visibleForTesting
bool scannerShowsSavedDevicePlaceholder({
  required bool scanning,
  required bool autoReconnecting,
  required bool hasCompletedScan,
}) => autoReconnecting || (scanning && !hasCompletedScan);

/// Whether a finished Bluetooth scan shows that the saved radio is
/// missing. The scan lists Bluetooth radios only, so a saved network or
/// USB radio is never in it and its absence says nothing; an empty scan
/// says nothing either, since Bluetooth itself may be unavailable.
@visibleForTesting
bool scannerReportsSavedDeviceMissing({
  required TransportType? savedType,
  required bool savedDeviceListed,
  required bool anyDeviceListed,
}) => savedType == TransportType.ble && !savedDeviceListed && anyDeviceListed;

/// The "not found" banner's advice for a saved radio reached over [type].
/// An unknown type is treated as Bluetooth, the default transport.
@visibleForTesting
String scannerDeviceNotFoundSubtitle(
  AppLocalizations l10n,
  TransportType? type,
) => switch (type) {
  TransportType.network => l10n.scannerDeviceNotFoundSubtitleNetwork,
  TransportType.usb => l10n.scannerDeviceNotFoundSubtitleUsb,
  TransportType.ble || null => l10n.scannerDeviceNotFoundSubtitle,
};

/// The search banner's subtitle while nothing is listed yet. It names
/// MeshCore only when the scan also looks for MeshCore radios.
@visibleForTesting
String scannerLookingSubtitle(
  AppLocalizations l10n, {
  required bool meshCoreEnabled,
}) => meshCoreEnabled
    ? l10n.scannerScanningSubtitleWithMeshCore
    : l10n.scannerScanningSubtitle;

/// Whether the scanner shows its Bluetooth search banner. The rescan
/// timer keeps searching between scan cycles, so while no radio is
/// listed the banner stays up through the gap; hiding it there left the
/// Bluetooth area blank. A refused scan (failure card, error banner,
/// pairing hint) owns the space instead, and a platform without BLE
/// never claims to be searching.
@visibleForTesting
bool scannerShowsBleSearchBanner({
  required bool scanning,
  required bool supportsBle,
  required bool hasListedRadios,
  required bool scanRefused,
}) => scanning || (supportsBle && !hasListedRadios && !scanRefused);

enum ScannerSearchSubtitle { looking, nothingFoundYet, devicesFound }

/// Search banner subtitle: the scan's device count once anything was
/// found, otherwise "looking" until a full scan cycle has completed and
/// the "nothing found yet" checklist after that.
@visibleForTesting
ScannerSearchSubtitle scannerSearchSubtitle({
  required int deviceCount,
  required bool hasCompletedScan,
}) {
  if (deviceCount > 0) return ScannerSearchSubtitle.devicesFound;
  return hasCompletedScan
      ? ScannerSearchSubtitle.nothingFoundYet
      : ScannerSearchSubtitle.looking;
}

/// A connect failure in words the user can act on: unsupported device,
/// timeout, an unexpected disconnect, or a generic failure. The exception
/// text is for the log only and never reaches the banner or a snackbar.
@visibleForTesting
String connectFailureMessage(
  AppLocalizations l10n,
  Object error, {
  MeshProtocolError? protocolError,
}) {
  if (protocolError == MeshProtocolError.unsupportedDevice) {
    return l10n.scannerUnsupportedDeviceMessage;
  }
  final text = error.toString().toLowerCase();
  if (protocolError == MeshProtocolError.timeout ||
      text.contains('timed out') ||
      text.contains('timeout')) {
    return l10n.scannerConnectionTimedOut;
  }
  if (text.contains('device is disconnected') ||
      text.contains('disconnected during')) {
    return l10n.scannerDeviceDisconnectedUnexpectedly;
  }
  return l10n.scannerConnectionFailed;
}

/// Whether the saved device is a MeshCore radio. A MeshCore Bluetooth
/// connection saves the bare BLE remote id and records the protocol
/// alongside it; only MeshCore TCP ids carry a `meshcore-` prefix.
@visibleForTesting
bool savedDeviceIsMeshCore(String savedDeviceId, String? savedProtocol) =>
    savedProtocol == 'meshcore' || savedDeviceId.startsWith('meshcore-');

/// The BLE service UUID a saved device is known to expose. The
/// saved-device placeholder row must be seeded with this UUID so
/// `detectProtocol()` resolves it the way a live advertisement would -
/// name-based detection resolves renamed nodes to `unknown`, and unknown
/// rows silently ignore taps, which must never happen to a device the
/// user already paired with.
@visibleForTesting
String savedDeviceServiceUuid(String savedDeviceId, {String? savedProtocol}) =>
    savedDeviceIsMeshCore(savedDeviceId, savedProtocol)
    ? MeshCoreBleUuids.serviceUuid
    : MeshtasticBleUuids.serviceUuid;

class ScannerScreen extends ConsumerStatefulWidget {
  final bool isOnboarding;
  final bool isInline;

  const ScannerScreen({
    super.key,
    this.isOnboarding = false,
    this.isInline = false,
  });

  @override
  ConsumerState<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<ScannerScreen>
    with LifecycleSafeMixin {
  final List<DeviceInfo> _devices = [];
  // Scan cycle that last reported each listed device, and the number of
  // the last cycle that completed.
  final Map<DeviceInfo, int> _deviceLastSeenCycle = {};
  // The order in which each radio was first heard since the last fresh
  // scan. Rows keep this order, so a radio heard later never lands above
  // the one being tapped, and one that drops out returns to its place.
  final Map<DeviceInfo, int> _firstHeardOrder = {};
  int _scanCycle = 0;
  bool _scanning = false;
  bool _connecting = false;
  bool _autoReconnecting = false;
  // Bumped when an auto-reconnect attempt starts and when the user cancels
  // one, so a cancelled attempt's scan loop stops and does not start a
  // second manual scan on top of the one Cancel started.
  int _autoReconnectRun = 0;
  // Bumped when a Meshtastic connect starts and when the user cancels it,
  // so a cancelled connect that returns later neither marks the radio
  // paired nor tears down the link of a newer attempt.
  int _connectAttempt = 0;
  // The connecting overlay is up for a MeshCore connect, which ends on its
  // own result and has no Cancel.
  bool _connectingMeshCore = false;
  String? _errorMessage;
  String? _savedDeviceNotFoundName;
  TransportType? _savedDeviceNotFoundType;
  bool _showPairingInvalidationHint = false;

  /// Set when Android refused the scan, surfaced as [BleScanFailure]:
  /// the OS scanner rejected it (SCAN_FAILED_* codes) or a precondition
  /// (Location services, scan permission) was not met. Drives the
  /// localised recovery card instead of the raw-exception error banner.
  BleScanFailureKind? _scanStackFailureKind;

  /// True once a scan cycle has run to completion since the last fresh
  /// scan. With no radio in the list, it switches the scanning banner
  /// from "looking" to the "nothing found yet" checklist.
  bool _hasCompletedScan = false;

  /// Last scan outcome written to the session log. Outcomes are logged
  /// only when they change, so the continuous rescan loop adds a line
  /// per transition rather than one per cycle.
  String? _lastLoggedScanOutcome;

  /// Consecutive scan cycles that ended in a scanner-level failure.
  /// Paces [_scheduleRescan] with exponential backoff so a failing
  /// scan loop never trips Android's scan-start throttle (5 starts
  /// per 30 s). Reset to zero by any successfully completed scan.
  int _scanFailureStreak = 0;
  bool _showAutoReconnectDisabledHint = false;
  String? _savedDeviceId;
  String? _savedDeviceName;
  TransportType? _savedDeviceTransportType;
  String? _savedDeviceProtocol;

  /// Subscription used to monitor background reconnect outcome when the
  /// Scanner defers to an active _performReconnect cycle.
  ProviderSubscription<AutoReconnectState>? _backgroundReconnectSub;

  /// Subscription used to wait for an in-flight disconnect to complete
  /// before starting a scan. This happens when the user taps Disconnect
  /// but the transport hasn't fully torn down by the time Scanner inits.
  ProviderSubscription<conn.DeviceConnectionState2>? _disconnectSub;

  /// Subscription that resets the `_connecting` overlay if the
  /// transport-state listener path emits a pairing-invalidation while
  /// Scanner is still showing the connecting overlay. Defends against
  /// the case where apple-code 14 surfaces through `_handleDisconnect`
  /// (and routes to `pairedDeviceInvalidated`) instead of throwing back
  /// to Scanner's own catch block - without this safety net the overlay
  /// would stay up indefinitely under a stale `_connecting=true` flag.
  ProviderSubscription<conn.DeviceConnectionState2>?
  _pairingInvalidationSafetySub;

  /// Subscription that resets the `_connecting` overlay when the
  /// onboarding-flow coordinator reaches any terminal state (ready,
  /// failed, pairingInvalidated, cancelled). The legacy success path
  /// relied on `_AppRouter` unmounting Scanner via setInitialized;
  /// the coordinator now owns that promotion, but Scanner's overlay
  /// state lives in this widget's State, so we need an explicit
  /// listener to keep them in sync.
  ProviderSubscription<MeshtasticOnboardingState>? _onboardingFlowOverlaySub;

  /// D28 follow-up: parallel disconnect-completion listener for MeshCore.
  /// `deviceConnectionProvider` is Meshtastic-flavoured and never
  /// transitions to `disconnected` for a MeshCore session - the
  /// MeshCore coordinator updates `meshCoreConnectionStateProvider`
  /// instead. Without this listener, tapping Disconnect on a
  /// MeshCore BLE device left the Scanner stuck in the
  /// "User disconnected but transport still connected" branch
  /// because the Meshtastic-flavoured listener never fired, so no
  /// scan was ever started.
  ProviderSubscription<AsyncValue<MeshConnectionState>>? _meshCoreDisconnectSub;

  /// Timer that auto-restarts BLE scanning after each scan cycle completes.
  /// Continuous scanning keeps the device list live instead of showing a
  /// dead "No devices found" screen with a manual "Scan Again" button.
  Timer? _rescanTimer;

  /// Monotonic token for the in-flight manual connect attempt. Set by
  /// `_connect` via `manualConnectSessionProvider.beginSession()`,
  /// cleared by `_clearManualConnectIfCurrent` on terminal outcome.
  /// `null` when no manual connect is in flight.
  int? _activeManualSession;

  /// Watchdog that fires `MANUAL_CONNECT_LATCH_EXPIRED` and clears the
  /// latch if a manual connect doesn't reach a terminal outcome within
  /// the timeout window. Defends against orphaned futures (scanner
  /// disposed mid-connect, transport hangs without erroring, etc.).
  Timer? _manualConnectTimeout;

  /// Hard ceiling for a manual connect attempt before the watchdog
  /// force-clears the latch. Picked to be longer than the longest
  /// observed connect path (BLE pair + protocol config + region apply
  /// reconnect ≈ 30 s) but short enough that a stale latch unblocks
  /// recovery in under a minute.
  static const Duration _manualConnectTimeoutDuration = Duration(seconds: 60);

  /// Set once per ScannerScreen instance - the first to read `count==1`
  /// in its post-frame callback wins the BLE-adapter ownership for this
  /// scanner session. Subsequent concurrent mounts (e.g. the state-
  /// driven `_AppRouter` rebuild after `setNeedsScanner()` racing with
  /// `pushNamedAndRemoveUntil('/app', …)`) stay quiet until they're the
  /// last one alive - at which point the listener below promotes them.
  /// This prevents two scanners contending for the BLE adapter while
  /// both being disposed before `transport.scan()` actually opens
  /// (see logs.txt evidence: hashCodes 701430859 + 445134485 both running
  /// cleanup, both disposed during `Waiting 2000ms`).
  bool _scanWorkStarted = false;

  /// Subscription on [scannerMountCountProvider]. When sibling scanners
  /// dispose and the count drops to 1, this listener promotes the lone
  /// survivor by calling [_maybeStartScanWork].
  ProviderSubscription<int>? _scannerCountSub;

  /// Captured notifier references taken at `initState` so `dispose`
  /// doesn't need `ref.read(...)` (unreliable during widget teardown
  /// - `ref.read` after `unmount` throws "Bad state: Using `ref` when
  /// a widget is about to or has been unmounted is unsafe", swallowed
  /// by our defensive try/catch but leaving the mount counter inflated
  /// by 1. That phantom is what stuck the lone-survivor pattern in the
  /// `count > 1` branch forever, so `transport.scan()` never opened
  /// and the UI showed only TCP).
  late final ScannerMountCountNotifier _mountCounter;
  late final ManualScanActiveNotifier _manualScanNotifier;

  @override
  void initState() {
    super.initState();
    _mountCounter = ref.read(scannerMountCountProvider.notifier);
    _manualScanNotifier = ref.read(manualScanActiveProvider.notifier);

    // Subscribe to scanner-mount-count changes so we can start scan work
    // when our register-bump in the post-frame callback below settles
    // the count to 1. listenManual is safe in initState - it just sets
    // up a subscription, no state mutation.
    _scannerCountSub = ref.listenManual<int>(scannerMountCountProvider, (
      prev,
      next,
    ) {
      if (next == 1 && mounted && !_scanWorkStarted) {
        _maybeStartScanWork();
      }
    });

    // Riverpod 3 forbids mutating provider state during widget life-cycle
    // methods (build/initState/dispose). Calling `_mountCounter.register()`
    // synchronously here triggered "Tried to modify a provider while the
    // widget tree was building" any time ScannerScreen mounted as part of
    // a route-replace cascade (device-sheet Disconnect, banner Cancel,
    // factory reset). Defer the register + duplicate-check log to the
    // post-frame callback so the mutation lands outside the build phase.
    // The duplicate-detection logic that depends on the bumped count
    // moves with it; `_maybeStartScanWork` runs from the listenManual
    // callback above when the count settles, so the timing works.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mountCounter.register();
      final scannerCount = ref.read(scannerMountCountProvider);
      AppLogging.connection(
        'SCANNER: initState - isOnboarding=${widget.isOnboarding}, '
        'isInline=${widget.isInline}, hashCode=$hashCode, '
        'mountCount=$scannerCount',
      );
      AppLogging.connection(
        'SCANNER_ROOT_ENTERED hashCode=$hashCode '
        'isOnboarding=${widget.isOnboarding} '
        'isInline=${widget.isInline} '
        'mountCount=$scannerCount',
      );
      if (scannerCount > 1) {
        AppLogging.connection(
          'SCANNER_NAV_SUPPRESSED_DUPLICATE hashCode=$hashCode '
          'mountCount=$scannerCount - waiting for siblings to dispose',
        );
      }
    });

    // Check if we're being shown because auto-reconnect failed
    // In that case, we should immediately show the "device not found" banner
    final autoReconnectState = ref.read(autoReconnectStateProvider);
    final deviceState = ref.read(conn.deviceConnectionProvider);

    // Check if pairing was invalidated (factory reset, device replaced, etc.)
    // Show the pairing hint immediately so user knows to forget in Bluetooth settings
    if (deviceState.isTerminalInvalidated) {
      AppLogging.connection('SCANNER: Shown after pairing invalidation');
      AppErrorHandler.addBreadcrumb('Scanner: pairing invalidation detected');
      _showPairingInvalidationHint = true;
    } else if (autoReconnectState == AutoReconnectState.failed &&
        deviceState.reason == conn.DisconnectReason.authFailed) {
      // PIN/auth failure during auto-reconnect - the device was found and
      // BLE-connected but protocol configuration timed out (likely because
      // the system pairing/PIN dialog wasn't shown during background
      // reconnect). Show the same guidance as pairing invalidation so the
      // user knows to forget the device in Bluetooth settings and re-pair.
      AppLogging.connection(
        'SCANNER: Shown after auto-reconnect PIN/auth failure',
      );
      AppErrorHandler.addBreadcrumb('Scanner: auth failure detected');
      _showPairingInvalidationHint = true;
      _errorMessage = context.l10n.scannerAuthFailedError;
    } else if (autoReconnectState == AutoReconnectState.failed &&
        deviceState.reason == conn.DisconnectReason.deviceNotFound) {
      AppLogging.connection(
        'SCANNER: Shown after auto-reconnect failed with deviceNotFound',
      );
      // Get saved device name to show in banner
      ref.read(settingsServiceProvider.future).then((settings) {
        if (mounted) {
          setState(() {
            _savedDeviceNotFoundName =
                settings.lastDeviceName ??
                'Your saved device'; // lint-allow: hardcoded-string
            _savedDeviceNotFoundType = transportTypeFromString(
              settings.lastDeviceType,
            );
          });
        }
      });
    }

    // Check if we're shown because auto-reconnect is disabled (but user has paired before)
    // This happens when user explicitly disabled auto-reconnect in settings
    if (!widget.isOnboarding && !widget.isInline) {
      ref.read(settingsServiceProvider.future).then((settings) {
        if (mounted &&
            !settings.autoReconnect &&
            settings.lastDeviceId != null) {
          AppLogging.connection(
            'SCANNER: Shown because auto-reconnect is disabled',
          );
          setState(() {
            _showAutoReconnectDisabledHint = true;
            _savedDeviceName = settings.lastDeviceName;
          });
        }
      });
    }

    // Pairing-invalidation safety net for the connecting overlay.
    // When apple-code 14 surfaces through the transport state listener
    // (rather than the Scanner's own catch in `_connectToDevice`),
    // `_connecting` is left at true and the overlay stays forever.
    // This listener catches the resulting pairedDeviceInvalidated
    // transition and clears the overlay.
    _pairingInvalidationSafetySub = ref
        .listenManual<conn.DeviceConnectionState2>(
          conn.deviceConnectionProvider,
          (previous, next) {
            if (!mounted) return;
            if (!_connecting) return;
            if (next.isTerminalInvalidated &&
                (previous == null || !previous.isTerminalInvalidated)) {
              AppLogging.connection(
                'SCANNER_CONNECTING_RESET reason=pairing_invalidated',
              );
              safeSetState(() {
                _connecting = false;
                _autoReconnecting = false;
                _showPairingInvalidationHint = true;
              });
            }
          },
        );

    // Mirror onboarding-flow terminal states into the connecting
    // overlay. With the coordinator owning post-tap navigation, the
    // overlay now follows coordinator state instead of being
    // implicitly cleared by widget unmount.
    _onboardingFlowOverlaySub = ref.listenManual<MeshtasticOnboardingState>(
      meshtasticOnboardingFlowProvider,
      (previous, next) {
        if (!mounted) return;
        if (!_connecting) return;
        if (!next.isTerminal) return;
        if (previous != null && previous.isTerminal) return;
        AppLogging.connection(
          'SCANNER_OVERLAY: cleared reason=onboarding_${next.phase.name}',
        );
        safeSetState(() {
          _connecting = false;
          _autoReconnecting = false;
          if (next is OnboardingPairingInvalidated) {
            _showPairingInvalidationHint = true;
          }
        });
      },
    );

    // Defer BLE-triggering work (scan / auto-reconnect) to a post-frame
    // callback. This prevents a cosmetic duplicate-Scanner issue that occurs
    // during manual disconnect and factory reset:
    //
    //   1. setNeedsScanner() synchronously causes the OLD _AppRouter to
    //      rebuild, swapping AppRootShell → ScannerScreen #1 (initState runs)
    //   2. pushNamedAndRemoveUntil('/app', ...) creates a NEW _AppRouter
    //      which also mounts ScannerScreen #2 (initState runs)
    //   3. ScannerScreen #1 is disposed moments later when old routes are
    //      removed - but its initState already ran
    //
    // By deferring the scan start to a post-frame callback, Scanner #1 is
    // disposed before the callback fires (mounted == false → no-op), so
    // only Scanner #2 starts BLE operations. The synchronous state reads
    // above (hints, pairing invalidation) are harmless and stay in initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeStartScanWork();
    });
  }

  /// Promotes this Scanner to "active" if (a) it's the only Scanner
  /// alive and (b) it hasn't already started its work. Safe to call
  /// repeatedly - the [_scanWorkStarted] latch makes subsequent calls
  /// no-op. Called from initState's post-frame callback and from the
  /// [_scannerCountSub] listener whenever sibling scanners dispose.
  void _maybeStartScanWork() {
    if (!mounted || _scanWorkStarted) return;
    final count = ref.read(scannerMountCountProvider);
    if (count > 1) {
      AppLogging.connection(
        'SCANNER: deferring scan start hashCode=$hashCode '
        'mountCount=$count (waiting for siblings to dispose)',
      );
      return;
    }
    _scanWorkStarted = true;
    AppLogging.connection(
      'SCANNER: lone-survivor activation hashCode=$hashCode',
    );
    if (widget.isOnboarding || widget.isInline) {
      AppLogging.connection(
        'SCANNER: Onboarding/inline mode - starting manual scan',
      );
      _startScan();
    } else {
      AppLogging.connection('SCANNER: Normal mode - trying auto-reconnect');
      _tryAutoReconnect();
    }
  }

  @override
  void dispose() {
    AppLogging.connection(
      'SCANNER: dispose hashCode=$hashCode _connecting=$_connecting',
    );
    _rescanTimer?.cancel();
    _backgroundReconnectSub?.close();
    _disconnectSub?.close();
    _meshCoreDisconnectSub?.close();
    _pairingInvalidationSafetySub?.close();
    _onboardingFlowOverlaySub?.close();
    // Cancel the watchdog. Once we're disposing, the timer can't usefully
    // resolve any in-flight connect attempt anyway.
    _manualConnectTimeout?.cancel();
    _manualConnectTimeout = null;
    // If our manual connect session was still in flight when this
    // Scanner closes, clear the latch via the session-aware helper.
    // The helper logs MANUAL_CONNECT_CLEAR_SKIPPED_STALE_SESSION and
    // bails if the user has since tapped another device on a fresh
    // Scanner mount (incrementing the session counter).
    if (_activeManualSession != null) {
      try {
        _clearManualConnectIfCurrent(_activeManualSession!, reason: 'dispose');
      } catch (_) {
        // ref may be invalid if container is already disposing - ignore
      }
    }
    // Close the lifecycle-counter subscription before unregister so we
    // don't accidentally re-enter `_maybeStartScanWork` while disposing.
    try {
      _scannerCountSub?.close();
    } catch (_) {
      // Subscription may be invalid if the underlying container is
      // already torn down - safe to ignore during dispose.
    }
    _scannerCountSub = null;

    // Resume auto-reconnect if WE were the one driving the scan. Use
    // the captured notifier reference (taken at initState) so we don't
    // depend on `ref.read` working during widget teardown. Defer the
    // actual state write via Future.microtask so the mutation happens
    // AFTER BuildOwner.finalizeTree completes - writing state during
    // finalize trips Riverpod's "Tried to modify a provider while the
    // widget tree was building" assertion (Crashlytics
    // 88594eb858cbccdc06d041dc0fcbbafe). Capturing the notifier above
    // protects against ref invalidation; this microtask hop protects
    // against the separate "no provider mutations during finalize"
    // rule.
    if (_scanWorkStarted) {
      final notifier = _manualScanNotifier;
      Future.microtask(() => notifier.setActive(false));
      AppLogging.connection(
        'BLE_SCAN_AUTORECONNECT_RESUMED reason=scanner_dispose',
      );
    }
    // Always unregister via the captured notifier - no `ref.read` here,
    // so this can't silently fail and inflate the counter into a phantom.
    // Same microtask-defer treatment as the setActive(false) call above:
    // mutating a NotifierProvider's state during BuildOwner.finalizeTree
    // trips Riverpod's "Tried to modify a provider while the widget
    // tree was building" assertion (Crashlytics 88594eb858cbccdc06d041dc0fcbbafe).
    // The single-microtask delay is invisible to the next-frame
    // mount check - by the time _AppRouter or a pushNamed callsite
    // reads the count, the decrement has landed.
    final mountCounter = _mountCounter;
    Future.microtask(mountCounter.unregister);
    AppLogging.connection(
      'SCANNER: dispose - hashCode=$hashCode '
      'scanWorkStarted=$_scanWorkStarted',
    );
    super.dispose();
  }

  /// Listens for the background reconnect to reach a terminal state
  /// (success or failed) so the Scanner can react without running its
  /// own duplicate scan.
  /// Listens for the transport to finish disconnecting so we can start
  /// scanning. This is needed when the user taps Disconnect in the device
  /// sheet - the Scanner may initialize before the transport is fully
  /// torn down (the disconnect is async). Once we see disconnected state,
  /// we start the normal scan flow.
  void _listenForDisconnectCompletion() {
    final initialMeshtastic = ref.read(conn.deviceConnectionProvider);
    final initialMeshCore = ref
        .read(meshCoreConnectionStateProvider)
        .asData
        ?.value;
    // `lastDeviceId` carries a protocol prefix (`meshcore-tcp:`,
    // `meshcore-ble:`, or none for Meshtastic). That tells us which
    // protocol owned the session that just ended, so we can apply
    // `fireImmediately: true` ONLY to the matching listener.
    //
    // Why this matters: `meshCoreConnectionStateProvider` defaults to
    // `disconnected` for sessions that were never MeshCore, so firing
    // immediately on its registered value would race past a
    // legitimately-still-tearing-down Meshtastic transport.
    final settingsAsync = ref.read(settingsServiceProvider);
    final lastDeviceId = settingsAsync.asData?.value.lastDeviceId;
    final lastWasMeshCore =
        lastDeviceId != null &&
        savedDeviceIsMeshCore(
          lastDeviceId,
          settingsAsync.asData?.value.lastDeviceProtocol,
        );
    AppLogging.connection(
      'SCANNER: _listenForDisconnectCompletion registering - '
      'initial meshtasticState=${initialMeshtastic.state}, '
      'initial meshCoreState=$initialMeshCore, '
      'lastDeviceId=$lastDeviceId, lastWasMeshCore=$lastWasMeshCore',
    );

    // Local guard so the two fire-immediately/transition listeners
    // below don't BOTH trigger _startScan if both end up matching at
    // the same instant. Closure-captured per registration.
    var fired = false;

    void onDone(String source) {
      if (fired) {
        AppLogging.connection(
          'SCANNER: onDone duplicate ignored (source=$source)',
        );
        return;
      }
      fired = true;
      AppLogging.connection(
        'SCANNER: Transport disconnect completed (source=$source) '
        '- starting scan',
      );
      _disconnectSub?.close();
      _disconnectSub = null;
      _meshCoreDisconnectSub?.close();
      _meshCoreDisconnectSub = null;
      if (!mounted) return;
      _startScan();
    }

    // Meshtastic-flavoured disconnect listener. Fire-immediately is
    // only enabled when the last session was a Meshtastic one - that
    // way an already-disconnected Meshtastic provider triggers a scan
    // start immediately, but a stale-connected Meshtastic provider on
    // a MeshCore session doesn't pretend to be a disconnect signal.
    _disconnectSub?.close();
    _disconnectSub = ref.listenManual<conn.DeviceConnectionState2>(
      conn.deviceConnectionProvider,
      (previous, next) {
        AppLogging.connection(
          'SCANNER: meshtastic listener fired - '
          'prev=${previous?.state}, next=${next.state}',
        );
        if (next.state == conn.DevicePairingState.disconnected ||
            next.state == conn.DevicePairingState.neverPaired) {
          onDone('meshtastic_provider');
        }
      },
      fireImmediately: !lastWasMeshCore,
    );

    // MeshCore-flavoured disconnect listener. Fire-immediately is
    // enabled only when the last session was a MeshCore one. For a
    // Meshtastic session, the MeshCore provider defaults to
    // `disconnected` and would otherwise race past Meshtastic's real
    // teardown.
    _meshCoreDisconnectSub?.close();
    _meshCoreDisconnectSub = ref.listenManual<AsyncValue<MeshConnectionState>>(
      meshCoreConnectionStateProvider,
      (previous, next) {
        final state = next.asData?.value;
        AppLogging.connection(
          'SCANNER: meshcore listener fired - '
          'prev=${previous?.asData?.value}, next=$state',
        );
        if (state == MeshConnectionState.disconnected) {
          onDone('meshcore_provider');
        }
      },
      fireImmediately: lastWasMeshCore,
    );
  }

  void _listenForBackgroundReconnectOutcome() {
    _backgroundReconnectSub?.close();
    _backgroundReconnectSub = ref.listenManual<AutoReconnectState>(
      autoReconnectStateProvider,
      (previous, next) {
        AppLogging.connection(
          'SCANNER: Background reconnect state changed: $previous -> $next',
        );
        // The auto-reconnect manager resets the state to idle the moment
        // the link comes up, before the session has finished: that idle
        // is the background reconnect succeeding, not giving up.
        final linkUp =
            next == AutoReconnectState.idle &&
            ref.read(transportProvider).isConnected;
        if (next == AutoReconnectState.success || linkUp) {
          _backgroundReconnectSub?.close();
          _backgroundReconnectSub = null;
          AppLogging.connection(
            'SCANNER: Background reconnect reached the radio ($next) - '
            'navigating to main',
          );
          if (!mounted) return;
          _leaveForLiveConnection();
        } else if (next == AutoReconnectState.failed ||
            next == AutoReconnectState.idle) {
          _backgroundReconnectSub?.close();
          _backgroundReconnectSub = null;
          AppLogging.connection(
            'SCANNER: Background reconnect finished ($next) - '
            'falling through to manual scan',
          );
          if (!mounted) return;
          safeSetState(() {
            _autoReconnecting = false;
          });
          _startScan();
        }
      },
    );
  }

  // Leaves the Scanner for a connection that is live or still settling:
  // through the app router when it shows the Scanner for needsScanner,
  // otherwise back to the screen below.
  void _leaveForLiveConnection() {
    final appState = ref.read(appInitProvider);
    if (appState == AppInitState.needsScanner) {
      ref.read(appInitProvider.notifier).setReady();
    } else if (!widget.isInline) {
      _navigateToMain();
    }
  }

  // A background attempt that did not find the radio holds the
  // auto-reconnect state at scanning through each retry wait, while the
  // adapter sits unused. Stop the cycle so the manual scan can start
  // rather than the user waiting it out. An attempt that is still
  // scanning or connecting is left alone.
  void _stopIdleBackgroundRetry() {
    if (!mounted || _backgroundReconnectSub == null) return;
    final notifier = ref.read(conn.deviceConnectionProvider.notifier);
    if (!notifier.backgroundRetryPending) return;
    AppLogging.connection(
      'SCANNER: background reconnect is waiting to retry - '
      'stopping it for the manual scan',
    );
    notifier.cancelAutoReconnect();
  }

  /// Navigate to main app after successful connection.
  /// If Scanner was pushed on top of MainShell (e.g. from the
  /// TopStatusBanner "Connect" button), just pop back - MainShell
  /// will rebuild with the connected state automatically. If Scanner
  /// is the root route (pushed via /app after disconnect), set
  /// appInit to initialized so _AppRouter shows MainShell.
  void _navigateToMain() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      AppLogging.connection(
        'SCANNER: Popping back to previous screen (pushed from banner/route)',
      );
      navigator.pop();
    } else {
      AppLogging.connection(
        'SCANNER: At root - setting appInit to initialized for _AppRouter',
      );
      ref.read(appInitProvider.notifier).setInitialized();
    }
  }

  Future<void> _tryAutoReconnect() async {
    // Capture providers BEFORE any await.
    // Scan uses `bleScanTransportProvider`, not `transportProvider`:
    // after a TCP session the active transport type is still `network`,
    // so `transportProvider.scan()` would return an empty stream and
    // BLE discovery would appear broken. The dedicated BLE scan
    // transport is decoupled from the session transport type.
    final autoReconnectState = ref.read(autoReconnectStateProvider);
    final deviceState = ref.read(conn.deviceConnectionProvider);
    final userDisconnected = ref.read(userDisconnectedProvider);
    final settingsFuture = ref.read(settingsServiceProvider.future);
    final transport = ref.read(bleScanTransportProvider);
    // Diagnostic: capture MeshCore state too. A MeshCore disconnect
    // does not transition the Meshtastic deviceConnectionProvider, so
    // logging only one side hides which protocol the user was on.
    final meshCoreStateAsync = ref.read(meshCoreConnectionStateProvider);
    final meshCoreState = meshCoreStateAsync.asData?.value;

    AppLogging.connection(
      'SCANNER: _tryAutoReconnect entry - '
      'autoReconnectState=$autoReconnectState, '
      'meshtasticState=${deviceState.state}, '
      'meshtasticReason=${deviceState.reason}, '
      'meshCoreState=$meshCoreState, '
      'userDisconnected=$userDisconnected, '
      'transportRuntimeType=${transport.runtimeType}',
    );

    // CRITICAL: If a device is already connected or configuring, do NOT
    // scan or do BLE cleanup - that would disconnect the active connection
    // and create a cascade of reconnect cycles. This can happen when the
    // router shows the scanner while a connection is already live (e.g.
    // settings.lastDeviceId is null but the device is paired in memory).
    //
    // EXCEPTION: If the user explicitly disconnected (userDisconnected flag
    // is true), the transport disconnect may still be in flight when Scanner
    // initializes. In that case do NOT redirect to main - the user wants
    // to be here. The device state will transition to disconnected shortly;
    // just fall through and let _startScan() handle it once the transport
    // finishes tearing down.
    if ((deviceState.isConnected ||
            deviceState.state == conn.DevicePairingState.configuring) &&
        !userDisconnected) {
      AppLogging.connection(
        'SCANNER: gate=block_navigate_to_main TRIPPED - '
        'meshtasticState=${deviceState.state}, userDisconnected=false',
      );
      _leaveForLiveConnection();
      return;
    }

    // If user disconnected but transport hasn't finished yet, wait for it
    // before starting a scan (scanning while connected causes BLE errors).
    if (userDisconnected &&
        (deviceState.isConnected ||
            deviceState.state == conn.DevicePairingState.configuring)) {
      AppLogging.connection(
        'SCANNER: gate=wait_for_disconnect TRIPPED - '
        'meshtasticState=${deviceState.state}, meshCoreState=$meshCoreState, '
        'registering listener for disconnect completion',
      );
      _listenForDisconnectCompletion();
      return;
    }

    // CRITICAL: If the background reconnect (autoReconnectManagerProvider →
    // _performReconnect) is already scanning or connecting, do NOT start a
    // duplicate scan from the Scanner. Running two concurrent BLE scans
    // (one from _performReconnect's FlutterBluePlus.startScan and one from
    // Scanner's transport.scan) causes BLE contention, interleaved results,
    // and connection failures. Instead, show the "Reconnecting..." state and
    // let the background reconnect finish. The Scanner will react to the
    // autoReconnectState changing to success (navigate to main) or failed
    // (fall through to manual scan).
    if (autoReconnectState == AutoReconnectState.scanning ||
        autoReconnectState == AutoReconnectState.connecting) {
      AppLogging.connection(
        'SCANNER: gate=defer_to_background_reconnect TRIPPED - '
        'autoReconnectState=$autoReconnectState',
      );
      AppErrorHandler.addBreadcrumb(
        'Scanner: deferred to background reconnect ($autoReconnectState)', // lint-allow: hardcoded-string
      );
      safeSetState(() {
        _autoReconnecting = true;
      });
      // Listen for background reconnect outcome - when it completes or
      // fails, we either navigate away or fall through to manual scan.
      _listenForBackgroundReconnectOutcome();
      final inFlight = ref
          .read(conn.deviceConnectionProvider.notifier)
          .backgroundConnectionInFlight;
      if (inFlight == null) {
        _stopIdleBackgroundRetry();
      } else {
        // The attempt's own callers handle its errors; only its end
        // matters here.
        inFlight.whenComplete(_stopIdleBackgroundRetry).ignore();
      }
      return;
    }

    if (autoReconnectState == AutoReconnectState.failed) {
      AppLogging.connection(
        'SCANNER: gate=auto_reconnect_failed TRIPPED - '
        'falling through to _startScan',
      );
      _startScan();
      return;
    }

    // CRITICAL: Check the global userDisconnected flag
    if (userDisconnected) {
      AppLogging.connection(
        'SCANNER: gate=user_disconnected_flag TRIPPED - '
        'falling through to _startScan',
      );
      _startScan();
      return;
    }

    // If user manually disconnected, don't auto-reconnect - just show scanner
    if (deviceState.reason == conn.DisconnectReason.userDisconnected) {
      AppLogging.connection(
        'SCANNER: gate=meshtastic_disconnect_reason_user TRIPPED - '
        'falling through to _startScan',
      );
      _startScan();
      return;
    }

    // Wait for settings service to initialize
    final SettingsService settingsService;
    try {
      settingsService = await settingsFuture;
    } catch (e) {
      AppLogging.connection('SCANNER: Failed to load settings service: $e');
      _startScan();
      return;
    }

    // Check if auto-reconnect is enabled
    if (!settingsService.autoReconnect) {
      AppLogging.connection('SCANNER: Auto-reconnect disabled in settings');
      _startScan();
      return;
    }

    final lastDeviceId = settingsService.lastDeviceId;
    final lastDeviceType = settingsService.lastDeviceType;
    final lastDeviceName = settingsService.lastDeviceName;

    _updateSavedDeviceMeta(
      savedDeviceId: lastDeviceId,
      savedDeviceName: lastDeviceName,
      savedDeviceType: _transportTypeFromString(lastDeviceType),
      savedDeviceProtocol: settingsService.lastDeviceProtocol,
    );

    if (lastDeviceId == null || lastDeviceType == null) {
      AppLogging.connection('SCANNER: No saved device, starting scan');
      _startScan();
      return;
    }

    if (!mounted) return;

    final run = ++_autoReconnectRun;
    safeSetState(() {
      _autoReconnecting = true;
    });

    AppLogging.connection(
      'SCANNER: Auto-reconnect looking for device $lastDeviceId ($lastDeviceType)',
    );

    try {
      // NOTE: Don't clear userDisconnected flag here - only clear it when user
      // explicitly taps on a device to connect in _connect()

      // Start scanning to find the last device
      final scanStream = transport.scan(timeout: const Duration(seconds: 5));
      DeviceInfo? lastDevice;

      await for (final device in scanStream) {
        if (!mounted || run != _autoReconnectRun) break;
        AppLogging.connection(
          'SCANNER: Auto-reconnect found ${device.id} (looking for $lastDeviceId)',
        );
        if (device.id == lastDeviceId) {
          // Use stored name if scan didn't provide one
          if (device.name.isEmpty || device.name == 'Unknown') {
            lastDevice = DeviceInfo(
              id: device.id,
              name: lastDeviceName ?? device.name,
              type: device.type,
              rssi: device.rssi,
            );
          } else {
            lastDevice = device;
          }
          break;
        }
      }

      if (!mounted || run != _autoReconnectRun) return;

      if (lastDevice != null) {
        AppLogging.connection(
          'SCANNER: Auto-reconnect device found, connecting...',
        );
        // The onboarding coordinator owns the exit from the Scanner after
        // a successful connect, for this path as for a tap. Without the
        // hand-off the session comes up behind the overlay and the
        // Scanner never leaves.
        ref.read(meshtasticOnboardingFlowProvider.notifier).connect(lastDevice);
        await _connectToDevice(lastDevice, isAutoReconnect: true);
      } else {
        AppLogging.connection(
          'SCANNER: Auto-reconnect device not found, starting regular scan',
        );
        // Device not found, start regular scan and show info message
        safeSetState(() {
          _autoReconnecting = false;
          _savedDeviceNotFoundName =
              lastDeviceName ??
              'your saved device'; // lint-allow: hardcoded-string
          _savedDeviceNotFoundType = _savedDeviceTransportType;
        });
        _startScan();
      }
    } catch (e) {
      AppLogging.connection('SCANNER: Auto-reconnect failed: $e');
      if (run != _autoReconnectRun) return;
      safeSetState(() {
        _autoReconnecting = false;
      });
      if (mounted) _startScan();
    }
  }

  // Cancel on the Meshtastic connecting overlay, for a tapped radio and
  // for an auto-reconnect alike.
  //
  // The auto-reconnect overlay is shown for the Scanner's own attempt and,
  // more often, for the background reconnect that was already running
  // when the Scanner opened. Clearing the overlay alone leaves that
  // background attempt scanning and retrying, and while it holds the
  // adapter the manual scan is blocked or contended, so the screen comes
  // back with no Bluetooth list at all. The authoritative cancel stops the
  // scan, drops the link, idles the reconnect state and latches
  // userDisconnected so nothing re-arms it; the manual scan starts once
  // that has settled. The Scanner's in-flight connect is superseded
  // through the attempt counter, and the onboarding flow leaves
  // connecting so a later link to that radio cannot promote it.
  Future<void> _cancelConnecting() async {
    AppLogging.connection(
      'SCANNER_CONNECT_CANCEL_TAPPED autoReconnecting=$_autoReconnecting',
    );
    _backgroundReconnectSub?.close();
    _backgroundReconnectSub = null;
    _autoReconnectRun++;
    _connectAttempt++;
    final manualSession = _activeManualSession;
    if (manualSession != null) {
      _clearManualConnectIfCurrent(manualSession, reason: 'cancelled');
    }
    final flow = ref.read(meshtasticOnboardingFlowProvider.notifier);
    if (ref.read(meshtasticOnboardingFlowProvider) is OnboardingConnecting) {
      flow.cancel(reason: 'scanner_cancel');
    }
    final notifier = ref.read(conn.deviceConnectionProvider.notifier);
    safeSetState(() {
      _connecting = false;
      _autoReconnecting = false;
    });
    await notifier.userCancelAutoReconnect();
    if (!mounted) return;
    await _startScan();
  }

  /// Start a BLE scan.
  ///
  /// [isRescan] - when true this is an automatic background rescan:
  ///   • the device list is NOT cleared (cumulative discovery)
  ///   • aggressive BLE cleanup is skipped (already done on first scan)
  ///   • saved-device metadata is not reloaded
  Future<void> _startScan({bool isRescan = false}) async {
    _rescanTimer?.cancel();

    if (!mounted) return;

    if (_scanning) {
      AppLogging.connection('SCANNER: _startScan called but already scanning');
      return;
    }

    // CRITICAL: Don't scan or do BLE cleanup if a device is already
    // connected and the user did NOT explicitly disconnect to scan. The
    // aggressive cleanup (stopScan, system device disconnect) can
    // destroy an active connection and trigger a cascade of auto-
    // reconnect cycles. When the user explicitly disconnected, we
    // proceed even if the transport hasn't fully settled - the manual
    // scan owns the BLE adapter for the duration of the session.
    final conn.DeviceConnectionState2 currentDeviceState;
    final bool userJustDisconnected;
    final Future<SettingsService> settingsFuture;
    final DeviceTransport transport;
    final bool showAllDevices;
    try {
      currentDeviceState = ref.read(conn.deviceConnectionProvider);
    } on StateError {
      // ProviderScope may be gone during widget tree teardown (e.g. Timer
      // fires between mounted check and element detach). Safe to bail.
      return;
    }
    final userDisconnectedFlag = ref.read(userDisconnectedProvider);
    if ((currentDeviceState.isConnected ||
            currentDeviceState.state == conn.DevicePairingState.configuring) &&
        !userDisconnectedFlag) {
      AppLogging.connection(
        'SCANNER: _startScan BLOCKED - device already '
        '${currentDeviceState.state}, userDisconnected=false, '
        'skipping destructive BLE cleanup',
      );
      return;
    }
    if ((currentDeviceState.isConnected ||
            currentDeviceState.state == conn.DevicePairingState.configuring) &&
        userDisconnectedFlag) {
      AppLogging.connection(
        'SCANNER: _startScan PROCEEDING DESPITE STALE STATE - '
        'device=${currentDeviceState.state}, userDisconnected=true '
        '(manual scan owns the adapter)',
      );
    }

    // Manual scan is now imminent - suppress background auto-reconnect.
    // Cleared in `dispose()` and in `_finishScan()` so a tear-down or
    // natural completion lets background reconnect resume.
    ref.read(manualScanActiveProvider.notifier).setActive(true);
    AppLogging.connection(
      'BLE_SCAN_AUTORECONNECT_SUPPRESSED reason=manual_scan_starting',
    );

    // Capture providers BEFORE any await. Scan binds to the dedicated
    // BLE scan transport - see `bleScanTransportProvider` docs - so a
    // session-transport pinned to `network` (e.g. after a TCP
    // disconnect) does not silently convert the BLE scan into an
    // empty NetworkTransport.scan() stream.
    try {
      userJustDisconnected = ref.read(userDisconnectedProvider);
      settingsFuture = ref.read(settingsServiceProvider.future);
      transport = ref.read(bleScanTransportProvider);
      showAllDevices = ref.read(showAllBleDevicesProvider);
    } on StateError {
      return;
    }
    AppLogging.connection(
      'SCANNER: Starting 10s scan... '
      '(isRescan=$isRescan, userJustDisconnected=$userJustDisconnected)',
    );

    // Get saved device info before scan to check if it was found afterward
    if (!isRescan) {
      try {
        final settingsService = await settingsFuture;
        _updateSavedDeviceMeta(
          savedDeviceId: settingsService.lastDeviceId,
          savedDeviceName: settingsService.lastDeviceName,
          savedDeviceType: _transportTypeFromString(
            settingsService.lastDeviceType,
          ),
          savedDeviceProtocol: settingsService.lastDeviceProtocol,
        );
      } catch (e) {
        AppLogging.connection('SCANNER: Failed to load saved device info: $e');
      }
    }

    safeSetState(() {
      _scanning = true;
      if (!isRescan) {
        _devices.clear();
        _deviceLastSeenCycle.clear();
        _firstHeardOrder.clear();
        _hasCompletedScan = false;
        AppLogging.connection('BLE_SCAN_CLEARED reason=fresh_scan');
      }
      // NOTE: do NOT clear `_errorMessage` or `_showPairingInvalidationHint`
      // here. These cards (the red "phone removed stored pairing info" error
      // and the purple "Bluetooth pairing was removed - forget in Settings"
      // hint) carry critical context the user must act on (forget+re-pair in
      // iOS Settings). Earlier behavior wiped them at the start of every
      // rescan, replacing them with a transient "Scanning for nearby
      // devices" banner - making the user lose the recovery instructions.
      // Both cards now stay until the user explicitly dismisses via X.
    });
    AppLogging.connection('BLE_SCAN_STARTED transport=ble isRescan=$isRescan');

    try {
      // On the first scan (not a rescan), perform aggressive BLE cleanup to
      // handle devices that were just disconnected from another app (like
      // Meshtastic). Rescans skip this entirely - the BLE stack is already
      // in a clean state and we just need a fresh discovery pass.
      if (!isRescan) {
        AppLogging.connection('SCANNER: Aggressive BLE cleanup starting...');

        // 1. Wait for any active scans to fully complete BEFORE stopping
        if (userJustDisconnected) {
          try {
            final isCurrentlyScanning = await FlutterBluePlus.isScanning.first;
            if (isCurrentlyScanning) {
              AppLogging.connection(
                'SCANNER: Active scan detected, waiting for it to complete...',
              );
              await FlutterBluePlus.isScanning
                  .firstWhere((scanning) => !scanning)
                  .timeout(
                    const Duration(seconds: 6),
                    onTimeout: () {
                      AppLogging.connection(
                        'SCANNER: Timeout waiting for scan, forcing stop',
                      );
                      return false;
                    },
                  );
              AppLogging.connection(
                'SCANNER: Previous scan completed naturally',
              );
              await Future.delayed(const Duration(milliseconds: 500));
            }
          } catch (e) {
            AppLogging.connection(
              'SCANNER: Error waiting for scan completion: $e',
            );
          }
        }

        // 2. Now stop any lingering scan state
        try {
          await FlutterBluePlus.stopScan();
          AppLogging.connection('SCANNER: Stopped existing scan');
        } catch (e) {
          AppLogging.connection('SCANNER: stopScan error (ignoring): $e');
        }

        // 3. Clean up ALL system devices if user just disconnected
        if (userJustDisconnected) {
          AppLogging.connection(
            'SCANNER: User just disconnected - cleaning all system devices',
          );
          try {
            final systemDevices = await meshSystemDevices();
            for (final device in systemDevices) {
              try {
                if (defaultTargetPlatform == TargetPlatform.android) {
                  await device.clearGattCache();
                }
                if (device.isConnected) {
                  await device.disconnect();
                }
              } catch (e) {
                // Ignore individual device errors
              }
            }
            AppLogging.connection(
              'SCANNER: Cleaned ${systemDevices.length} system devices',
            );
          } catch (e) {
            AppLogging.connection('SCANNER: System devices cleanup error: $e');
          }
        }

        // 4. Try to disconnect any stale connections to our saved device
        if (_savedDeviceId != null) {
          try {
            final systemDevices = await meshSystemDevices();
            for (final device in systemDevices) {
              if (device.remoteId.toString() == _savedDeviceId) {
                AppLogging.connection(
                  'SCANNER: Found saved device in system devices, '
                  'forcing cleanup...',
                );
                try {
                  if (defaultTargetPlatform == TargetPlatform.android) {
                    await device.clearGattCache();
                    AppLogging.connection(
                      'SCANNER: Cleared GATT cache (Android)',
                    );
                  }
                  await device.disconnect();
                  AppLogging.connection(
                    'SCANNER: Disconnected stale connection to saved device',
                  );
                } catch (e) {
                  AppLogging.connection(
                    'SCANNER: Cleanup error (ignoring): $e',
                  );
                }
              }
            }

            if (defaultTargetPlatform == TargetPlatform.android) {
              try {
                final bondedDevices = await FlutterBluePlus.bondedDevices;
                for (final device in bondedDevices) {
                  if (device.remoteId.toString() == _savedDeviceId) {
                    AppLogging.connection(
                      'SCANNER: Found saved device in bonded devices, '
                      'cleaning up...',
                    );
                    try {
                      await device.clearGattCache();
                      if (device.isConnected) {
                        await device.disconnect();
                      }
                      AppLogging.connection(
                        'SCANNER: Cleaned up bonded device',
                      );
                    } catch (e) {
                      AppLogging.connection(
                        'SCANNER: Bonded device cleanup error (ignoring): $e',
                      );
                    }
                  }
                }
              } catch (e) {
                AppLogging.connection(
                  'SCANNER: bondedDevices error (ignoring): $e',
                );
              }
            }
          } catch (e) {
            AppLogging.connection(
              'SCANNER: systemDevices error (ignoring): $e',
            );
          }
        }

        // 5. Wait for BLE subsystem to fully reset
        int resetDelay = defaultTargetPlatform == TargetPlatform.android
            ? 1500
            : 1000;
        if (userJustDisconnected) {
          resetDelay += 1000;
          AppLogging.connection(
            'SCANNER: User just disconnected, adding extra delay',
          );
        }
        AppLogging.connection(
          'SCANNER: Waiting ${resetDelay}ms for BLE to fully reset...',
        );
        await Future.delayed(Duration(milliseconds: resetDelay));

        if (!mounted) {
          AppLogging.connection('SCANNER: Widget unmounted during delay');
          return;
        }
      } // end if (!isRescan)

      AppLogging.connection(
        'SCANNER: Starting transport.scan(scanAll: $showAllDevices)...',
      );
      final scanStream = transport.scan(
        timeout: const Duration(seconds: 10),
        scanAll: showAllDevices,
      );
      // Only completed cycles count towards removal: a cycle that ends in
      // an error does not advance the number, so its sightings carry over
      // to the next one.
      final cycle = _scanCycle + 1;

      await for (final device in scanStream) {
        if (!mounted) {
          AppLogging.connection('SCANNER: Widget unmounted during scan');
          break;
        }
        AppLogging.connection(
          'SCANNER: Found device ${device.id} (${device.name})',
        );
        safeSetState(() {
          // Transport-aware dedupe: `DeviceInfo.==` matches `(id, type)`.
          // Two devices with the same `id` but different transports
          // (e.g. a saved network device and a freshly-scanned BLE one)
          // remain distinct entries.
          final index = _devices.indexWhere((d) => d == device);
          if (index >= 0) {
            _devices[index] = device;
          } else {
            _devices.add(device);
          }
          _firstHeardOrder.putIfAbsent(device, () => _firstHeardOrder.length);
          _deviceLastSeenCycle[device] = cycle;
        });
      }
      _scanCycle = cycle;
      if (mounted) {
        final before = _devices.length;
        safeSetState(() {
          pruneUnseenScannerDevices(_devices, _deviceLastSeenCycle, cycle);
        });
        if (_devices.length != before) {
          AppLogging.connection(
            'SCANNER: dropped ${before - _devices.length} devices not seen '
            'for $scannerMissedCyclesBeforeRemoval scan cycles',
          );
        }
      }
      AppLogging.connection(
        'SCANNER: Scan stream completed, found ${_devices.length} devices',
      );

      // A completed scan cycle proves the OS scanner accepted our
      // registration again - clear the scan-failure recovery card and
      // reset the rescan backoff to the normal cadence.
      _scanFailureStreak = 0;
      _hasCompletedScan = true;
      _logScanOutcome(_devices.isEmpty ? 'empty' : 'found');
      if (mounted && _scanStackFailureKind != null) {
        AppLogging.connection(
          'SCANNER_SCAN_FAILURE_CLEARED reason=successful_scan',
        );
        safeSetState(() {
          _scanStackFailureKind = null;
        });
      }

      // A successful scan proves the BLE adapter is alive AND the app
      // has permission to use it. Clear any BLE-state error banner
      // that a PRIOR scan attempt set (transient init wedge,
      // user-toggled-off recovery, permission re-granted from
      // Settings, etc.). The pairing-invalidation hint is owned by a
      // separate flag and is intentionally NOT cleared here - it
      // requires the user to forget+re-pair in iOS Settings before
      // scans can find the right device, and the rescan loop runs
      // continuously.
      if (mounted && !_showPairingInvalidationHint && _errorMessage != null) {
        final stale = _errorMessage!;
        final isTransientBleError =
            stale.contains('Bluetooth is not ready') ||
            stale.contains('Bluetooth permission denied') ||
            stale.contains('Bluetooth is turned off') ||
            stale.contains('Please turn on Bluetooth');
        if (isTransientBleError) {
          AppLogging.connection(
            'SCANNER_ERROR_CLEARED reason=successful_scan stale="$stale"',
          );
          safeSetState(() {
            _errorMessage = null;
          });
        }
      }

      // After scan completes, check if saved device was found
      // If not, show info banner that it may be connected elsewhere
      if (mounted && _savedDeviceId != null) {
        if (scannerReportsSavedDeviceMissing(
          savedType: _savedDeviceTransportType,
          savedDeviceListed: _devices.any((d) => d.id == _savedDeviceId),
          anyDeviceListed: _devices.isNotEmpty,
        )) {
          // Found other devices but not the saved one - likely connected elsewhere
          AppLogging.connection(
            'SCANNER: Saved device $_savedDeviceId not found, may be connected elsewhere',
          );
          safeSetState(() {
            _savedDeviceNotFoundName =
                _savedDeviceName ??
                'Your saved device'; // lint-allow: hardcoded-string
            _savedDeviceNotFoundType = TransportType.ble;
          });
        }
      }
    } catch (e) {
      AppLogging.connection('SCANNER: Scan error: $e');
      if (mounted) {
        if (e is BleScanFailure) {
          // Android refused the scan: show the localised recovery card
          // instead of echoing the raw plugin exception in the error
          // banner. Only an OS scanner rejection lengthens the rescan
          // cadence; a precondition failure never started a scan.
          if (e.kind.isScannerRejection) _scanFailureStreak++;
          _logScanOutcome('failure_${e.kind.name}');
          safeSetState(() {
            _scanStackFailureKind = e.kind;
            _errorMessage = null;
            _showPairingInvalidationHint = false;
          });
        } else {
          _logScanOutcome('error');
          final message = e.toString().replaceFirst('Exception: ', '');
          safeSetState(() {
            _errorMessage = message;
            _showPairingInvalidationHint = false;
          });
        }
      }
    } finally {
      AppLogging.connection('SCANNER: Scan finally block, mounted=$mounted');
      safeSetState(() {
        _scanning = false;
      });
      _scheduleRescan();
    }
  }

  /// Schedule an automatic rescan after a brief pause. Keeps the device
  /// list continuously updated so the user never lands on a dead
  /// "No devices found / Scan Again" screen.
  void _scheduleRescan() {
    _rescanTimer?.cancel();
    if (!mounted || _connecting) return;
    final delay = scannerRescanDelay(_scanFailureStreak);
    if (_scanFailureStreak > 0) {
      AppLogging.connection(
        'SCANNER_RESCAN_BACKOFF streak=$_scanFailureStreak '
        'delaySeconds=${delay.inSeconds}',
      );
    }
    _rescanTimer = Timer(delay, () {
      if (mounted && !_connecting && !_scanning) {
        _startScan(isRescan: true);
      }
    });
  }

  void _logScanOutcome(String outcome) {
    if (outcome == _lastLoggedScanOutcome) return;
    _lastLoggedScanOutcome = outcome;
    AppLogging.session(
      'BLE_SCAN_OUTCOME outcome=$outcome devices=${_devices.length} '
      'failureStreak=$_scanFailureStreak',
    );
  }

  Future<void> _openBluetoothSettings() async {
    final opened = await PermissionHelper().openBluetoothSettings();
    if (!mounted) return;
    if (!opened) {
      showErrorSnackBar(
        context,
        context.l10n.scannerBluetoothSettingsOpenFailed,
      );
    }
  }

  Widget _buildScanFailureCard(BleScanFailureKind kind) {
    return ScanFailureCard(
      key: const ValueKey('scanner-scan-failure-card'),
      kind: kind,
      onDismiss: () {
        AppLogging.connection('SCANNER_SCAN_FAILURE_DISMISSED reason=user_x');
        setState(() => _scanStackFailureKind = null);
      },
      onOpenSettings: kind.isScannerRejection
          ? _openBluetoothSettings
          : () => _openScanPreconditionSettings(kind),
    );
  }

  Future<void> _openScanPreconditionSettings(BleScanFailureKind kind) async {
    final opened = kind == BleScanFailureKind.locationServicesOff
        ? await Geolocator.openLocationSettings()
        : await Geolocator.openAppSettings();
    if (!mounted) return;
    if (!opened) {
      showErrorSnackBar(context, context.l10n.scannerSettingsOpenFailed);
    }
  }

  void _updateSavedDeviceMeta({
    String? savedDeviceId,
    String? savedDeviceName,
    TransportType? savedDeviceType,
    String? savedDeviceProtocol,
  }) {
    _savedDeviceId = savedDeviceId;
    _savedDeviceName = savedDeviceName;
    _savedDeviceTransportType = savedDeviceType;
    _savedDeviceProtocol = savedDeviceProtocol;
  }

  TransportType _transportTypeFromString(String? type) {
    if (type == 'usb') {
      return TransportType.usb;
    }
    if (type == 'network') {
      return TransportType.network;
    }
    return TransportType.ble;
  }

  /// Build the list of devices to display in the scanner.
  ///
  /// By default, only shows radios positively identified by their advertised
  /// service UUID (see [scannerShouldDisplayDevice]) - name-only guesses are
  /// excluded so this matches the OS-level scan filter on every platform.
  /// MeshCore is included alongside Meshtastic when `MESHCORE_ENABLED=true`
  /// in `.env`. All scanned devices, including name-only and unknown ones, are
  /// shown only when "Show all BLE devices" dev mode is enabled. Within the
  /// result, devices are grouped by protocol
  /// (Meshtastic → MeshCore → unknown) and kept in first-heard order within
  /// each group so a new arrival or drop doesn't shuffle the others.
  List<DeviceInfo> _buildDisplayDevices({bool showAllDevices = false}) {
    final meshCoreEnabled = AppFeatureFlags.isMeshCoreEnabled;
    List<DeviceInfo> devices;

    if (showAllDevices) {
      // Dev mode: show all scanned devices
      devices = [..._devices];
    } else {
      devices = _devices.where((device) {
        return scannerShouldDisplayDevice(
          device.detectProtocol(),
          meshCoreEnabled: meshCoreEnabled,
        );
      }).toList();
    }

    int protocolRank(MeshProtocolType p) {
      switch (p) {
        case MeshProtocolType.meshtastic:
          return 0;
        case MeshProtocolType.meshcore:
          return 1;
        case MeshProtocolType.unknown:
          return 2;
      }
    }

    devices.sort((a, b) {
      final byProtocol = protocolRank(a.detectProtocol().protocolType)
          .compareTo(protocolRank(b.detectProtocol().protocolType));
      if (byProtocol != 0) return byProtocol;
      return scannerCompareFirstHeard(a, b, _firstHeardOrder);
    });

    // Add saved device placeholder if scanning and not found.
    //
    // Transport-aware gate: this scanner only drives the BLE transport
    // (`bleScanTransportProvider`). Injecting a saved network/USB device
    // into the BLE scan list misleads the user (e.g. a TCP device named
    // `0864` shown as a "scan result" on a real iPhone where TCP is
    // unreachable). Only inject when the saved device's transport
    // matches what we're actually scanning. Identity dedupe is
    // transport-aware via `DeviceInfo.==` (id + type).
    final showPlaceholder = scannerShowsSavedDevicePlaceholder(
      scanning: _scanning,
      autoReconnecting: _autoReconnecting,
      hasCompletedScan: _hasCompletedScan,
    );
    if (showPlaceholder &&
        _savedDeviceId != null &&
        _savedDeviceTransportType == TransportType.ble) {
      final placeholder = _savedDevicePlaceholder();
      if (placeholder != null && devices.every((d) => d != placeholder)) {
        devices.insert(0, placeholder);
        AppLogging.connection(
          'BLE_SCAN_PLACEHOLDER_INJECTED savedId=$_savedDeviceId '
          'type=${_savedDeviceTransportType?.name}',
        );
      }
    } else if ((_scanning || _autoReconnecting) &&
        _savedDeviceId != null &&
        _savedDeviceTransportType != null &&
        _savedDeviceTransportType != TransportType.ble) {
      // One-shot diagnostic so a future "scan only shows my TCP device"
      // bug report points straight at the gate. Throttled by Dart's
      // log-coalescing in `AppLogging.connection`.
      AppLogging.connection(
        'BLE_SCAN_PLACEHOLDER_SKIPPED reason=transport_mismatch '
        'savedId=$_savedDeviceId savedType=${_savedDeviceTransportType?.name}',
      );
    }
    return devices;
  }

  String _protocolGroupLabel(BuildContext context, MeshProtocolType protocol) {
    switch (protocol) {
      case MeshProtocolType.meshtastic:
        return context.l10n.scannerProtocolGroupMeshtastic;
      case MeshProtocolType.meshcore:
        return context.l10n.scannerProtocolGroupMeshcore;
      case MeshProtocolType.unknown:
        return context.l10n.scannerProtocolGroupOther;
    }
  }

  /// Builds the per-protocol slivers - one pinned `SliverPersistentHeader`
  /// (Nodes-screen-style sticky header) plus a `SliverList` of device
  /// cards for each non-empty group. The saved-device placeholder
  /// renders above all groups without a header.
  List<Widget> _buildProtocolGroupSlivers({
    required Map<MeshProtocolType, List<DeviceInfo>> grouped,
    required List<DeviceInfo> usbDevices,
    required DeviceInfo? placeholder,
    required bool showAllDevices,
  }) {
    final slivers = <Widget>[];
    if (placeholder != null) {
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing12,
            AppTheme.spacing16,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: _buildDeviceItem(placeholder, showAllDevices),
          ),
        ),
      );
    }
    for (final (title, devices) in [
      (context.l10n.scannerTransportUsb, usbDevices),
      for (final protocol in MeshProtocolType.values)
        (_protocolGroupLabel(context, protocol), grouped[protocol]),
    ]) {
      if (devices == null || devices.isEmpty) continue;
      slivers.add(
        SliverPersistentHeader(
          pinned: true,
          delegate: SectionHeaderDelegate(title: title, count: devices.length),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing12,
            AppTheme.spacing16,
            0,
          ),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) =>
                  _buildDeviceItem(devices[index], showAllDevices),
              childCount: devices.length,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  Widget _buildDeviceItem(DeviceInfo device, bool showAllDevices) {
    final detection = device.detectProtocol();
    final isUnknown =
        device.type != TransportType.usb &&
        detection.protocolType == MeshProtocolType.unknown;
    return Column(
      children: [
        _DeviceCard(
          device: device,
          protocolType: detection.protocolType,
          showDebugInfo: showAllDevices,
          onTap: () {
            if (isUnknown && !showAllDevices) return;
            if (isUnknown) {
              _showUnknownDeviceWarning(context, device, detection);
            } else {
              _connect(device);
            }
          },
        ),
        // Advertisement data for the debug-only show-all mode. Everything
        // else a user needs is in the row.
        if (showAllDevices && device.rssi != null)
          _DeviceDetailsTable(
            device: device,
            showAdvertisementData: showAllDevices,
          ),
      ],
    );
  }

  DeviceInfo? _savedDevicePlaceholder() {
    if (_savedDeviceId == null) return null;
    final name =
        _savedDeviceName ?? 'Saved Device'; // lint-allow: hardcoded-string
    // Only the BLE branch above calls this, so the placeholder is always
    // BLE. Default kept for defensive resilience if a future caller
    // forgets to pre-gate on transport type.
    final type = _savedDeviceTransportType ?? TransportType.ble;
    // Seed the placeholder with the service UUID the saved device is
    // known to expose so detectProtocol() resolves it the way a live
    // advertisement would. Name-based detection must not be the
    // fallback here: a node renamed away from the stock naming pattern
    // resolves to `unknown`, and the row's tap handler silently
    // ignores unknown devices - a saved device the user already paired
    // with must always be connectable.
    return DeviceInfo(
      id: _savedDeviceId!,
      name: name,
      type: type,
      serviceUuids: [
        savedDeviceServiceUuid(
          _savedDeviceId!,
          savedProtocol: _savedDeviceProtocol,
        ),
      ],
    );
  }

  Future<void> _connect(DeviceInfo device) async {
    _rescanTimer?.cancel();
    HapticFeedback.mediumImpact();
    AppLogging.connection(
      'SCANNER: User tapped to connect to ${device.id} (${device.name})',
    );

    // Capture providers BEFORE any await
    final userDisconnectedNotifier = ref.read(
      userDisconnectedProvider.notifier,
    );
    final deviceConnectionNotifier = ref.read(
      conn.deviceConnectionProvider.notifier,
    );
    final autoReconnectNotifier = ref.read(autoReconnectStateProvider.notifier);

    // USB exposes a serial port without an advertisement. Selecting it starts
    // the framed Meshtastic connection, whose handshake confirms the radio.
    if (device.type != TransportType.usb) {
      final detection = device.detectProtocol();
      AppLogging.connection(
        'SCANNER: Detected protocol: ${detection.protocolType} (confidence: ${detection.confidence})',
      );

      switch (detection.protocolType) {
        case MeshProtocolType.meshcore:
          await _connectMeshCore(device, detection);
          return;
        case MeshProtocolType.meshtastic:
          break;
        case MeshProtocolType.unknown:
          AppLogging.connection('SCANNER: Unknown protocol - not connecting');
          if (mounted) {
            showErrorSnackBar(
              context,
              'Unknown device protocol - cannot connect', // lint-allow: hardcoded-string
            );
          }
          return;
      }
    }

    // Clear userDisconnected flag since user is explicitly connecting.
    // This allows auto-reconnect to work for this new device.
    userDisconnectedNotifier.setUserDisconnected(false);
    deviceConnectionNotifier.clearUserDisconnected();

    // Hand off to the onboarding coordinator (no-op when flag is off).
    // The coordinator now owns the post-tap state machine; this scanner
    // function still does the BLE link work but stops calling
    // setInitialized / pushing RegionSelection on its own.
    ref.read(meshtasticOnboardingFlowProvider.notifier).connect(device);

    // Acquire a monotonic session token. Set the manualConnecting
    // latch and arm the watchdog. The latch is cleared on terminal
    // outcome via `_clearManualConnectIfCurrent`, with the session
    // token gating to prevent a stale failed attempt from clearing a
    // newer in-flight attempt.
    final session = ref
        .read(manualConnectSessionProvider.notifier)
        .beginSession();
    _activeManualSession = session;
    autoReconnectNotifier.setState(AutoReconnectState.manualConnecting);
    AppLogging.connection(
      'MANUAL_CONNECT_STARTED session=$session device=${device.id}',
    );
    _manualConnectTimeout?.cancel();
    _manualConnectTimeout = Timer(_manualConnectTimeoutDuration, () {
      _clearManualConnectIfCurrent(session, reason: 'timeout');
    });

    try {
      await _connectToDevice(device, isAutoReconnect: false);
      // _connectToDevice's success path logs MANUAL_CONNECT_SUCCEEDED
      // and clears via the helper. Failure path catches and clears too.
    } finally {
      _manualConnectTimeout?.cancel();
      _manualConnectTimeout = null;
    }
  }

  /// Atomic terminal-outcome clear of the `manualConnecting` latch.
  /// Only clears when the supplied [session] still matches the current
  /// monotonic token. A stale call (older session id) logs
  /// `MANUAL_CONNECT_CLEAR_SKIPPED_STALE_SESSION` and is otherwise a
  /// no-op - the newer session's lifecycle owns the latch.
  void _clearManualConnectIfCurrent(int session, {required String reason}) {
    if (!mounted) return;
    final current = ref.read(manualConnectSessionProvider);
    if (session != current) {
      AppLogging.connection(
        'MANUAL_CONNECT_CLEAR_SKIPPED_STALE_SESSION '
        'old=$session current=$current reason=$reason',
      );
      return;
    }
    if (reason == 'timeout') {
      AppLogging.connection('MANUAL_CONNECT_LATCH_EXPIRED session=$session');
    }
    final autoState = ref.read(autoReconnectStateProvider);
    if (autoState == AutoReconnectState.manualConnecting) {
      ref
          .read(autoReconnectStateProvider.notifier)
          .setState(AutoReconnectState.idle);
    }
    if (_activeManualSession == session) {
      _activeManualSession = null;
    }
    AppLogging.connection(
      'MANUAL_CONNECT_CLEARED session=$session reason=$reason',
    );
  }

  /// Connect to a MeshCore device.
  ///
  /// MeshCore uses Nordic UART Service (6e400001-b5a3-f393-e0a9-e50e24dcca9e)
  /// with TX (6e400002) and RX (6e400003) characteristics.
  Future<void> _connectMeshCore(
    DeviceInfo device,
    ProtocolDetectionResult detection,
  ) async {
    AppLogging.connection(
      'SCANNER: MeshCore device detected - ${detection.reason}',
    );

    if (!mounted) return;

    if (_connecting) {
      AppLogging.connection(
        'SCANNER: _connectMeshCore called but already connecting',
      );
      return;
    }

    // Capture providers BEFORE any await
    final protocol = ref.read(protocolServiceProvider);
    final coordinator = ref.read(connectionCoordinatorProvider);
    final settingsFuture = ref.read(settingsServiceProvider.future);
    final connectedDeviceNotifier = ref.read(connectedDeviceProvider.notifier);
    final userDisconnectedNotifier = ref.read(
      userDisconnectedProvider.notifier,
    );
    final deviceConnectionNotifier = ref.read(
      conn.deviceConnectionProvider.notifier,
    );
    final autoReconnectNotifier = ref.read(autoReconnectStateProvider.notifier);

    safeSetState(() {
      _connecting = true;
      _connectingMeshCore = true;
      _errorMessage = null;
    });

    try {
      // Stop any running Meshtastic ProtocolService to prevent state mixing.
      // MeshCore and Meshtastic are mutually exclusive - only one protocol
      // can be active at a time. Stopping ProtocolService ensures:
      // - No "Requesting position" errors from Meshtastic polling
      // - No stale Meshtastic state interfering with MeshCore UI
      protocol.stop();
      AppLogging.connection(
        'SCANNER: Stopped Meshtastic ProtocolService for MeshCore connect',
      );

      // Use ConnectionCoordinator to handle MeshCore connection.
      //
      // Forward the advertised UUIDs explicitly so the coordinator can lock
      // the protocol from the on-air signal rather than re-deriving it from
      // the device name. MeshCore companion firmware ships under
      // `Meshtastic_*` advertised names (only the Nordic UART service UUID
      // distinguishes it from real Meshtastic), so name-based fallback
      // would route into the Meshtastic adapter. Defence-in-depth: the
      // coordinator also falls back to `device.serviceUuids` when this
      // list is empty, but passing explicitly here keeps the contract
      // honest for any future caller pattern.
      final result = await coordinator.connect(
        device: device,
        advertisedServiceUuids: device.serviceUuids,
      );

      if (!mounted) return;

      if (!result.success) {
        AppLogging.connection(
          'SCANNER: MeshCore connect failed: ${result.errorMessage} '
          '(${result.protocolError?.name ?? 'no protocol error'})',
        );
        safeSetState(() {
          _connecting = false;
          _connectingMeshCore = false;
          _errorMessage = connectFailureMessage(
            context.l10n,
            result.errorMessage ?? '',
            protocolError: result.protocolError,
          );
        });
        showErrorSnackBar(context, _errorMessage!);
        return;
      }

      // Connection succeeded - save device for auto-reconnect (with protocol)
      final settingsService = await settingsFuture;
      await settingsService.setLastDevice(
        device.id,
        'ble',
        deviceName: device.name,
        protocol: 'meshcore',
      );

      // Update connected device provider
      if (!mounted) return;
      connectedDeviceNotifier.setState(device);

      // Mark as paired in device connection provider
      // For MeshCore, we use the nodeId from MeshDeviceInfo
      // Pass isMeshCore=true so it sets up the correct state listener
      final nodeIdHex = result.deviceInfo?.nodeId ?? '0';
      final nodeNumParsed = int.tryParse(nodeIdHex, radix: 16);
      deviceConnectionNotifier.markAsPaired(
        device,
        nodeNumParsed,
        isMeshCore: true,
      );

      // Clear userDisconnected flag
      userDisconnectedNotifier.setUserDisconnected(false);
      deviceConnectionNotifier.clearUserDisconnected();

      // Reset auto-reconnect state
      autoReconnectNotifier.setState(AutoReconnectState.idle);

      // CRITICAL: Invalidate linkStatusProvider to force UI rebuild.
      // This ensures activeProtocolProvider sees MeshCore as connected
      // and AppRootShell routes to MeshCoreShell instead of MainShell.
      ref.invalidate(linkStatusProvider);

      AppLogging.connection(
        'SCANNER: MeshCore connected successfully: ${result.deviceInfo?.displayName}',
      );

      safeSetState(() {
        _connecting = false;
        _connectingMeshCore = false;
      });

      if (!mounted) return;

      // Navigate based on context (same as Meshtastic flow)
      final isFromNeedsScanner =
          ref.read(appInitProvider) == AppInitState.needsScanner;

      if (widget.isOnboarding) {
        safeNavigatorPop(device);
        return;
      }

      if (isFromNeedsScanner) {
        // At root level from needsScanner - update app state to initialized
        ref.read(appInitProvider.notifier).setInitialized();
      } else if (!widget.isInline) {
        _navigateToMain();
      }
      // If inline, don't navigate - let connection state trigger rebuild
    } catch (e, stack) {
      AppLogging.connection('SCANNER: MeshCore connection error: $e');
      AppErrorHandler.reportError(e, stack, context: 'MeshCore connection');

      if (!mounted) return;

      safeSetState(() {
        _connecting = false;
        _connectingMeshCore = false;
        _errorMessage = connectFailureMessage(context.l10n, e);
      });
      showErrorSnackBar(context, _errorMessage!);
    }
  }

  Future<void> _connectToDevice(
    DeviceInfo device, {
    required bool isAutoReconnect,
  }) async {
    if (_connecting) {
      AppLogging.connection(
        'SCANNER: _connectToDevice called but already connecting',
      );
      return;
    }

    AppLogging.connection(
      'SCANNER: _connectToDevice ${device.id} (${device.name}), isAutoReconnect=$isAutoReconnect',
    );

    // Capture providers and context-dependent strings BEFORE any await
    final pinRequiredError = context.l10n.scannerPinRequiredError;
    final connectedDeviceNotifier = ref.read(connectedDeviceProvider.notifier);
    final settingsFuture = ref.read(settingsServiceProvider.future);
    final locationService = ref.read(locationServiceProvider);
    final deviceConnectionNotifier = ref.read(
      conn.deviceConnectionProvider.notifier,
    );
    final autoReconnectNotifier = ref.read(autoReconnectStateProvider.notifier);
    final offlineQueue = ref.read(offlineQueueProvider);
    final onboardingFlow = ref.read(meshtasticOnboardingFlowProvider.notifier);

    final attempt = ++_connectAttempt;

    safeSetState(() {
      _connecting = true;
      _connectingMeshCore = false;
      _autoReconnecting = isAutoReconnect;
      _showPairingInvalidationHint = false;
    });

    try {
      // Central transition prep - classifies the connection, persists the
      // new identity, clears state in the correct order (before the
      // transport-type flip so NodesNotifier._init cannot race the
      // clear), and only then flips transportTypeProvider. MUST run
      // before any `ref.read(transportProvider)` so we bind against
      // the right transport family.
      await prepareForDeviceTransition(
        ref,
        device: device,
        deviceProtocol: 'meshtastic',
      );
      if (!mounted || attempt != _connectAttempt) return;

      final transport = ref.read(transportProvider);
      final protocol = ref.read(protocolServiceProvider);

      AppLogging.connection('SCANNER: Calling transport.connect()...');
      await transport.connect(device);
      AppLogging.connection(
        'SCANNER: transport.connect() returned, state=${transport.state}',
      );

      if (!mounted || attempt != _connectAttempt) return;

      connectedDeviceNotifier.setState(device);

      // Start protocol service and wait for configuration
      AppLogging.debug(
        'Scanner screen - protocol instance: ${protocol.hashCode}',
      );

      // Set device info for hardware model inference (for devices like T1000-E that return UNSET)
      protocol.setDeviceName(device.name);
      protocol.setBleModelNumber(transport.bleModelNumber);
      protocol.setBleManufacturerName(transport.bleManufacturerName);

      await protocol.start();
      if (!mounted || attempt != _connectAttempt) return;

      // Verify protocol actually received configuration from device
      // If PIN was cancelled or authentication failed, myNodeNum will be null
      if (protocol.myNodeNum == null) {
        AppLogging.debug(
          'Scanner: No config received - authentication may have failed',
        );
        await transport.disconnect();
        throw Exception(
          device.type == TransportType.usb
              ? 'USB handshake timed out'
              : pinRequiredError,
        );
      }

      // Mark connection as fully established in the device connection provider
      // This is required for route guards to allow access to device config screens
      deviceConnectionNotifier.markAsPaired(device, protocol.myNodeNum);

      // Start phone GPS location updates
      // This sends phone GPS to mesh for devices without GPS hardware
      await locationService.startLocationUpdates();

      if (!mounted || attempt != _connectAttempt) return;

      final int? manualSession = !isAutoReconnect ? _activeManualSession : null;

      // Return to first-run onboarding with reconnect available for region setup.
      if (widget.isOnboarding) {
        if (manualSession != null) {
          _clearManualConnectIfCurrent(
            manualSession,
            reason: 'first_run_onboarding_handoff',
          );
        }
        safeNavigatorPop(device);
        return;
      }

      // ALWAYS check the actual device region - firmware updates can reset it!
      // Don't assume "connected before = region configured" - that's wrong.
      final settings = await settingsFuture;

      AppLogging.debug(
        'Checking device region (always check - firmware may have reset it)...',
      );

      bool needsRegionSetup = false;

      // Always check region from device - firmware updates can reset it
      {
        config_pbenum.Config_LoRaConfig_RegionCode? region =
            protocol.currentRegion;
        AppLogging.debug('Initial region: ${region?.name ?? "null"}');

        // If region not available yet, wait for loraConfigStream with proper timeout
        // This handles the timing issue where config arrives after our initial check
        if (region == null ||
            region == config_pbenum.Config_LoRaConfig_RegionCode.UNSET) {
          AppLogging.debug('Waiting for LoRa config stream...');
          try {
            // Subscribe to stream FIRST, then request config
            final configFuture = protocol.loraConfigStream.first.timeout(
              const Duration(seconds: 8),
              onTimeout: () {
                AppLogging.debug('LoRa config timeout');
                throw TimeoutException('LoRa config timeout');
              },
            );

            // Request LoRa config
            await protocol.getLoRaConfig();

            // Wait for response
            final loraConfig = await configFuture;
            region = loraConfig.region;
            AppLogging.debug('Received LoRa config - region: ${region.name}');
          } catch (e) {
            AppLogging.debug('Error getting LoRa config: $e');
            // Fall back to checking currentRegion one more time
            region = protocol.currentRegion;
            AppLogging.debug('Fallback region: ${region?.name ?? "null"}');
          }
        }

        AppLogging.nodes('Final region decision: ${region?.name ?? "null"}');

        // Need region setup if region is UNSET (not configured on device)
        // This can happen on fresh install OR after firmware update/reset
        if (region == null ||
            region == config_pbenum.Config_LoRaConfig_RegionCode.UNSET) {
          needsRegionSetup = true;
          AppLogging.debug('Region is UNSET - need to configure!');
        } else {
          // Device has a valid region - mark as configured
          await settings.setRegionConfigured(true);
          AppLogging.debug(
            'Region ${region.name} detected, marked as configured',
          );
        }
      }

      if (!mounted) return;

      // Check current app state - if we're shown from needsScanner, update provider
      // These reads are after mounted check and need fresh state, safe with LifecycleSafeMixin
      final appState = ref.read(appInitProvider);
      final isFromNeedsScanner = appState == AppInitState.needsScanner;

      // Onboarding-flow ownership: every post-connect navigation decision
      // belongs to the coordinator. Scanner stops here. The coordinator's
      // listeners will see the device-region stream emit UNSET (or set),
      // drive RegionRequired -> WritingRegion -> AwaitingReboot -> ...
      // and finally call setInitialized exactly once on Ready.
      // `_AppRouter` then unmounts Scanner via `appShellProvider`.
      AppLogging.connection(
        'SCANNER: deferring post-connect navigation to coordinator '
        '(needsRegionSetup=$needsRegionSetup, '
        'isFromNeedsScanner=$isFromNeedsScanner)',
      );
      // Clear the manual-connect latch so the auto-reconnect manager can
      // take ownership of the reboot/reconnect cycle (the coordinator
      // does not run a separate reconnect path).
      if (manualSession != null) {
        _clearManualConnectIfCurrent(
          manualSession,
          reason: 'onboarding_flow_handoff',
        );
      } else {
        autoReconnectNotifier.setState(AutoReconnectState.idle);
      }

      // Ensure offline queue is initialized and process any pending messages
      offlineQueue.processQueueIfNeeded();

      // Success - don't reset _connecting, let the coordinator + appShell
      // handle the transition out of Scanner.
      return;
    } catch (e, stack) {
      // A cancelled connect fails once Cancel drops its link. Cancel has
      // already cleaned up, and a disconnect from here would cut the link
      // of whatever attempt the user started next.
      if (attempt != _connectAttempt) {
        AppLogging.connection(
          'SCANNER: superseded connect ended (${e.runtimeType})',
        );
        return;
      }
      onboardingFlow.connectFailed(device, detail: e.runtimeType.toString());
      // Log error to Crashlytics ONLY for unexpected errors
      // Don't log expected errors like timeouts (device busy/connected elsewhere),
      // pairing/auth errors which are user-recoverable, or GATT errors (133)
      // which happen when device is connected to another phone or cache is stale
      final errorStr = e.toString().toLowerCase();
      final isExpectedError =
          errorStr.contains('timed out') ||
          errorStr.contains('timeout') ||
          errorStr.contains('pairing') ||
          errorStr.contains('bonding') ||
          errorStr.contains('pin') ||
          errorStr.contains('authentication') ||
          errorStr.contains('disconnected during') ||
          errorStr.contains('gatt_error') ||
          errorStr.contains('android-code: 133') ||
          errorStr.contains('device is disconnected') ||
          errorStr.contains('discovery failed') ||
          (device.type == TransportType.usb && e is PlatformException);
      if (!isExpectedError) {
        AppErrorHandler.reportError(
          e,
          stack,
          context: device.type == TransportType.usb
              ? 'USB connection'
              : 'BLE connection',
        );
      }

      // Force cleanup on error to ensure clean state for retry. Re-read
      // transport rather than relying on an outer-scope capture - this
      // catch block is reached from paths where prepareForDeviceTransition
      // may have flipped transportTypeProvider since the original read.
      try {
        await ref.read(transportProvider).disconnect();
      } catch (_) {
        // Continue on cleanup errors
      }

      // Also stop any active BLE scan
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {
        // Continue
      }

      if (!mounted) return;

      final pairingInvalidation = conn.isPairingInvalidationError(e);
      final pairingMessage = context.l10n.scannerPairingInvalidatedError;

      // Provide user-friendly error messages for common BLE errors
      final errorLower = e.toString().toLowerCase();
      final isGattError =
          errorLower.contains('gatt_error') ||
          errorLower.contains('android-code: 133');
      final isDiscoveryFailed = errorLower.contains('discovery failed');

      String userMessage;
      if (device.type == TransportType.usb) {
        userMessage = context.l10n.scannerDeviceNotFoundSubtitleUsb;
      } else if (pairingInvalidation) {
        userMessage = pairingMessage;
      } else if (isGattError || isDiscoveryFailed) {
        // GATT_ERROR 133 can happen when:
        // - Device was previously paired with another app (stale bond)
        // - Device is connected to another phone
        // - BLE cache is corrupted
        userMessage = context.l10n.scannerGattConnectionFailed;
      } else {
        userMessage = connectFailureMessage(context.l10n, e);
      }

      // Clear the manualConnecting latch on terminal failure. Without
      // this, a failed manual attempt left autoReconnectState stuck at
      // `manualConnecting`, blocking _initializeProtocolAfterAutoReconnect,
      // startBackgroundConnection, and APP RESUMED recovery. The
      // session token gates this clear so a stale failure (older
      // session) cannot unlatch a newer in-flight attempt.
      //
      // The previous comment expressed worry about a race where
      // clearing here lets auto-reconnect grab the OLD saved device
      // before the user retries. That race window was a reading-the-
      // error-snackbar window of a few seconds. The latch-survival
      // bug it tried to prevent is much worse - it bricks the entire
      // recovery path. The user's tapping another device increments
      // the session token, atomically reasserting manualConnecting
      // for the new attempt.
      if (!isAutoReconnect && _activeManualSession != null) {
        AppLogging.connection(
          'MANUAL_CONNECT_FAILED session=$_activeManualSession '
          'device=${device.id} error=${e.runtimeType}',
        );
        _clearManualConnectIfCurrent(_activeManualSession!, reason: 'failure');
      }
      AppErrorHandler.addBreadcrumb(
        'Scanner: connect error ' // lint-allow: hardcoded-string
        '(isAutoReconnect=$isAutoReconnect, err=${e.runtimeType})', // lint-allow: hardcoded-string
      );

      // Only reset connecting state on error
      safeSetState(() {
        _connecting = false;
        _autoReconnecting = false;
        _errorMessage = userMessage;
        _showPairingInvalidationHint = pairingInvalidation || isGattError;
      });

      // If auto-reconnect failed, start regular scan.
      // For manual connect failures, schedule a rescan so the device list
      // stays live (the user can tap a device again or wait for it to
      // reappear on the next scan cycle).
      if (isAutoReconnect) {
        _startScan();
      } else {
        _scheduleRescan();
      }
    }
  }

  Widget _buildConnectingContent() {
    final statusInfo = _autoReconnecting
        ? ConnectionStatusInfo.autoReconnecting(context.accentColor)
        : ConnectionStatusInfo.connecting(context.accentColor);

    return ConnectingContent(
      statusInfo: statusInfo,
      showMeshNode: true,
      showCancel: !_connectingMeshCore,
      accentColor: context.accentColor,
      onCancel: () => unawaited(_cancelConnecting()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The Scanner is always a dead-end with no logical "back" target
    // - the user is here either because no device is paired yet, the
    // device just disconnected, or they tapped Scan from the device
    // sheet. Allowing iOS edge swipe / system back to dismiss it
    // strands them on whatever stale screen is below (splash,
    // disconnected MainShell, etc.) with no way to reconnect. Block
    // both gestures unconditionally.
    return PopScope(canPop: false, child: _buildBody(context));
  }

  Widget _buildBody(BuildContext context) {
    final caps = ref.watch(platformCapabilitiesProvider);
    if (!caps.supportsBle && !caps.supportsSerial && !caps.supportsTcp) {
      AppLogging.platform(
        'scanner: no transport supported on ${caps.platformFamily.name} '
        '- rendering dashboard-mode empty state',
      );
      return _UnsupportedScannerView(
        caps: caps,
        isOnboarding: widget.isOnboarding,
      );
    }

    // When connecting, use EXACT same structure as onboarding
    if (_connecting) {
      return Scaffold(
        backgroundColor: context.background,
        body: Stack(
          children: [
            // Background - Beautiful parallax floating icons
            const Positioned.fill(child: ConnectingAnimationBackground()),
            // Content in SafeArea - EXACT same as onboarding
            SafeArea(child: Center(child: _buildConnectingContent())),
          ],
        ),
        bottomNavigationBar: Consumer(
          builder: (context, ref, child) {
            final appVersionAsync = ref.watch(appVersionProvider);
            final versionText = appVersionAsync.when(
              data: (version) => context.l10n.scannerVersionTextShort(version),
              loading: () => context.l10n.appTitle,
              error: (_, _) => context.l10n.appTitle,
            );

            return Container(
              color: context.background,
              padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 8, 16, 16),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      versionText,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textTertiary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacing2),
                    Text(
                      context.l10n.scannerCopyright,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textTertiary.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    final showAllBleDevices = ref.watch(showAllBleDevicesProvider);
    final filteredDevices = _buildDisplayDevices(
      showAllDevices: showAllBleDevices,
    );
    final usbDevices = ref
        .watch(usbDevicesProvider)
        .when(
          data: (devices) => devices,
          loading: () => const <DeviceInfo>[],
          error: (error, stack) {
            AppLogging.connection('USB discovery failed: $error');
            return const <DeviceInfo>[];
          },
        );
    final deviceCount = filteredDevices.length + usbDevices.length;
    DeviceInfo? placeholder;
    final groupedDevices = <MeshProtocolType, List<DeviceInfo>>{};
    for (final device in filteredDevices) {
      // The saved radio keeps the top row once it is heard, instead of
      // moving from the placeholder slot into its group.
      if (placeholder == null &&
          device.id == _savedDeviceId &&
          device.type == TransportType.ble) {
        placeholder = device;
        continue;
      }
      final protocol = device.detectProtocol().protocolType;
      (groupedDevices[protocol] ??= <DeviceInfo>[]).add(device);
    }
    // The search banner counts the radios the list shows, never raw scan
    // results the list filters out.
    final listedBleCount = groupedDevices.values.fold<int>(
      placeholder?.rssi != null ? 1 : 0,
      (count, radios) => count + radios.length,
    );

    return HelpTourController(
      topicId: 'device_connection',
      stepKeys: const {},
      child: GlassScaffold(
        // `automaticallyImplyLeading: false` UNCONDITIONALLY - even in
        // onboarding. Auto-imply is the exact failure mode behind the
        // inert back arrow: when `Navigator.canPop()` returns true
        // (e.g. a stale push wasn't fully removed by
        // `pushNamedAndRemoveUntil`), Scaffold inserts a chevron that
        // does nothing under our PopScope. We never want Scaffold to
        // infer the chevron - onboarding gets its back affordance
        // from the explicit `leading: IconButton(...)` below.
        automaticallyImplyLeading: false,
        leading: widget.isOnboarding
            ? IconButton(
                icon: Icon(Icons.arrow_back, color: context.textPrimary),
                onPressed: () => Navigator.of(context).pop(),
              )
            : null,
        titleWidget: Text(
          widget.isOnboarding
              ? context.l10n.scannerConnectDeviceTitle
              : context.l10n.scannerDevicesTitle,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w600,
            color: context.textPrimary,
          ),
        ),
        actions: [
          IcoHelpAppBarButton(
            topicId: 'device_connection',
            autoTrigger: widget.isOnboarding,
          ),
        ],
        bottomNavigationBar: Consumer(
          builder: (context, ref, child) {
            final appVersionAsync = ref.watch(appVersionProvider);
            final versionText = appVersionAsync.when(
              data: (version) => context.l10n.scannerVersionText(version),
              loading: () => context.l10n.appTitle,
              error: (_, _) => context.l10n.appTitle,
            );

            return Container(
              color: context.background,
              padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 8, 16, 16),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Device-free escape hatch: lets a user who has not paired
                    // a node yet reach the map and pre-download tiles (e.g.
                    // prepping for an off-grid trip). Only on the standalone
                    // scanner, never mid-onboarding or when embedded inline.
                    if (!widget.isOnboarding &&
                        !widget.isInline &&
                        !_connecting &&
                        !_autoReconnecting) ...[
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pushNamed('/offline-map'),
                        icon: Icon(
                          Icons.map_outlined,
                          size: 18,
                          color: context.accentColor,
                        ),
                        label: Text(
                          context.l10n.scannerExploreMapOffline,
                          style: TextStyle(
                            color: context.accentColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacing8),
                    ],
                    Text(
                      versionText,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textTertiary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacing2),
                    Text(
                      context.l10n.scannerCopyright,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textTertiary.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing16,
              AppTheme.spacing16,
              AppTheme.spacing16,
              0,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // Info banner when saved device wasn't found
                if (_savedDeviceNotFoundName != null)
                  StatusBanner.custom(
                    color: AccentColors.orange,
                    title: context.l10n.scannerDeviceNotFoundTitle(
                      _savedDeviceNotFoundName!,
                    ),
                    subtitle: scannerDeviceNotFoundSubtitle(
                      context.l10n,
                      _savedDeviceNotFoundType,
                    ),
                    margin: const EdgeInsets.only(bottom: 16),
                    onDismiss: () =>
                        setState(() => _savedDeviceNotFoundName = null),
                  ),

                // Info banner when auto-reconnect is disabled
                if (_showAutoReconnectDisabledHint)
                  Container(
                    padding: const EdgeInsets.all(AppTheme.spacing16),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: context.accentColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppTheme.radius12),
                      border: Border.all(
                        color: context.accentColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.bluetooth_disabled,
                          color: context.accentColor,
                          size: 22,
                        ),
                        const SizedBox(width: AppTheme.spacing12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.l10n.scannerAutoReconnectDisabledTitle,
                                style: TextStyle(
                                  color: context.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: AppTheme.spacing4),
                              Text(
                                _savedDeviceName != null
                                    ? context.l10n
                                          .scannerAutoReconnectDisabledSubtitleWithDevice(
                                            _savedDeviceName!,
                                          )
                                    : context
                                          .l10n
                                          .scannerAutoReconnectDisabledSubtitle,
                                style: TextStyle(
                                  color: context.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacing8),
                        ThemedSwitch(
                          value: false,
                          onChanged: (value) async {
                            if (value) {
                              // Ask for confirmation before enabling
                              final confirmed = await AppBottomSheet.showConfirm(
                                context: context,
                                title: context
                                    .l10n
                                    .scannerEnableAutoReconnectTitle,
                                message: _savedDeviceName != null
                                    ? context.l10n
                                          .scannerEnableAutoReconnectMessageWithDevice(
                                            _savedDeviceName!,
                                          )
                                    : context
                                          .l10n
                                          .scannerEnableAutoReconnectMessage,
                                confirmLabel: context.l10n.scannerEnableLabel,
                              );

                              if (confirmed == true && mounted) {
                                // Enable auto-reconnect and trigger reconnection
                                final settings = await ref.read(
                                  settingsServiceProvider.future,
                                );
                                await settings.setAutoReconnect(true);
                                if (!mounted) return;
                                setState(
                                  () => _showAutoReconnectDisabledHint = false,
                                );
                                // Trigger auto-reconnect attempt
                                _tryAutoReconnect();
                              }
                            }
                          },
                        ),
                      ],
                    ),
                  ),

                // Suppress the generic red error card whenever the
                // pairing-refresh card is showing - that card already
                // carries the reset-aware title/body/actions, and
                // showing both stacks two near-identical messages with
                // contradictory framings (the old red copy still
                // implies a phone-side fault).
                if (_errorMessage != null && !_showPairingInvalidationHint)
                  StatusBanner.error(
                    title: _errorMessage!,
                    margin: const EdgeInsets.only(bottom: 16),
                    onDismiss: () {
                      AppLogging.connection(
                        'SCANNER_ERROR_DISMISSED reason=user_x',
                      );
                      setState(() => _errorMessage = null);
                    },
                  ),

                // Android scan refusal: OS scanner rejection
                // (SCAN_FAILED_*) or an unmet precondition (Location
                // services, scan permission). Localised recovery
                // guidance in place of the raw plugin exception text.
                // Suppressed while the
                // pairing-refresh card is up - that flow already owns
                // the recovery messaging for its scenario.
                if (_scanStackFailureKind != null &&
                    !_showPairingInvalidationHint)
                  _buildScanFailureCard(_scanStackFailureKind!),

                if (_showPairingInvalidationHint)
                  Container(
                    key: const ValueKey('scanner-pairing-refresh-card'),
                    padding: const EdgeInsets.all(AppTheme.spacing12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: context.accentColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppTheme.radius12),
                      border: Border.all(
                        color: context.accentColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                context.l10n.scannerPairingRefreshTitle,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppTheme.spacing8),
                            InkWell(
                              onTap: () {
                                AppLogging.connection(
                                  'SCANNER_PAIRING_HINT_DISMISSED reason=user_x',
                                );
                                setState(
                                  () => _showPairingInvalidationHint = false,
                                );
                              },
                              borderRadius: BorderRadius.circular(
                                AppTheme.radius4,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(
                                  AppTheme.spacing2,
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: context.textTertiary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.spacing8),
                        Text(
                          context.l10n.scannerPairingRefreshBody,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: AppTheme.spacing12),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: _openBluetoothSettings,
                              icon: Icon(
                                Icons.bluetooth_rounded,
                                size: 16,
                                color: context.textPrimary,
                              ),
                              label: Text(
                                context
                                    .l10n
                                    .scannerPairingRefreshOpenBluetoothSettings,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimary,
                                ),
                              ),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 10,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            const SizedBox(width: AppTheme.spacing8),
                            TextButton(
                              onPressed: () {
                                // Retry the scan but keep the pairing-refresh
                                // card visible - the user still needs to
                                // forget+re-pair in iOS Settings before any
                                // scan result can produce a working pairing.
                                AppLogging.connection(
                                  'SCANNER_RETRY_SCAN_TAPPED '
                                  'preservePairingHint=true',
                                );
                                _startScan();
                              },
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 10,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                context.l10n.scannerPairingRefreshScanAgain,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                if (scannerShowsBleSearchBanner(
                  // The pause between automatic rescans counts as
                  // searching, so the banner does not vanish and return
                  // with every cycle and move the list. A failing scan
                  // backs off instead, and its error card stands alone.
                  scanning:
                      _scanning ||
                      (_scanFailureStreak == 0 &&
                          (_rescanTimer?.isActive ?? false)),
                  supportsBle: caps.supportsBle,
                  hasListedRadios: listedBleCount > 0,
                  scanRefused:
                      _scanStackFailureKind != null ||
                      _errorMessage != null ||
                      _showPairingInvalidationHint,
                ))
                  StatusBanner.accent(
                    title: context.l10n.scannerScanningTitle,
                    subtitle: switch (scannerSearchSubtitle(
                      deviceCount: listedBleCount,
                      hasCompletedScan: _hasCompletedScan,
                    )) {
                      ScannerSearchSubtitle.looking => scannerLookingSubtitle(
                        context.l10n,
                        meshCoreEnabled: AppFeatureFlags.isMeshCoreEnabled,
                      ),
                      ScannerSearchSubtitle.nothingFoundYet =>
                        context.l10n.scannerNoRadiosFoundHint,
                      ScannerSearchSubtitle.devicesFound =>
                        context.l10n.scannerDevicesFoundCount(listedBleCount),
                    },
                    isLoading: true,
                    margin: const EdgeInsets.only(bottom: 16),
                  ),

                // Dev mode toggle: Show all BLE devices
                if (kDebugMode)
                  Consumer(
                    builder: (context, ref, child) {
                      final showAllDevices = ref.watch(
                        showAllBleDevicesProvider,
                      );
                      return StatusBanner.custom(
                        color: AccentColors.purple,
                        title: context.l10n.scannerShowAllBleDevices,
                        subtitle: showAllDevices
                            ? context.l10n.scannerScanningAllDevices
                            : context.l10n.scannerFilteringByUuid,
                        icon: Icons.developer_mode,
                        margin: const EdgeInsets.only(bottom: 16),
                        trailing: ThemedSwitch(
                          value: showAllDevices,
                          onChanged: (value) async {
                            final storage = await ref.read(
                              settingsServiceProvider.future,
                            );
                            await storage.setShowAllBleDevices(value);
                            ref.invalidate(settingsServiceProvider);
                            if (!mounted) return;
                            // Auto-rescan keeps `_scanning` true almost
                            // continuously; stop the in-flight scan and
                            // wait for its finally block before
                            // restarting with the new filter.
                            if (_scanning) {
                              try {
                                await FlutterBluePlus.stopScan();
                              } catch (e) {
                                AppLogging.connection(
                                  'SCANNER: stopScan on toggle error: $e',
                                );
                              }
                              _rescanTimer?.cancel();
                              for (
                                var i = 0;
                                i < 40 && _scanning && mounted;
                                i++
                              ) {
                                await Future.delayed(
                                  const Duration(milliseconds: 50),
                                );
                              }
                              if (!mounted) return;
                            }
                            _startScan();
                          },
                        ),
                      );
                    },
                  ),

                // Device list header and count - wrapped in Consumer for filtering
                if (deviceCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Text(
                          context.l10n.scannerAvailableDevices,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: context.textSecondary,
                            letterSpacing: 0.5,
                          ),
                        ),
                        SizedBox(width: AppTheme.spacing8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.accentColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(
                              AppTheme.radius8,
                            ),
                          ),
                          child: Text(
                            context.formatCount(deviceCount),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: context.accentColor,
                            ),
                          ),
                        ),
                        Spacer(),
                        TextButton.icon(
                          onPressed: _scanning ? null : _startScan,
                          icon: Icon(Icons.refresh, size: 16),
                          label: Text(
                            context.l10n.scannerRetryScan,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 10,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ),
              ]),
            ),
          ),

          // Per-protocol pinned section headers + device lists.
          // Mirrors the Nodes screen pattern (`SliverPersistentHeader`
          // pinned + `SliverList`) so the heading sticks while you
          // scroll within a group.
          ..._buildProtocolGroupSlivers(
            grouped: groupedDevices,
            usbDevices: usbDevices,
            placeholder: placeholder,
            showAllDevices: showAllBleDevices,
          ),

          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.spacing16,
              AppTheme.spacing24,
              AppTheme.spacing16,
              AppTheme.spacing16,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // mDNS auto-discovered Wi-Fi radios
                Divider(color: context.border, height: 1),
                const SizedBox(height: AppTheme.spacing16),
                MdnsDiscoverySection(
                  onConnectionSuccess: (device) {
                    if (!mounted) return;
                    if (widget.isOnboarding) {
                      Navigator.of(context).pop(device);
                      return;
                    }
                    final appState = ref.read(appInitProvider);
                    if (appState == AppInitState.needsScanner) {
                      ref.read(appInitProvider.notifier).setReady();
                    } else if (!widget.isInline) {
                      _navigateToMain();
                    }
                  },
                ),

                // Network (TCP/IP) manual connection section
                const SizedBox(height: AppTheme.spacing16),
                Divider(color: context.border, height: 1),
                const SizedBox(height: AppTheme.spacing16),
                NetworkConnectionSection(
                  compact: true,
                  onConnectionSuccess: (device) {
                    if (!mounted) return;
                    if (widget.isOnboarding) {
                      Navigator.of(context).pop(device);
                      return;
                    }
                    final appState = ref.read(appInitProvider);
                    if (appState == AppInitState.needsScanner) {
                      ref.read(appInitProvider.notifier).setReady();
                    } else if (!widget.isInline) {
                      _navigateToMain();
                    }
                  },
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  void _showUnknownDeviceWarning(
    BuildContext context,
    DeviceInfo device,
    ProtocolDetectionResult detection,
  ) {
    AppBottomSheet.show(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.warning_amber, color: AccentColors.orange),
              const SizedBox(width: AppTheme.spacing12),
              Text(
                context.l10n.scannerUnknownProtocol,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacing16),
          Text(
            context.l10n.scannerUnknownDeviceDescription,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.textSecondary),
          ),
          const SizedBox(height: AppTheme.spacing12),
          Container(
            padding: const EdgeInsets.all(AppTheme.spacing12),
            decoration: BoxDecoration(
              color: context.cardAlt,
              borderRadius: BorderRadius.circular(AppTheme.radius8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Detection: ${detection.reason}', // lint-allow: hardcoded-string
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontFamily: 'monospace'),
                ),
                Text(
                  'Confidence: ${(detection.confidence * 100).toStringAsFixed(0)}%', // lint-allow: hardcoded-string
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          Text(
            context.l10n.scannerUnsupportedDeviceMessage,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.textSecondary),
          ),
          const SizedBox(height: AppTheme.spacing24),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                backgroundColor: context.accentColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius12),
                ),
              ),
              child: Text(context.l10n.commonOk),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  final DeviceInfo device;
  final MeshProtocolType protocolType;
  final bool showDebugInfo;
  final VoidCallback onTap;

  const _DeviceCard({
    required this.device,
    required this.onTap,
    this.protocolType = MeshProtocolType.meshtastic,
    this.showDebugInfo = false,
  });

  @override
  Widget build(BuildContext context) {
    final signalBars = _calculateSignalBars(device.rssi);
    final isUnknown = protocolType == MeshProtocolType.unknown;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          splashColor: context.accentColor.withValues(alpha: 0.2),
          highlightColor: context.accentColor.withValues(alpha: 0.1),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.radius12),
              border: Border.all(
                color: isUnknown && showDebugInfo
                    ? AccentColors.orange.withValues(alpha: 0.5)
                    : context.border,
              ),
            ),
            padding: const EdgeInsets.all(AppTheme.spacing16),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: context.background,
                    borderRadius: BorderRadius.circular(AppTheme.radius12),
                  ),
                  child: Icon(
                    switch (device.type) {
                      TransportType.ble => Icons.bluetooth,
                      TransportType.usb => Icons.usb,
                      TransportType.network => Icons.lan,
                    },
                    color: isUnknown && showDebugInfo
                        ? AccentColors.orange
                        : context.accentColor,
                    size: 24,
                  ),
                ),
                SizedBox(width: AppTheme.spacing16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.type == TransportType.usb && device.name.isEmpty
                            ? context.l10n.scannerDetailUsbSerial
                            : device.name,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacing4),
                      Row(
                        children: [
                          Text(
                            switch (device.type) {
                              TransportType.ble =>
                                context.l10n.scannerTransportBluetooth,
                              TransportType.usb =>
                                context.l10n.scannerTransportUsb,
                              TransportType.network =>
                                context.l10n.deviceSheetNetwork,
                            },
                            style: TextStyle(
                              fontSize: 14,
                              color: context.textTertiary,
                            ),
                          ),
                          // Always show protocol badge for Meshtastic/MeshCore
                          // Show for unknown devices only in debug mode
                          if (device.type != TransportType.usb &&
                              (protocolType != MeshProtocolType.unknown ||
                                  showDebugInfo)) ...[
                            const SizedBox(width: AppTheme.spacing8),
                            ProtocolBadge(protocolType: protocolType),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (device.rssi != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (int i = 0; i < 4; i++)
                            Container(
                              width: 4,
                              height: 4 + (i * 4).toDouble(),
                              margin: const EdgeInsets.symmetric(
                                horizontal: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: i < signalBars
                                    ? context.accentColor
                                    : context.textTertiary.withValues(
                                        alpha: 0.3,
                                      ),
                                borderRadius: BorderRadius.circular(
                                  AppTheme.radius1,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppTheme.spacing4),
                      Text(
                        context.l10n.deviceSheetSignalStrengthValue(
                          '${device.rssi}',
                        ),
                        style: context.bodySmallStyle?.copyWith(
                          color: context.textTertiary,
                        ),
                      ),
                    ],
                  ),
                SizedBox(width: AppTheme.spacing4),
                Icon(Icons.chevron_right, color: context.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _calculateSignalBars(int? rssi) {
    if (rssi == null) return 0;
    if (rssi >= -60) return 4;
    if (rssi >= -70) return 3;
    if (rssi >= -80) return 2;
    if (rssi >= -90) return 1;
    return 0;
  }
}

class _DeviceDetailsTable extends StatelessWidget {
  final DeviceInfo device;
  final bool showAdvertisementData;

  const _DeviceDetailsTable({
    required this.device,
    this.showAdvertisementData = false,
  });

  @override
  Widget build(BuildContext context) {
    final details = <(String, String)>[
      (context.l10n.scannerDetailDeviceName, device.name),
      if (device.address != null)
        (context.l10n.scannerDetailAddress, device.address!),
      (
        context.l10n.scannerDetailConnectionType,
        switch (device.type) {
          TransportType.ble => context.l10n.scannerDetailBluetoothLowEnergy,
          TransportType.usb => context.l10n.scannerDetailUsbSerial,
          TransportType.network => context.l10n.deviceSheetNetwork,
        },
      ),
      if (device.rssi != null)
        (context.l10n.scannerDetailSignalStrength, '${device.rssi} dBm'),
      // Advertisement data (dev mode only)
      if (showAdvertisementData && device.serviceUuids.isNotEmpty)
        (
          context.l10n.scannerDetailServiceUuids,
          device.serviceUuids.isEmpty ? 'None' : device.serviceUuids.join('\n'),
        ),
      if (showAdvertisementData && device.manufacturerData.isNotEmpty)
        (
          context.l10n.scannerDetailManufacturerData,
          device.manufacturerData.entries
              .map(
                (e) =>
                    '0x${e.key.toRadixString(16).padLeft(4, '0')}: '
                    '[${e.value.length} bytes]',
              )
              .join('\n'),
        ),
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 16, top: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radius12),
        border: Border.all(color: context.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radius11),
        child: Column(
          children: details.asMap().entries.map((entry) {
            final index = entry.key;
            final item = entry.value;
            final isOdd = index % 2 == 1;

            return Container(
              decoration: BoxDecoration(
                color: isOdd ? context.cardAlt : context.background,
                border: Border(
                  bottom: index < details.length - 1
                      ? BorderSide(color: context.border, width: 1)
                      : BorderSide.none,
                ),
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: context.border, width: 1),
                          ),
                        ),
                        child: Text(
                          item.$1,
                          style: TextStyle(
                            fontSize: 14,
                            color: context.textTertiary,

                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        child: Text(
                          item.$2,
                          style: TextStyle(
                            fontSize: 14,
                            color: context.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                          textAlign: TextAlign.right,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

/// Shown when no transport is supported on the current host (web today).
/// Mobile and desktop keep the full scanner UI; this view only renders on
/// the foundation-pass dashboard-mode build.
class _UnsupportedScannerView extends StatelessWidget {
  final PlatformCapabilities caps;
  final bool isOnboarding;

  const _UnsupportedScannerView({
    required this.caps,
    required this.isOnboarding,
  });

  @override
  Widget build(BuildContext context) {
    final isWeb = caps.platformFamily == PlatformFamily.web;
    final title = isWeb
        ? context.l10n.scannerWebDashboardTitle
        : context.l10n.scannerUnsupportedBleTitle;
    final description = isWeb
        ? context.l10n.scannerWebDashboardDescription
        : context.l10n.scannerUnsupportedBleDescription;

    return GlassScaffold.body(
      automaticallyImplyLeading: false,
      leading: isOnboarding
          ? IconButton(
              icon: Icon(Icons.arrow_back, color: context.textPrimary),
              onPressed: () => Navigator.of(context).pop(),
            )
          : null,
      titleWidget: Text(
        context.l10n.scannerDevicesTitle,
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w600,
          color: context.textPrimary,
        ),
      ),
      body: Center(
        child: AnimatedEmptyState(
          config: AnimatedEmptyStateConfig(
            icons: const [
              Icons.cloud_outlined,
              Icons.devices_other_outlined,
              Icons.public_outlined,
            ],
            taglines: [description],
            titlePrefix: '',
            titleKeyword: title,
            titleSuffix: '',
          ),
        ),
      ),
    );
  }
}
