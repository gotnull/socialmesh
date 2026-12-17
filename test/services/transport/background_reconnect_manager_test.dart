// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Android background reconnect manager never gives up on the saved radio
// while the user has not disconnected and auto-reconnect is on: after its
// opening schedule it keeps trying at a steady interval.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/transport.dart';
import 'package:socialmesh/services/transport/background_ble_service.dart';

void main() {
  group('delayForAttempt', () {
    test('follows the default schedule, then the steady delay', () {
      Duration delay(int attempt) => BackgroundReconnectManager.delayForAttempt(
        attempt,
        rebootExpected: false,
      );
      expect(delay(0), const Duration(seconds: 5));
      expect(delay(1), const Duration(seconds: 15));
      expect(delay(2), BackgroundReconnectManager.steadyRetryDelay);
      expect(delay(500), BackgroundReconnectManager.steadyRetryDelay);
    });

    test('follows the reboot schedule, then the steady delay', () {
      Duration delay(int attempt) => BackgroundReconnectManager.delayForAttempt(
        attempt,
        rebootExpected: true,
      );
      expect(delay(0), const Duration(seconds: 8));
      expect(delay(4), const Duration(seconds: 5));
      expect(delay(5), BackgroundReconnectManager.steadyRetryDelay);
    });
  });

  group('reconnect cycle', () {
    late StreamController<DeviceConnectionState> states;
    late BackgroundReconnectManager manager;
    late int calls;
    late bool userDisconnected;
    late bool autoReconnect;

    setUp(() {
      states = StreamController<DeviceConnectionState>.broadcast(sync: true);
      manager = BackgroundReconnectManager();
      calls = 0;
      userDisconnected = false;
      autoReconnect = true;
    });

    tearDown(() {
      manager.dispose();
      states.close();
    });

    void observe(Future<bool> Function() reconnect) {
      manager.observe(
        transportStateStream: states.stream,
        reconnect: reconnect,
        isUserDisconnected: () => userDisconnected,
        isAutoReconnectEnabled: () => autoReconnect,
        deviceName: 'Meshtastic b702',
      );
    }

    test('keeps retrying past the opening schedule until it connects', () {
      fakeAsync((async) {
        observe(() async {
          calls++;
          return false;
        });
        states.add(DeviceConnectionState.disconnected);

        // 5 s + 15 s opening schedule, then ten steady attempts.
        async.elapse(const Duration(seconds: 20));
        expect(calls, 2);
        async.elapse(BackgroundReconnectManager.steadyRetryDelay * 10);
        expect(calls, 12);
        expect(manager.attempt, 12);

        states.add(DeviceConnectionState.connected);
        async.elapse(BackgroundReconnectManager.steadyRetryDelay * 3);
        expect(calls, 12);
        expect(manager.attempt, 0);
      });
    });

    test('stops when the user disconnects', () {
      fakeAsync((async) {
        observe(() async {
          calls++;
          return false;
        });
        states.add(DeviceConnectionState.disconnected);
        async.elapse(const Duration(seconds: 20));
        expect(calls, 2);

        userDisconnected = true;
        async.elapse(BackgroundReconnectManager.steadyRetryDelay * 5);
        expect(calls, 2);
      });
    });

    test('never starts a cycle while auto-reconnect is off', () {
      fakeAsync((async) {
        autoReconnect = false;
        observe(() async {
          calls++;
          return false;
        });
        states.add(DeviceConnectionState.disconnected);
        async.elapse(BackgroundReconnectManager.steadyRetryDelay * 5);
        expect(calls, 0);
        expect(manager.isActive, isFalse);
      });
    });

    test('stops when auto-reconnect is turned off mid-cycle', () {
      fakeAsync((async) {
        observe(() async {
          calls++;
          return false;
        });
        states.add(DeviceConnectionState.disconnected);
        async.elapse(const Duration(seconds: 20));
        expect(calls, 2);

        autoReconnect = false;
        async.elapse(BackgroundReconnectManager.steadyRetryDelay * 5);
        expect(calls, 2);
        expect(manager.isActive, isFalse);
      });
    });

    test('resumes after a hand-off to another reconnect path fails', () {
      fakeAsync((async) {
        // The first attempt finds the transport already connecting and
        // reports success without connecting itself.
        var handOff = true;
        observe(() async {
          calls++;
          if (handOff) {
            handOff = false;
            return true;
          }
          return false;
        });
        states.add(DeviceConnectionState.disconnected);
        async.elapse(const Duration(seconds: 5));
        expect(calls, 1);

        // The other path fails: the transport reports disconnected again.
        states.add(DeviceConnectionState.disconnected);
        async.elapse(const Duration(seconds: 15));
        expect(calls, 2);
        async.elapse(BackgroundReconnectManager.steadyRetryDelay);
        expect(calls, 3);
      });
    });
  });
}
