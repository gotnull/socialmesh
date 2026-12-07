// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// One face per person on every Handshake surface: the NodeDex sigil
// seeded by the node id, so the same person never changes avatar between
// a list row and their profile.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../nodedex/models/sigil_evolution.dart';
import '../../nodedex/providers/nodedex_providers.dart';
import '../../nodedex/widgets/sigil_painter.dart';

/// Sigil avatar for a Handshake person. Decorative: the name beside it
/// carries the meaning, so it is excluded from semantics.
class HandshakePersonAvatar extends ConsumerWidget {
  const HandshakePersonAvatar({
    super.key,
    required this.nodeId,
    required this.size,
  });

  final int nodeId;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(nodeDexEntryProvider(nodeId));
    final patina = ref.watch(nodeDexPatinaProvider(nodeId));
    final trait = ref.watch(nodeDexTraitProvider(nodeId));
    // SigilAvatar falls back to the node-id generated sigil when NodeDex
    // has no stored entry yet.
    return ExcludeSemantics(
      child: SigilAvatar(
        sigil: entry?.sigil,
        nodeNum: nodeId,
        size: size,
        evolution: SigilEvolution.fromPatina(
          patina.score,
          trait: trait.primary,
        ),
      ),
    );
  }
}
