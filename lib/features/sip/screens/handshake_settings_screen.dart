// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Handshake settings: whether people nearby can find you, whether you
// answer profile requests, whether Handshake requests are on, and
// clearing the People nearby list. Built on the inner-settings
// primitives (SettingsSectionHeader, SettingsTile, ThemedSwitch).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animations.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/platform_text_scale.dart';
import '../../../core/widgets/settings_primitives.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import '../../../utils/snackbar.dart';

/// Handshake settings screen, opened from the Handshake overflow menu.
class HandshakeSettingsScreen extends ConsumerStatefulWidget {
  const HandshakeSettingsScreen({super.key});

  @override
  ConsumerState<HandshakeSettingsScreen> createState() =>
      _HandshakeSettingsScreenState();
}

class _HandshakeSettingsScreenState
    extends ConsumerState<HandshakeSettingsScreen>
    with LifecycleSafeMixin<HandshakeSettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final discoverable = ref.watch(meshPrivacyDiscoverableProvider);
    final profileSharing = ref.watch(meshPrivacyProfileSharingProvider);
    final requestsOn = ref.watch(meshPrivacyDmAvailableProvider);

    return FullSystemTextScale(
      child: GlassScaffold(
        title: l10n.handshakeSettingsTitle,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
            sliver: SliverList.list(
              children: [
                SettingsSectionHeader(
                  title: l10n.meshExplorerPrivacySectionVisibility,
                ),
                _SwitchTile(
                  icon: Icons.visibility_outlined,
                  title: l10n.meshExplorerPrivacyDiscoverable,
                  subtitle: l10n.handshakeSettingsDiscoverableSub,
                  value: discoverable,
                  onChanged: (value) => ref
                      .read(meshPrivacyDiscoverableProvider.notifier)
                      .setEnabled(value),
                ),
                const SizedBox(height: AppTheme.spacing16),
                SettingsSectionHeader(
                  title: l10n.meshExplorerPrivacySectionSharing,
                ),
                _SwitchTile(
                  icon: Icons.handshake_outlined,
                  title: l10n.handshakeSettingsRequests,
                  subtitle: l10n.handshakeSettingsRequestsSub,
                  value: requestsOn,
                  onChanged: (value) => ref
                      .read(meshPrivacyDmAvailableProvider.notifier)
                      .setEnabled(value),
                ),
                _SwitchTile(
                  icon: Icons.person_outline,
                  title: l10n.handshakeSettingsProfileSharing,
                  subtitle: l10n.handshakeSettingsProfileSharingSub,
                  value: profileSharing,
                  onChanged: (value) => ref
                      .read(meshPrivacyProfileSharingProvider.notifier)
                      .setEnabled(value),
                ),
                const SizedBox(height: AppTheme.spacing16),
                SettingsSectionHeader(title: l10n.handshakeSectionPeopleNearby),
                SettingsTile(
                  icon: Icons.delete_outline,
                  iconColor: SemanticColors.error,
                  title: l10n.handshakeSettingsClearPeople,
                  subtitle: l10n.handshakeSettingsClearPeopleSub,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  onTap: _confirmClear,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear() async {
    ref.read(hapticServiceProvider).trigger(HapticType.medium);
    final l10n = context.l10n;
    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.handshakeSettingsClearConfirmTitle,
      message: l10n.handshakeSettingsClearConfirmBody,
      confirmLabel: l10n.handshakeSettingsClearConfirmAction,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    // Success is reported only when the discovery service was there to
    // clear; without it nothing was removed.
    final discovery = ref.read(sipDiscoveryProvider);
    if (discovery == null) {
      ref.read(hapticServiceProvider).trigger(HapticType.error);
      showErrorSnackBar(context, l10n.handshakeSettingsClearFailed);
      return;
    }
    discovery.clearPeerCache();
    ref.read(hapticServiceProvider).trigger(HapticType.success);
    showSuccessSnackBar(context, l10n.handshakeSettingsCleared);
  }
}

/// A setting with a switch. The whole row toggles it, and a screen reader
/// hears the title, the explanation and the on or off state as one item.
class _SwitchTile extends ConsumerWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void toggle(bool next) {
      ref.read(hapticServiceProvider).trigger(HapticType.selection);
      onChanged(next);
    }

    return MergeSemantics(
      child: SettingsTile(
        icon: icon,
        title: title,
        subtitle: subtitle,
        crossAxisAlignment: CrossAxisAlignment.start,
        onTap: () => toggle(!value),
        trailing: ThemedSwitch(value: value, onChanged: toggle),
      ),
    );
  }
}
