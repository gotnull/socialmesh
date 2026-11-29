// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/features/meshcore/widgets/meshcore_trace_route_builder.dart';
import 'package:socialmesh/models/meshcore_contact.dart';
import 'package:socialmesh/providers/meshcore_providers.dart';

class _Radio extends Notifier<String> {
  @override
  String build() => '';

  void connect(String prefix) => state = prefix;
}

final _radio = NotifierProvider<_Radio, String>(_Radio.new);

MeshCoreTraceRouteHop _hop(int b) =>
    MeshCoreTraceRouteHop(key: Uint8List.fromList([b]));

void main() {
  test('a route survives a reconnect but not a different radio', () {
    final container = ProviderContainer(
      overrides: [
        meshCoreSelfPubKeyPrefixProvider.overrideWith(
          (ref) => ref.watch(_radio),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(meshCoreTraceRouteProvider, (_, _) {});
    List<MeshCoreTraceRouteHop> hops() =>
        container.read(meshCoreTraceRouteProvider).hops;
    final radio = container.read(_radio.notifier);

    radio.connect('aabbccdd');
    container.read(meshCoreTraceRouteProvider.notifier).add(_hop(0xA0));
    expect(hops(), hasLength(1));

    radio.connect('');
    container.read(_radio);
    expect(hops(), hasLength(1));
    radio.connect('aabbccdd');
    container.read(_radio);
    expect(hops(), hasLength(1));

    radio.connect('11223344');
    container.read(_radio);
    expect(hops(), isEmpty);
  });

  test('moving, reversing and removing hops', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(meshCoreTraceRouteProvider.notifier);
    List<int> order() => [
      for (final h in container.read(meshCoreTraceRouteProvider).hops)
        h.key.first,
    ];
    for (final b in [1, 2, 3]) {
      notifier.add(_hop(b));
    }

    // ReorderableListView counts the target index before removal.
    notifier.move(0, 3);
    expect(order(), [2, 3, 1]);
    notifier.move(2, 0);
    expect(order(), [1, 2, 3]);
    notifier.reverse();
    expect(order(), [3, 2, 1]);
    notifier.removeAt(1);
    expect(order(), [3, 1]);
    notifier.clear();
    expect(order(), isEmpty);
  });

  test('a typed prefix is 1, 2 or 4 bytes of hex', () {
    expect(parseMeshCoreTraceHopPrefix('a3'), [0xA3]);
    expect(parseMeshCoreTraceHopPrefix('A3 f1'), [0xA3, 0xF1]);
    expect(parseMeshCoreTraceHopPrefix('01020304'), [1, 2, 3, 4]);
    expect(parseMeshCoreTraceHopPrefix('abc'), isNull);
    expect(parseMeshCoreTraceHopPrefix('a3f1c2'), isNull);
    expect(parseMeshCoreTraceHopPrefix('ridge'), isNull);
    expect(parseMeshCoreTraceHopPrefix(''), isNull);
  });

  test('a typed hop shorter than the hash size blocks the request', () {
    const draft = MeshCoreTraceRouteDraft();
    final route = draft.copyWith(hops: [_hop(0xEE)]);
    expect(route.request?.path, [0xEE]);
    expect(route.copyWith(hashSize: 2).request, isNull);
  });

  test('a hop is named by its repeater, or by a lone companion', () {
    MeshCoreContact c(String name, List<int> key, int type) => MeshCoreContact(
      publicKey: Uint8List.fromList([
        ...key,
        ...List.filled(32 - key.length, 0),
      ]),
      name: name,
      type: type,
      pathLength: -1,
      path: Uint8List(0),
      lastSeen: DateTime(2026, 11, 29),
    );
    final contacts = [
      c('Ridge', [0xA0, 0x01], MeshCoreAdvType.repeater),
      c('Bay', [0xA0, 0x02], MeshCoreAdvType.repeater),
      c('TerryDev2', [0x79, 0x42], MeshCoreAdvType.chat),
      c('Phone A', [0x55, 0x01], MeshCoreAdvType.chat),
      c('Phone B', [0x55, 0x02], MeshCoreAdvType.chat),
      c('Hill', [0x79, 0x99], MeshCoreAdvType.sensor),
    ];

    expect(meshCoreTraceHopName([0xA0, 0x01], contacts), 'Ridge');
    expect(meshCoreTraceHopName([0xA0], contacts), isNull);
    // A companion with client repeat on carries a hop like a repeater.
    expect(meshCoreTraceHopName([0x79, 0x42], contacts), 'TerryDev2');
    expect(meshCoreTraceHopName([0x79], contacts), isNull);
    expect(meshCoreTraceHopName([0x55], contacts), isNull);
    expect(meshCoreTraceHopName([0xEE], contacts), isNull);
  });

  test('a contact route loads as hops to edit', () {
    MeshCoreContact c(String name, List<int> key, int type) => MeshCoreContact(
      publicKey: Uint8List.fromList([
        ...key,
        ...List.filled(32 - key.length, 0),
      ]),
      name: name,
      type: type,
      pathLength: -1,
      path: Uint8List(0),
      lastSeen: DateTime(2026, 11, 29),
    );
    final ridge = c('Ridge', [0xA0, 0x01], MeshCoreAdvType.repeater);
    final bay = c('Bay', [0xB0, 0x01], MeshCoreAdvType.repeater);
    final bay2 = c('Bay 2', [0xB0, 0x02], MeshCoreAdvType.repeater);
    final target = c('TerryDev2', [0x79, 0x42], MeshCoreAdvType.chat);
    final contacts = [ridge, bay, bay2, target];
    MeshCoreTraceRouteHop hopFor(List<int> hash) => meshCoreTraceRouteHopFor(
      Uint8List.fromList(hash),
      target: target,
      contacts: contacts,
    );

    // A known repeater brings its whole key, so a wider hash still works.
    expect(hopFor([0xA0]).contact, ridge);
    expect(hopFor([0xA0]).hashAt(2), [0xA0, 0x01]);
    // Two repeaters share B0: the hop stays the hash.
    expect(hopFor([0xB0]).contact, isNull);
    expect(hopFor([0xB0]).key, [0xB0]);
    expect(hopFor([0x79]).contact, target);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(meshCoreTraceRouteProvider.notifier)
      ..setReturnSameWay(false)
      ..add(_hop(0xEE));
    notifier.load([
      hopFor([0xA0]),
      hopFor([0x79]),
    ], hashSize: 2);
    final draft = container.read(meshCoreTraceRouteProvider);
    expect(draft.hops.map((h) => h.contact), [ridge, target]);
    expect(draft.hashSize, 2);
    expect(draft.returnSameWay, isTrue);
    expect(draft.request!.path, [0xA0, 0x01, 0x79, 0x42, 0xA0, 0x01]);
  });
}
