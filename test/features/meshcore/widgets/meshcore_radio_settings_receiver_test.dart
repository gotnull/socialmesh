// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Applying radio settings that move the frequency a long way keeps the
// radio receiving: through its AGC reset on firmware with CLI commands, by
// a reboot on older firmware. A short move sends the settings alone.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/meshcore_constants.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_radio_settings_sheet.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/l10n/app_localizations_en.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_frame.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_messages.dart';
import 'package:socialmesh/services/meshcore/protocol/meshcore_session.dart';

final _l10n = AppLocalizationsEn();

MeshCoreRegionPreset _preset(String id) =>
    kMeshCoreRegionPresets.firstWhere((p) => p.id == id);

// Logs what the radio was asked to do: `agc <secs>`, `tune <kHz>`,
// `power <dBm>` and `reboot`.
class _Radio implements MeshCoreTransport {
  final StreamController<Uint8List> _rx =
      StreamController<Uint8List>.broadcast();
  final List<String> log = [];

  /// Fail the reboot write, as a radio that drops the link while it
  /// restarts makes it do.
  bool rebootWriteFails = false;

  @override
  Stream<Uint8List> get rawRxStream => _rx.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> sendRaw(Uint8List data) async {
    if (data.isEmpty) return;
    final command = data[0];
    if (command == MeshCoreCommands.setRadioParams) {
      final freqKhz = ByteData.sublistView(
        data,
        1,
        5,
      ).getUint32(0, Endian.little);
      log.add('tune $freqKhz');
      _ok();
    } else if (command == MeshCoreCommands.setRadioTxPower) {
      log.add('power ${data[1]}');
      _ok();
    } else if (command == MeshCoreCommands.reboot) {
      log.add('reboot');
      if (rebootWriteFails) throw StateError('link dropped');
    } else if (command == MeshCoreCommands.runCliCommand) {
      final line = utf8.decode(data.sublist(1));
      const set = 'set agc.reset.interval ';
      var reply = '> 60';
      if (line.startsWith(set)) {
        log.add('agc ${line.substring(set.length)}');
        reply = 'OK';
      }
      scheduleMicrotask(
        () => receive(MeshCoreResponses.cliReply, utf8.encode(reply)),
      );
    }
  }

  void _ok() => scheduleMicrotask(() => receive(MeshCoreResponses.ok, []));

  void receive(int command, List<int> payload) {
    if (_rx.isClosed) return;
    _rx.add(
      MeshCoreFrame(
        command: command,
        payload: Uint8List.fromList(payload),
      ).toBytes(),
    );
  }

  Future<void> dispose() => _rx.close();
}

List<int> _padded(String value, int width) {
  final bytes = utf8.encode(value);
  return [...bytes, ...List<int>.filled(width - bytes.length, 0)];
}

final _selfInfo = MeshCoreSelfInfo(
  advType: 1,
  txPowerDbm: 20,
  maxLoraTxPower: 22,
  pubKey: Uint8List.fromList(List.generate(32, (i) => 0x40 + (i % 16))),
  freqKhz: 918000,
  bandwidthHz: 250000,
  spreadingFactor: 10,
  codingRate: 5,
  nodeName: 'Bench',
  rawPayload: Uint8List(0),
);

class _SelfInfo extends MeshCoreSelfInfoNotifier {
  @override
  MeshCoreSelfInfoState build() => MeshCoreSelfInfoState.loaded(_selfInfo);

  @override
  Future<void> refresh() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  // Identifies [radio] as firmware [verCode], opens Radio Settings on
  // [preset] and applies it. Returns what the radio was asked to do.
  Future<List<String>> apply(
    WidgetTester tester, {
    required int verCode,
    required MeshCoreRegionPreset preset,
    bool rebootWriteFails = false,
  }) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final radio = _Radio()..rebootWriteFails = rebootWriteFails;
    final session = MeshCoreSession(radio);
    await tester.runAsync(() async {
      final identified = session.getSelfInfo(
        timeout: const Duration(seconds: 2),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      radio.receive(MeshCoreResponses.deviceInfo, [
        verCode,
        175,
        40,
        0x40,
        0xE2,
        0x01,
        0x00,
        ..._padded('3 Dec 2026', 12),
        ..._padded('RAK4631', 40),
        ..._padded('v1.18.0', 20),
        0,
        0,
      ]);
      radio.receive(MeshCoreResponses.selfInfo, [
        1,
        20,
        22,
        ...List<int>.filled(32, 0xAB),
      ]);
      await identified;
    });
    addTearDown(() => tester.runAsync(radio.dispose));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          meshCoreSessionProvider.overrideWithValue(session),
          meshCoreSelfInfoProvider.overrideWith(_SelfInfo.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  onPressed: () => showMeshCoreRadioSettingsSheet(
                    context: ctx,
                    currentSelfInfo: _selfInfo,
                    initialPreset: preset,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    radio.log.clear();

    await tester.tap(find.text(_l10n.meshcoreRadioSettingsApply));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(_l10n.meshcoreRadioApplyConfirmAction));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    return radio.log;
  }

  testWidgets('a long move restarts the receiver through the AGC reset', (
    tester,
  ) async {
    final log = await apply(tester, verCode: 14, preset: _preset('eu_433'));
    expect(log, ['agc 4', 'tune 433650', 'agc 60', 'power 20']);
  });

  testWidgets('a long move on firmware without CLI commands reboots', (
    tester,
  ) async {
    final log = await apply(tester, verCode: 13, preset: _preset('eu_433'));
    expect(log, ['tune 433650', 'power 20', 'reboot']);
  });

  testWidgets('a link dropped by the reboot is not a failed apply', (
    tester,
  ) async {
    final log = await apply(
      tester,
      verCode: 13,
      preset: _preset('eu_433'),
      rebootWriteFails: true,
    );
    expect(log, ['tune 433650', 'power 20', 'reboot']);
    // The sheet closed as for any applied change, and no failure showed.
    expect(find.text(_l10n.meshcoreRadioSettingsApply), findsNothing);
    expect(find.text(_l10n.meshcoreRadioSettingsAppliedFailed), findsNothing);
  });

  testWidgets('a short move sends the settings alone', (tester) async {
    // 918.000 to 915.800 MHz is 2.2 MHz.
    final log = await apply(tester, verCode: 14, preset: _preset('au_default'));
    expect(log, ['tune 915800', 'power 20']);
  });
}
