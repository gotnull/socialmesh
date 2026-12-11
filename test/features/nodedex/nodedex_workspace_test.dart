// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/widgets/no_selection_placeholder.dart';
import 'package:socialmesh/features/navigation/widgets/nav_rail.dart';
import 'package:socialmesh/features/nodedex/album/album_constants.dart';
import 'package:socialmesh/features/nodedex/album/album_providers.dart';
import 'package:socialmesh/features/nodedex/album/collection_slot.dart';
import 'package:socialmesh/features/nodedex/models/node_activity_event.dart';
import 'package:socialmesh/features/nodedex/models/nodedex_entry.dart';
import 'package:socialmesh/features/nodedex/providers/nodedex_providers.dart';
import 'package:socialmesh/features/nodedex/screens/nodedex_detail_screen.dart';
import 'package:socialmesh/features/nodedex/screens/nodedex_screen.dart';
import 'package:socialmesh/features/nodedex/screens/nodedex_shell_screen.dart';
import 'package:socialmesh/features/nodedex/services/nodedex_database.dart';
import 'package:socialmesh/features/nodedex/services/nodedex_sqlite_store.dart';
import 'package:socialmesh/features/nodedex/services/sigil_generator.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/accessibility_providers.dart';
import 'package:socialmesh/providers/app_providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/shell_fixture.dart';
import '../../support/viewports.dart';

// NodeDex's list-detail layout (docs/research/adaptive-ui/README.md, C4,
// K-C36): the rail and the picked node's page beside the list on two-pane
// windows, never on screen twice, and opened full screen when two panes
// become one.

Viewport _viewport(String name) =>
    allViewports.firstWhere((v) => v.name == name);

final _phone = _viewport('iPhone SE portrait');
final _wide = _viewport('iPad Air 11 landscape');

const _first = 0x2000000a;
const _second = 0x2000000b;

NodeDexEntry _entry(int nodeNum, String name) => NodeDexEntry(
  nodeNum: nodeNum,
  firstSeen: DateTime(2025, 1, 1, 12),
  lastSeen: DateTime(2025, 1, 14, 15, 30),
  encounterCount: 3,
  sigil: SigilGenerator.generate(nodeNum),
  lastKnownName: name,
);

final _entries = {
  _first: _entry(_first, 'Dex Fixture A'),
  _second: _entry(_second, 'Dex Fixture B'),
};

class _Entries extends NodeDexNotifier {
  @override
  Map<int, NodeDexEntry> build() => _entries;
}

class _Nodes extends NodesNotifier {
  @override
  Map<int, MeshNode> build() => {
    for (final e in _entries.values)
      e.nodeNum: MeshNode(
        nodeNum: e.nodeNum,
        longName: e.lastKnownName,
        lastHeard: DateTime(2025, 1, 14, 15, 30),
      ),
  };
}

class _AlbumMode extends AlbumViewModeNotifier {
  @override
  AlbumViewMode build() => AlbumViewMode.album;
}

Finder _cardFor(int nodeNum) => find.byWidgetPredicate(
  (w) => w is FilledSlot && w.entry.nodeNum == nodeNum,
);

Finder _pageFor(int nodeNum) => find.byWidgetPredicate(
  (w) => w is NodeDexDetailScreen && w.nodeNum == nodeNum,
  skipOffstage: false,
);

Iterable<NodeDexDetailScreen> _fullScreen(WidgetTester tester, int nodeNum) =>
    tester
        .widgetList<NodeDexDetailScreen>(_pageFor(nodeNum))
        .where((w) => !w.inPane);

void main() {
  late NodeDexSqliteStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    NodeDexNotifier.coSeenFlushIntervalOverride = const Duration(hours: 1);
  });

  setUp(() async {
    store = NodeDexSqliteStore(
      NodeDexDatabase(dbPathOverride: inMemoryDatabasePath),
      saveDebounceDuration: Duration.zero,
    );
    await store.init();
  });

  tearDown(() async => store.dispose());

  tearDownAll(NodeDexNotifier.resetTestOverrides);

  // Opens NodeDex as a route over a home screen, as the app does.
  Future<NavigatorState> openNodeDex(
    WidgetTester tester,
    Viewport v, {
    bool album = false,
  }) async {
    v.applyTo(tester);
    await pumpStandaloneScreen(
      tester,
      const SizedBox.shrink(),
      adaptiveLayout: true,
      overrides: [
        nodeDexStoreProvider.overrideWith((ref) => store),
        nodeDexProvider.overrideWith(_Entries.new),
        nodesProvider.overrideWith(_Nodes.new),
        nodeActivityTimelineProvider.overrideWith(
          (ref, nodeNum) async => const <NodeActivityEvent>[],
        ),
        reduceMotionEnabledProvider.overrideWithValue(true),
        if (album) albumViewModeProvider.overrideWith(_AlbumMode.new),
      ],
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const NodeDexShellScreen()),
    );
    await tester.pumpAndSettle();
    return navigator;
  }

  // The NodeDex page animates without end, so waits are fixed, long enough
  // for a route transition.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pick(WidgetTester tester, String name) async {
    await tester.tap(find.text(name).first);
    await settle(tester);
  }

  testWidgets('two panes: rail, placeholder, then the picked page beside '
      'the list', (tester) async {
    await openNodeDex(tester, _wide);
    expect(find.byType(NavRail), findsOneWidget);
    expect(find.byType(NoSelectionPlaceholder), findsOneWidget);

    await pick(tester, 'Dex Fixture A');
    final page = tester.widget<NodeDexDetailScreen>(_pageFor(_first));
    expect(page.inPane, isTrue);
    expect(_fullScreen(tester, _first), isEmpty, reason: 'no route pushed');

    await pick(tester, 'Dex Fixture B');
    expect(_pageFor(_first), findsNothing);
    expect(tester.widget<NodeDexDetailScreen>(_pageFor(_second)).inPane, true);
    await unmountShell(tester);
  });

  testWidgets('the page in the pane has no back button', (tester) async {
    await openNodeDex(tester, _wide);
    await pick(tester, 'Dex Fixture A');
    expect(
      find.descendant(of: _pageFor(_first), matching: find.byType(BackButton)),
      findsNothing,
      reason: 'a back button there would close NodeDex',
    );
    await unmountShell(tester);
  });

  testWidgets('the picked row is marked for VoiceOver', (tester) async {
    await openNodeDex(tester, _wide);
    await pick(tester, 'Dex Fixture A');
    expect(
      tester.getSemantics(find.text('Dex Fixture A').first),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Dex Fixture B').first),
      isNot(isSemantics(isSelected: true)),
    );
    await unmountShell(tester);
  });

  testWidgets('album beside the pane: cards sized to the list, the picked '
      'card marked', (tester) async {
    await openNodeDex(tester, _wide, album: true);
    final listWidth = tester.getSize(find.byType(NodeDexScreen)).width;
    expect(listWidth, lessThan(AlbumConstants.expandedBreakpoint));
    expect(
      tester.getSize(_cardFor(_first)).width,
      greaterThanOrEqualTo(AlbumConstants.minSlotWidth),
      reason: 'columns follow the list, not the window',
    );
    Size label(String text) => tester.getSize(find.text(text));
    expect(
      label('ENCOUNTERS').height,
      lessThanOrEqualTo(label('NODES').height),
      reason: 'cover label on one line, not broken inside the word',
    );

    await tester.tap(_cardFor(_first));
    await settle(tester);
    expect(tester.widget<NodeDexDetailScreen>(_pageFor(_first)).inPane, true);
    expect(
      tester.getSemantics(_cardFor(_first)),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(_cardFor(_second)),
      isNot(isSemantics(isSelected: true)),
    );
    await unmountShell(tester);
  });

  testWidgets('one pane: a tap opens the page full screen', (tester) async {
    await openNodeDex(tester, _phone);
    expect(find.byType(NavRail), findsNothing);
    await pick(tester, 'Dex Fixture A');
    expect(_fullScreen(tester, _first), hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('two panes becoming one opens the picked page full screen, '
      'once', (tester) async {
    await openNodeDex(tester, _wide);
    await pick(tester, 'Dex Fixture A');

    _phone.applyTo(tester);
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(
        _pageFor(_first).evaluate().length,
        lessThanOrEqualTo(1),
        reason: 'page on screen twice at frame $i',
      );
    }
    await settle(tester);
    expect(_fullScreen(tester, _first), hasLength(1));
    await unmountShell(tester);
  });

  testWidgets('the pane steps aside while the picked page is open full '
      'screen', (tester) async {
    final navigator = await openNodeDex(tester, _wide);
    await pick(tester, 'Dex Fixture A');

    navigator.push(nodeDexDetailRoute(_first));
    const frame = Duration(milliseconds: 16);
    for (var i = 0; i < 40; i++) {
      await tester.pump(frame);
      expect(
        _pageFor(_first).evaluate().length,
        lessThanOrEqualTo(1),
        reason: 'page on screen twice at frame $i',
      );
    }
    await unmountShell(tester);
  });
}
