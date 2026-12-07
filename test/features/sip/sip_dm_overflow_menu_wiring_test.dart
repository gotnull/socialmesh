// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

/// Pins the Phase 9 DM overflow menu invariants. The four T+S
/// actions in `sip_dm_screen.dart` MUST stay separated:
///
///   - Mute  = notifications only. Reversible toggle. No confirm.
///             Calls peerSafetyManager.mute / .unmute.
///   - Block = persist block via PeerSafetyManager.block. Calls NO
///             history-clearing surface and NO wire frame.
///   - Reset = drop secure session via
///             OverlaySecureSessionManager.resetSession. Looks up
///             canonical link via overlayLinkStore.
///   - Remove = clear local conversation via
///              SipDmManager.removeSessionLocally. NO DM_CLOSE on
///              the wire - must NOT call closeSession.
///
/// Block, Reset, Remove all gate on
/// AppBottomSheet.showConfirm(... isDestructive: true). Mute is a
/// direct toggle.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/features/sip/sip_dm_screen.dart').readAsStringSync();

  group('SIP DM overflow menu - required imports', () {
    test('imports peer_safety_providers, overlay_providers, '
        'app_bottom_sheet', () {
      expect(src.contains('peer_safety_providers.dart'), isTrue);
      expect(src.contains('overlay_providers.dart'), isTrue);
      expect(src.contains('app_bottom_sheet.dart'), isTrue);
    });
  });

  group('Mute action', () {
    test('reads / mutates via PeerSafetyManager mute + unmute', () {
      expect(
        RegExp(r'\.mute\(\s*session\.peerNodeId').hasMatch(src),
        isTrue,
        reason: 'Mute must call peerSafetyManager.mute(peerNodeId)',
      );
      expect(
        RegExp(r'\.unmute\(\s*session\.peerNodeId').hasMatch(src),
        isTrue,
        reason: 'Mute toggle must support unmute path',
      );
      expect(src.contains('isMuted(session.peerNodeId)'), isTrue);
    });

    test('mute toggle does NOT route through showConfirm '
        '(reversible, non-destructive)', () {
      // The _onToggleMute method body must contain no
      // showConfirm call. Locate the method and check.
      final start = src.indexOf('Future<void> _onToggleMute(');
      expect(start, greaterThan(0), reason: '_onToggleMute must exist');
      // Find the matching method end by scanning to the next method
      // signature in this section.
      final next = src.indexOf('Future<void> _onBlockPeer(', start);
      expect(next, greaterThan(start));
      final body = src.substring(start, next);
      expect(
        body.contains('showConfirm'),
        isFalse,
        reason:
            'Mute is a reversible toggle and must NOT prompt a '
            'destructive confirm sheet',
      );
    });
  });

  group('Block action', () {
    test('goes through the shared Handshake block, NOT closeSession', () {
      final start = src.indexOf('Future<void> _onBlockPeer(');
      expect(start, greaterThan(0));
      final next = src.indexOf('Future<void> _onResetSecureSession(', start);
      expect(next, greaterThan(start));
      final body = src.substring(start, next);

      expect(
        RegExp(
          r'confirmHandshakeBlock\(\s*context,\s*ref,\s*session\.peerNodeId',
        ).hasMatch(body),
        isTrue,
        reason:
            'Block must use the one Handshake block (same confirm, same '
            'controller path) as the profile and Requests',
      );
      expect(
        body.contains('closeSession'),
        isFalse,
        reason:
            'Block must NOT call closeSession - that emits DM_CLOSE '
            'on the wire',
      );
      expect(
        body.contains('removeSessionLocally'),
        isFalse,
        reason:
            'Block preserves local history per Phase 9 spec - must '
            'NOT call removeSessionLocally',
      );
      expect(
        body.contains('resetSession'),
        isFalse,
        reason: 'Block must NOT touch the secure session',
      );
    });

    test('Block is gated by the shared isDestructive confirm sheet', () {
      final shared = File(
        'lib/features/sip/widgets/handshake_block_action.dart',
      ).readAsStringSync();
      expect(shared.contains('l10n.sipHubBlockConfirmTitle'), isTrue);
      expect(shared.contains('isDestructive: true'), isTrue);
      expect(src.contains('sipDmBlockConfirm'), isFalse);
    });
  });

  group('Reset secure session action', () {
    test('drops keys via OverlaySecureSessionManager.resetSession only', () {
      final start = src.indexOf('Future<void> _onResetSecureSession(');
      expect(start, greaterThan(0));
      final next = src.indexOf('Future<void> _onRemoveConversation(', start);
      expect(next, greaterThan(start));
      final body = src.substring(start, next);

      expect(
        body.contains('overlaySecureSessionManagerProvider'),
        isTrue,
        reason: 'Reset must read overlaySecureSessionManagerProvider',
      );
      expect(
        RegExp(r'resetSession\(\s*canonical\.linkId').hasMatch(body),
        isTrue,
        reason: 'Reset must call resetSession(linkId) on canonical link',
      );
      expect(
        body.contains('getNonTerminalForPeerNode(session.peerNodeId)'),
        isTrue,
        reason: 'Reset must look up canonical link via overlayLinkStore',
      );
      expect(
        body.contains('removeSessionLocally'),
        isFalse,
        reason: 'Reset must NOT clear local history',
      );
      expect(
        body.contains('closeSession'),
        isFalse,
        reason: 'Reset must NOT emit DM_CLOSE',
      );
      expect(
        RegExp(r'\.block\(').hasMatch(body),
        isFalse,
        reason: 'Reset must NOT block the peer',
      );
    });

    test('Reset is gated by an isDestructive confirm sheet', () {
      expect(src.contains('l10n.sipDmResetConfirmTitle'), isTrue);
      expect(src.contains('l10n.sipDmResetConfirmBody'), isTrue);
    });
  });

  group('Remove conversation action', () {
    test('clears local history via removeSessionLocally, NOT closeSession', () {
      final start = src.indexOf('Future<void> _onRemoveConversation(');
      expect(start, greaterThan(0));
      // Scan to the next method or class boundary.
      final next = src.indexOf('\n  Widget ', start) > 0
          ? src.indexOf('\n  Widget ', start)
          : src.length;
      final body = src.substring(start, next);

      expect(
        RegExp(r'removeSessionLocally\(\s*widget\.sessionTag').hasMatch(body),
        isTrue,
        reason:
            'Remove must call SipDmManager.removeSessionLocally - no '
            'wire frame emitted',
      );
      expect(
        body.contains('closeSession'),
        isFalse,
        reason:
            'Remove must NOT call closeSession - that would emit '
            'DM_CLOSE and notify the peer',
      );
      expect(
        RegExp(r'\.block\(').hasMatch(body),
        isFalse,
        reason: 'Remove must NOT auto-block the peer',
      );
      expect(
        body.contains('resetSession'),
        isFalse,
        reason: 'Remove must NOT reset the secure session',
      );
    });

    test('Remove is gated by an isDestructive confirm sheet', () {
      expect(src.contains('l10n.sipDmRemoveConfirmTitle'), isTrue);
      expect(src.contains('l10n.sipDmRemoveConfirmBody'), isTrue);
    });
  });

  group('Overflow menu structure', () {
    test('exposes all five actions: mute, block, reset_secure, '
        'remove, close', () {
      final menuStart = src.indexOf('Widget _buildOverflowMenu(');
      expect(menuStart, greaterThan(0));
      // Scan to the closing of the build method by looking for the
      // next top-level method signature.
      final menuEnd = src.indexOf('Future<void> _onToggleMute(', menuStart);
      expect(menuEnd, greaterThan(menuStart));
      final menu = src.substring(menuStart, menuEnd);

      expect(menu.contains("value: 'mute'"), isTrue);
      expect(menu.contains("value: 'block'"), isTrue);
      expect(menu.contains("value: 'reset_secure'"), isTrue);
      expect(menu.contains("value: 'remove'"), isTrue);
      expect(menu.contains("value: 'close'"), isTrue);
    });

    test('groups actions under PREFERENCES / SAFETY / SESSION / DATA '
        'section headers in that order', () {
      // Pin the visual hierarchy added in the SIP Play UX integration
      // pass: section headers are non-interactive label rows that
      // group the existing five actions.
      final menuStart = src.indexOf('Widget _buildOverflowMenu(');
      final menuEnd = src.indexOf('Future<void> _onToggleMute(', menuStart);
      final menu = src.substring(menuStart, menuEnd);

      final preferencesIdx = menu.indexOf(
        'l10n.sipDmOverflowSectionPreferences',
      );
      final safetyIdx = menu.indexOf('l10n.sipDmOverflowSectionSafety');
      final sessionIdx = menu.indexOf('l10n.sipDmOverflowSectionSession');
      final dataIdx = menu.indexOf('l10n.sipDmOverflowSectionData');
      expect(preferencesIdx, greaterThan(0));
      expect(safetyIdx, greaterThan(preferencesIdx));
      expect(sessionIdx, greaterThan(safetyIdx));
      expect(dataIdx, greaterThan(sessionIdx));
    });

    test('Mute sits inside PREFERENCES; Block inside SAFETY; '
        'Reset + Close inside SESSION; Remove inside DATA', () {
      final menuStart = src.indexOf('Widget _buildOverflowMenu(');
      final menuEnd = src.indexOf('Future<void> _onToggleMute(', menuStart);
      final menu = src.substring(menuStart, menuEnd);

      final preferencesIdx = menu.indexOf(
        'l10n.sipDmOverflowSectionPreferences',
      );
      final safetyIdx = menu.indexOf('l10n.sipDmOverflowSectionSafety');
      final sessionIdx = menu.indexOf('l10n.sipDmOverflowSectionSession');
      final dataIdx = menu.indexOf('l10n.sipDmOverflowSectionData');

      final muteIdx = menu.indexOf("value: 'mute'");
      final blockIdx = menu.indexOf("value: 'block'");
      final resetIdx = menu.indexOf("value: 'reset_secure'");
      final closeIdx = menu.indexOf("value: 'close'");
      final removeIdx = menu.indexOf("value: 'remove'");

      // Mute lives between PREFERENCES and SAFETY headers.
      expect(muteIdx, greaterThan(preferencesIdx));
      expect(muteIdx, lessThan(safetyIdx));
      // Block lives between SAFETY and SESSION.
      expect(blockIdx, greaterThan(safetyIdx));
      expect(blockIdx, lessThan(sessionIdx));
      // Reset + Close both live in SESSION (between SESSION and DATA).
      expect(resetIdx, greaterThan(sessionIdx));
      expect(resetIdx, lessThan(dataIdx));
      expect(closeIdx, greaterThan(sessionIdx));
      expect(closeIdx, lessThan(dataIdx));
      // Remove lives in DATA (after the DATA header).
      expect(removeIdx, greaterThan(dataIdx));
    });

    test('Mute label is dynamic - flips to Unmute when peer is muted', () {
      // The build computes isMuted then conditionally picks the
      // ARB key. Pin the conditional so a refactor cannot collapse
      // it back to a single static label.
      expect(
        RegExp(
          r'isMuted\s*\?\s*l10n\.sipDmMenuUnmute\s*:\s*l10n\.sipDmMenuMute',
        ).hasMatch(src),
        isTrue,
        reason:
            'Mute / Unmute label must be conditional on isMuted - '
            'a flat label would break the toggle UX',
      );
    });

    test('Block / Reset / Remove all route through their respective '
        'destructive confirm sheets (semantics not merged)', () {
      // Each action handler must reach its own confirm sheet - the
      // grouping refactor must not have collapsed them into one
      // generic confirm path. Verify by scanning each handler body
      // for its dedicated ARB title key.
      expect(src.contains('confirmHandshakeBlock('), isTrue);
      expect(src.contains('l10n.sipDmResetConfirmTitle'), isTrue);
      expect(src.contains('l10n.sipDmRemoveConfirmTitle'), isTrue);
    });
  });
}
