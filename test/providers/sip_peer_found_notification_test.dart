// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// A newly found Handshake peer is announced by notification only once the
// user has seen the Handshake introduction, with notifications on, and not
// while a Handshake screen is in front of them.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/providers/sip_providers.dart';

bool _notify({
  bool onboardingSeen = true,
  bool notificationsEnabled = true,
  bool appForeground = false,
  bool handshakeOnScreen = false,
}) => shouldNotifyHandshakePeerFound(
  onboardingSeen: onboardingSeen,
  notificationsEnabled: notificationsEnabled,
  appForeground: appForeground,
  handshakeOnScreen: handshakeOnScreen,
);

void main() {
  test('shown in the background once the introduction was seen', () {
    expect(_notify(), isTrue);
  });

  test('not before the Handshake introduction was seen', () {
    expect(_notify(onboardingSeen: false), isFalse);
  });

  test('not with notifications turned off', () {
    expect(_notify(notificationsEnabled: false), isFalse);
  });

  test('not while a Handshake screen is in front of the user', () {
    expect(_notify(appForeground: true, handshakeOnScreen: true), isFalse);
  });

  test('shown in the foreground on any other screen', () {
    expect(_notify(appForeground: true), isTrue);
  });

  test('a screen still open behind a backgrounded app does not hold it '
      'back', () {
    expect(_notify(handshakeOnScreen: true), isTrue);
  });

  test('open Handshake screens are counted and never go below zero', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final screens = container.read(handshakeScreensOpenProvider.notifier);
    screens
      ..opened()
      ..opened()
      ..closed();
    expect(container.read(handshakeScreensOpenProvider), 1);
    screens
      ..closed()
      ..closed();
    expect(container.read(handshakeScreensOpenProvider), 0);
  });
}
