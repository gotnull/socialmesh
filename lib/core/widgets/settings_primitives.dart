// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';

import 'menu_split_view.dart';

import '../theme.dart';

/// Canonical inner-settings section header.
///
/// 12px bold, [BuildContext.textTertiary], `letterSpacing: 1.2`, padding
/// `EdgeInsets.fromLTRB(16, 8, 16, 8)`. Use above a [FieldGroupCard] or a
/// run of [SettingsTile]s in form-style screens (settings, configs,
/// admin, wizards). The wider `docs/CODING_PATTERNS.md` reference calls
/// this `_SectionHeader`; the gold-standard call site is
/// `lib/features/settings/mqtt_config_screen.dart`.
///
/// Distinct from `SectionTitle` (in `section_header.dart`), which is for
/// uppercase labels above an `InfoTable` and uses different padding /
/// weight / letterSpacing. Form sections own their own horizontal
/// padding; data tables sit inside an outer Padding that already does.
class SettingsSectionHeader extends StatelessWidget {
  final String title;

  const SettingsSectionHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 8, 16, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: context.textTertiary,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

/// Canonical inner-settings tile.
///
/// `context.card` background, `radius12`, margin
/// `EdgeInsets.symmetric(horizontal: 16, vertical: 2)`, padding
/// `EdgeInsets.symmetric(horizontal: 16, vertical: 12)`. Renders an
/// icon, a title (`fontSize: 15`, `FontWeight.w500`, `textPrimary`), an
/// optional subtitle (`bodySmallStyle` in `textTertiary`), and an
/// optional trailing widget (typically a `ThemedSwitch` or chevron).
///
/// When [onTap] is non-null, the tile becomes tappable with an InkWell
/// ripple - use this shape for navigation/action rows (e.g. "Reboot
/// device", "Send advertisement"). When [onTap] is null, the tile is a
/// passive container - use this shape for toggle rows whose interactive
/// element is a [trailing] [ThemedSwitch].
///
/// Pair with `ThemedSwitch` for toggles - never raw `Switch`. Gold-
/// standard call sites: `lib/features/settings/mqtt_config_screen.dart`
/// (toggles) and the MeshCore settings screen (action tiles).
class SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Vertical alignment of the icon, text column and trailing widget.
  ///
  /// Defaults to centre, which is right for the single-line rows this tile
  /// was built for. Pass [CrossAxisAlignment.start] when the subtitle can
  /// wrap: a centred icon beside a two-line column reads as misaligned, and
  /// the trailing action drifts away from the title it acts on.
  final CrossAxisAlignment crossAxisAlignment;

  const SettingsTile({
    super.key,
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Icon(icon, color: iconColor ?? context.textSecondary),
          SizedBox(width: AppTheme.spacing16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: context.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: AppTheme.spacing2),
                  Text(
                    subtitle!,
                    style: context.bodySmallStyle?.copyWith(
                      color: context.textTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: onTap == null
          ? body
          : Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radius12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(AppTheme.radius12),
                child: body,
              ),
            ),
    );
  }
}

/// Canonical inner-settings grouped field card.
///
/// `context.card` background, `radius12`, default margin
/// `EdgeInsets.symmetric(horizontal: 16, vertical: 2)` and padding
/// `EdgeInsets.all(AppTheme.spacing16)`. Used to group several
/// related `TextField`s (typically separated by `SizedBox(height:
/// AppTheme.spacing16)`) under a [SettingsSectionHeader] in form-style
/// screens.
///
/// `margin` and `padding` are overridable for the rare callers that need
/// extra breathing room (e.g. the privacy/consent block in MQTT's map-
/// reporting section uses `vertical: 8` margin). Default values match
/// the canonical pattern.
class FieldGroupCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;

  const FieldGroupCard({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    this.padding = const EdgeInsets.all(AppTheme.spacing16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius12),
      ),
      child: child,
    );
  }
}

/// Section header for navigation lists (the main Settings screen, TAK
/// settings).
///
/// Uppercases [title] itself so section strings stay title case in the ARB
/// files and can be shared with screens that render headers as written.
/// Padding `EdgeInsets.fromLTRB(16, 16, 16, 8)`, 12px `w600`,
/// [BuildContext.textTertiary], `letterSpacing: 0.5`. Form-style screens
/// use [SettingsSectionHeader] instead.
class SettingsListSectionHeader extends StatelessWidget {
  final String title;

  const SettingsListSectionHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 16, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: context.textTertiary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

/// Row for navigation lists (the main Settings screen, TAK settings).
///
/// Same card geometry as [SettingsTile] but always tappable, with the
/// theme's `titleSmall` title, optional [titleColor] / [subtitleColor]
/// overrides (destructive or premium rows), and a chevron when [onTap] is
/// set and no [trailing] widget is given. Form-style screens use
/// [SettingsTile] instead.
class SettingsNavTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Color? titleColor;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  const SettingsNavTile({
    super.key,
    required this.icon,
    this.iconColor,
    required this.title,
    this.titleColor,
    this.subtitle,
    this.subtitleColor,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsRowCard(
      id: title,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: iconColor ?? context.textSecondary),
            const SizedBox(width: AppTheme.spacing16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: titleColor ?? context.textPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: AppTheme.spacing2),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: subtitleColor ?? context.textTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (onTap != null)
              Icon(Icons.chevron_right, color: context.textTertiary),
          ],
        ),
      ),
    );
  }
}

/// The card a Settings menu row sits in. In a menu beside its page (iPad),
/// the row whose page is open is marked as the picked card in a list is:
/// an accent outline painted over the row, so the rows around it never
/// shift, and selected for VoiceOver. [id] names the row to the menu
/// split view; a tap that opens a sheet or dialog rather than a page
/// leaves it unmarked.
class SettingsRowCard extends StatelessWidget {
  const SettingsRowCard({
    super.key,
    required this.id,
    required this.onTap,
    required this.child,
    this.border,
  });

  final Object id;
  final VoidCallback? onTap;
  final Widget child;

  /// The card's resting border, if it has one.
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final open = MenuSplitView.isOpen(context, id);
    final tap = onTap;
    return Semantics(
      selected: open,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        decoration: BoxDecoration(
          color: context.card,
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          border: border,
        ),
        foregroundDecoration: open
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(AppTheme.radius12),
                border: Border.all(color: context.accentColor, width: 2),
              )
            : null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppTheme.radius12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap == null
                ? null
                : () {
                    MenuSplitView.rowTapped(context, id);
                    tap();
                  },
            borderRadius: BorderRadius.circular(AppTheme.radius12),
            child: child,
          ),
        ),
      ),
    );
  }
}
