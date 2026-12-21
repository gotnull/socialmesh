// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/info_table.dart';
import '../../../providers/meshcore_providers.dart';
import 'meshcore_trace_route_builder.dart';

/// Shows the repeaters a received message passed, from the one nearest the
/// sender to the one that delivered it, each named when exactly one known
/// repeater or room server has its hash.
Future<void> showMeshCoreMessagePathSheet(
  BuildContext context, {
  required Uint8List pathBytes,
  required int pathHashSize,
}) {
  return AppBottomSheet.showScrollable<void>(
    context: context,
    title: context.l10n.meshcoreChatInfoPath,
    builder: (controller) => _MessagePathList(
      controller: controller,
      pathBytes: pathBytes,
      pathHashSize: pathHashSize,
    ),
  );
}

class _MessagePathList extends ConsumerWidget {
  const _MessagePathList({
    required this.controller,
    required this.pathBytes,
    required this.pathHashSize,
  });

  final ScrollController controller;
  final Uint8List pathBytes;
  final int pathHashSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final contacts = ref.watch(meshCoreContactsProvider).contacts;
    final size = pathHashSize < 1 ? 1 : pathHashSize;
    final hops = [
      for (var i = 0; i + size <= pathBytes.length; i += size)
        pathBytes.sublist(i, i + size),
    ];
    return ListView(
      key: const ValueKey('meshcore-message-path-list'),
      controller: controller,
      padding: const EdgeInsets.all(AppTheme.spacing16),
      children: [
        InfoTable(
          rows: [
            for (var i = 0; i < hops.length; i++)
              InfoTableRow(
                // lint-allow: hardcoded-string - hop number and hex prefix.
                label: '${i + 1}. ${meshCoreTraceHex(hops[i])}',
                value:
                    meshCoreTraceHopName(hops[i], contacts) ??
                    l10n.meshcoreTraceRouteUnknownHop,
              ),
          ],
        ),
      ],
    );
  }
}
