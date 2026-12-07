// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Shared nearby: services people nearby are sharing, as cards. Names come
// from the service catalogue and the mesh services templates; raw ids
// never appear here. Freshness is shown as a time, never as "Live".

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers/mesh_explorer_providers.dart';
import '../../../services/haptic_service.dart';
import '../../mesh_services/models/mesh_service_localization.dart';
import '../../mesh_services/models/mesh_service_template.dart';
import '../../mesh_services/presentation/mesh_service_presentation.dart';
import '../../mesh_services/screens/service_detail_screen.dart';
import '../models/service_presentation.dart';
import '../providers/handshake_people_providers.dart';
import 'handshake_person_avatar.dart';

/// One card per shared service.
class HandshakeSharedServiceCard extends ConsumerWidget {
  const HandshakeSharedServiceCard({super.key, required this.service});

  final MeshExplorerServiceInfo service;

  static const double _iconBox = AppTheme.spacing48;
  static const double _bylineAvatar = AppTheme.spacing24;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final canonicalType = service.canonicalType;
    final presetId = service.presetId;
    final resolved = canonicalType == null
        ? null
        : MeshServiceCatalog.resolve(
            canonicalType: canonicalType,
            presetId: presetId,
          );
    final spec = canonicalType == null
        ? null
        : MeshServicePresentationRegistry.forType(canonicalType);
    final presentation = ServicePresentationCatalog.forServiceId(
      service.serviceId,
      l10n,
    );
    final typeLabel = canonicalType == null
        ? presentation.title
        : meshServiceTypeName(l10n, canonicalType);
    final title =
        service.metadata ??
        (presetId != null ? meshServicePresetName(l10n, presetId) : typeLabel);
    final blurb = resolved == null
        ? presentation.subtitle
        : meshServiceDisplayDescription(
            l10n,
            canonicalType: canonicalType!,
            presetId: presetId,
          );
    final eyebrow = spec?.discoveryEyebrow(l10n) ?? typeLabel;
    final accent = resolved?.accentColor ?? context.accentColor;
    final icon = resolved?.icon ?? presentation.icon;
    final creator = ref.watch(handshakeDisplayNameProvider(service.nodeId));

    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing8),
      child: Material(
        color: context.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          side: BorderSide(color: context.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: InkWell(
              onTap: () => _open(context, ref, typeLabel, title, icon, accent),
              child: Padding(
                padding: const EdgeInsets.all(AppTheme.spacing12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            width: _iconBox,
                            height: _iconBox,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(
                                AppTheme.radius12,
                              ),
                            ),
                            child: Icon(icon, color: accent),
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacing12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eyebrow,
                                style: context.bodySmallStyle?.copyWith(
                                  color: accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: AppTheme.spacing2),
                              Text(
                                title,
                                style: context.bodyStyle?.copyWith(
                                  color: context.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: AppTheme.spacing4),
                              Text(
                                blurb,
                                style: context.bodySmallStyle?.copyWith(
                                  color: context.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.spacing12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HandshakePersonAvatar(
                          nodeId: service.nodeId,
                          size: _bylineAvatar,
                        ),
                        const SizedBox(width: AppTheme.spacing8),
                        Expanded(
                          child: Text(
                            l10n.meshServicesSharedByPerson(creator),
                            style: context.bodySmallStyle?.copyWith(
                              color: context.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppTheme.spacing8),
                        Text(
                          _freshness(l10n, service.cachedAt),
                          style: context.bodySmallStyle?.copyWith(
                            color: context.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    String typeLabel,
    String title,
    IconData icon,
    Color accent,
  ) async {
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServiceDetailScreen(
          nodeId: service.nodeId,
          serviceId: service.serviceId,
          serviceType: typeLabel,
          serviceTitle: title,
          icon: icon,
          accentColor: accent,
        ),
      ),
    );
  }

  static String _freshness(AppLocalizations l10n, DateTime cachedAt) {
    final elapsed = DateTime.now().difference(cachedAt);
    if (elapsed.inMinutes < 1) return l10n.meshExplorerFreshnessJustNow;
    if (elapsed.inHours < 1) {
      return l10n.meshExplorerFreshnessMinutes(elapsed.inMinutes);
    }
    return l10n.meshExplorerFreshnessHours(elapsed.inHours);
  }
}
