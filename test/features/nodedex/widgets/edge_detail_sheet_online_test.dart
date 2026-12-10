// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The link sheet marks an endpoint online only when it was heard within the
// online window, not merely because the node is in the node list.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/features/nodedex/models/nodedex_entry.dart';
import 'package:socialmesh/features/nodedex/widgets/edge_detail_sheet.dart';
import 'package:socialmesh/l10n/app_localizations.dart';
import 'package:socialmesh/models/mesh_models.dart';
import 'package:socialmesh/providers/app_providers.dart';

const _heardNow = 0x1111;
const _heardDaysAgo = 0x2222;

class _Nodes extends NodesNotifier {
  @override
  Map<int, MeshNode> build() {
    final now = DateTime.now();
    return {
      _heardNow: MeshNode(nodeNum: _heardNow, lastHeard: now),
      _heardDaysAgo: MeshNode(
        nodeNum: _heardDaysAgo,
        lastHeard: now.subtract(const Duration(days: 3)),
      ),
    };
  }
}

Finder _onlineDots() => find.byWidgetPredicate((widget) {
  if (widget is! Container) return false;
  final decoration = widget.decoration;
  return decoration is BoxDecoration &&
      decoration.shape == BoxShape.circle &&
      decoration.color == AppTheme.successGreen;
});

void main() {
  testWidgets('only the endpoint heard recently shows the online dot', (
    tester,
  ) async {
    final container = ProviderContainer.test(
      overrides: [nodesProvider.overrideWith(_Nodes.new)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme(AccentColors.magenta),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: EdgeDetailSheet(
                fromNodeNum: _heardNow,
                toNodeNum: _heardDaysAgo,
                relationship: CoSeenRelationship.initial(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_onlineDots(), findsOneWidget);
  });
}
