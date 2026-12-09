// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../../core/constants.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/logging.dart';
import '../../core/safety/lifecycle_mixin.dart';
import '../../core/theme.dart';
import '../../core/widgets/app_bottom_sheet.dart';
import '../../core/widgets/glass_scaffold.dart';
import '../../core/widgets/ico_help_system.dart';
import '../../core/widgets/legal_document_sheet.dart';
import '../../core/widgets/status_banner.dart';
import '../../core/widgets/user_avatar.dart';
import '../../models/subscription_models.dart';
import '../../models/user_profile.dart';
import '../../providers/auth_providers.dart';
import '../../providers/cloud_sync_entitlement_providers.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/cloud_data_providers.dart';
import '../../providers/cloud_settings_restore_provider.dart';
import '../../providers/profile_providers.dart';
import '../../providers/subscription_providers.dart';
import '../../services/haptic_service.dart';
import '../../services/subscription/cloud_sync_entitlement_service.dart';
import '../../services/subscription/subscription_management.dart';
import '../../generated/product_catalog.g.dart';
import '../../services/sync/cloud_data_service.dart';
import '../../utils/snackbar.dart';
import '../auth/mfa_management_screen.dart';
import '../auth/mfa_verification_dialog.dart';
import '../settings/widgets/restore_purchases_button.dart';
import '../profile/profile_screen.dart';
import 'subscription_screen.dart';

/// Unified Account & Subscriptions screen
/// Combines: Profile preview, Account management, Cloud Sync, and Premium features
/// Following best practices from Spotify, Discord, etc.
class AccountSubscriptionsScreen extends ConsumerStatefulWidget {
  const AccountSubscriptionsScreen({super.key});

  @override
  ConsumerState<AccountSubscriptionsScreen> createState() =>
      _AccountSubscriptionsScreenState();
}

class _AccountSubscriptionsScreenState
    extends ConsumerState<AccountSubscriptionsScreen>
    with LifecycleSafeMixin<AccountSubscriptionsScreen> {
  bool _isSigningIn = false;
  bool _isPurchasing = false;
  bool _isRestoringPurchases = false;
  bool _isDeletingCloudData = false;

  @override
  Widget build(BuildContext context) {
    final accentColor = context.accentColor;
    final authState = ref.watch(authStateProvider);
    final profileAsync = ref.watch(userProfileProvider);

    return HelpTourController(
      topicId: 'cloud_sync_overview',
      stepKeys: const {},
      child: GlassScaffold(
        title: context.l10n.accountSubTitle,
        actions: const [IcoHelpAppBarButton(topicId: 'cloud_sync_overview')],
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // ═══════════════════════════════════════════════════════════════
                // PROFILE CARD - Quick access to edit profile
                // ═══════════════════════════════════════════════════════════════
                _buildProfileCard(profileAsync, accentColor),

                const SizedBox(height: AppTheme.spacing24),

                // ═══════════════════════════════════════════════════════════════
                // ACCOUNT SECTION - Sign in/out, linked accounts
                // ═══════════════════════════════════════════════════════════════
                _buildSectionHeader(context.l10n.accountSubSectionAccount),
                const SizedBox(height: AppTheme.spacing8),
                authState.when(
                  data: (user) => user != null
                      ? _buildSignedInAccountCard(user)
                      : _buildSignedOutAccountCard(),
                  loading: () => const _LoadingCard(),
                  error: (e, _) => _buildSignedOutAccountCard(),
                ),

                const SizedBox(height: AppTheme.spacing24),

                // ═══════════════════════════════════════════════════════════════
                // PREMIUM SECTION - Cloud Sync (subscription) + Feature Packs (one-time)
                // ═══════════════════════════════════════════════════════════════
                _buildSectionHeader(context.l10n.accountSubSectionPremium),
                const SizedBox(height: AppTheme.spacing8),

                // Cloud Sync subscription card (monthly/yearly)
                _buildCloudSyncCard(),

                const SizedBox(height: AppTheme.spacing12),

                // Feature packs card (one-time purchases)
                _buildFeaturePacksCard(),

                const SizedBox(height: AppTheme.spacing24),

                // ═══════════════════════════════════════════════════════════════
                // MANAGE SECTION - Restore, Terms, Privacy
                // ═══════════════════════════════════════════════════════════════
                _buildSectionHeader(context.l10n.accountSubSectionManage),
                const SizedBox(height: AppTheme.spacing8),
                _buildManageCard(),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // PROFILE CARD
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildProfileCard(
    AsyncValue<UserProfile?> profileAsync,
    Color accentColor,
  ) {
    final isSignedIn = ref.watch(isSignedInProvider);
    final firebaseUser = ref.watch(currentUserProvider);

    // Compute a fallback display name from Firebase user info when the
    // local profile still says "Guest" but the user IS signed in.
    UserProfile? applyFallbackName(UserProfile? profile) {
      if (profile == null || !isSignedIn || firebaseUser == null) {
        return profile;
      }
      final name = profile.displayName;
      if (name != 'Guest' && name != 'New User' && name.isNotEmpty) {
        return profile;
      }
      final fallback =
          firebaseUser.displayName ??
          firebaseUser.email?.split('@').first ??
          context.l10n.accountSubGuestName;
      return profile.copyWith(displayName: fallback);
    }

    return profileAsync.when(
      data: (profile) {
        final effectiveProfile = applyFallbackName(profile);
        return _ProfilePreviewCard(
          profile: effectiveProfile,
          isSignedIn: isSignedIn,
          onEditTap: isSignedIn
              ? () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProfileScreen()),
                )
              : null,
        );
      },
      loading: () {
        return const _LoadingCard();
      },
      error: (e, _) {
        // Still apply fallback name from Firebase user on error
        final fallbackProfile = applyFallbackName(
          UserProfile.fromFirebaseUser(
            uid: firebaseUser?.uid ?? 'error',
            email: firebaseUser?.email,
            displayName: firebaseUser?.displayName,
            photoUrl: firebaseUser?.photoURL,
          ),
        );
        return _ProfilePreviewCard(
          profile: isSignedIn ? fallbackProfile : null,
          isSignedIn: isSignedIn,
          onEditTap: isSignedIn
              ? () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProfileScreen()),
                )
              : null,
        );
      },
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // ACCOUNT CARDS
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildSignedInAccountCard(User user) {
    final syncStatus = ref.watch(syncStatusProvider);
    final isAnonymous = user.isAnonymous;

    return Container(
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(color: AccentColors.green.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          // Status header
          Container(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            decoration: BoxDecoration(
              color: AccentColors.green.withValues(alpha: 0.1),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppTheme.spacing8),
                  decoration: BoxDecoration(
                    color: AccentColors.green.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(AppTheme.radius8),
                  ),
                  child: Icon(
                    syncStatus == SyncStatus.syncing
                        ? Icons.cloud_sync
                        : Icons.cloud_done,
                    color: AccentColors.green,
                    size: 20,
                  ),
                ),
                SizedBox(width: AppTheme.spacing12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isAnonymous
                            ? context.l10n.accountSubGuestAccount
                            : context.l10n.accountSubSignedIn,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      if (user.email != null)
                        Text(
                          user.email!,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                _SyncStatusBadge(status: syncStatus),
              ],
            ),
          ),

          // Linked providers (if any)
          if (user.providerData.isNotEmpty && !isAnonymous) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 12, 16, 0),
              child: Row(
                children: [
                  Text(
                    context.l10n.accountSubLinkedAccounts,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textSecondary,
                    ),
                  ),
                  SizedBox(width: AppTheme.spacing12),
                  ...user.providerData.map(
                    (p) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ProviderIcon(providerId: p.providerId),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Actions
          Padding(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            child: Column(
              children: [
                if (isAnonymous) ...[
                  // Upgrade prompt for guest accounts
                  Container(
                    padding: const EdgeInsets.all(AppTheme.spacing12),
                    decoration: BoxDecoration(
                      color: context.accentColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppTheme.radius8),
                      border: Border.all(
                        color: context.accentColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: context.accentColor,
                          size: 20,
                        ),
                        SizedBox(width: AppTheme.spacing12),
                        Expanded(
                          child: Text(
                            context.l10n.accountSubLinkEmailPrompt,
                            style: TextStyle(
                              fontSize: 13,
                              color: context.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacing12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _showLinkAccountSheet(context),
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(context.l10n.accountSubLinkAccountBtn),
                    ),
                  ),
                ],
                if (!isAnonymous) ...[
                  const SizedBox(height: AppTheme.spacing8),
                  _MFAStatusButton(
                    onTap: () async {
                      final online = ref.read(isOnlineProvider);
                      if (!online) {
                        AppLogging.mfa(
                          '[AccountScreen] MFA tap blocked - offline',
                        );
                        if (!mounted) return;
                        showErrorSnackBar(
                          context,
                          context.l10n.accountSubMfaRequiresInternet,
                        );
                        return;
                      }
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const MFAManagementScreen(),
                        ),
                      );
                      // Refresh MFA status when returning
                      ref.invalidate(enrolledMFAFactorsProvider);
                    },
                  ),
                ],
                const SizedBox(height: AppTheme.spacing8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _signOut(context),
                    icon: const Icon(Icons.logout, size: 18),
                    label: Text(context.l10n.accountSubSignOutBtn),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSignedOutAccountCard() {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing20),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(color: context.border),
      ),
      child: Column(
        children: [
          Icon(
            Icons.account_circle_outlined,
            size: 48,
            color: context.textSecondary,
          ),
          SizedBox(height: AppTheme.spacing12),
          Text(
            context.l10n.accountSubSignInToSync,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing4),
          Text(
            context.l10n.accountSubLocalDataAvailable,
            style: context.bodySmallStyle?.copyWith(
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing20),

          // Sign in buttons
          if (_isSigningIn)
            Padding(
              padding: EdgeInsets.all(AppTheme.spacing16),
              child: CircularProgressIndicator(),
            )
          else ...[
            // Google
            _SocialSignInButton(
              onPressed: () => _signInWithGoogle(context),
              icon: _GoogleLogo(),
              label: context.l10n.accountSubContinueGoogle,
              backgroundColor: Colors.white,
              textColor: Colors.black87,
            ),
            const SizedBox(height: AppTheme.spacing10),

            // Apple (iOS/macOS only)
            if (Platform.isIOS || Platform.isMacOS) ...[
              _SocialSignInButton(
                onPressed: () => _signInWithApple(context),
                icon: const Icon(Icons.apple, color: Colors.white, size: 22),
                label: context.l10n.accountSubContinueApple,
                backgroundColor: Colors.black,
                textColor: Colors.white,
              ),
              const SizedBox(height: AppTheme.spacing10),
            ],

            // GitHub. Official brand color per GitHub's identity
            // guidelines; sign-in buttons must use exact brand colors,
            // so this intentionally bypasses the app palette.
            _SocialSignInButton(
              onPressed: () => _signInWithGitHub(context),
              icon: _GitHubLogo(),
              label: context.l10n.accountSubContinueGitHub,
              backgroundColor: const Color(0xFF24292F),
              textColor: Colors.white,
            ),
            const SizedBox(height: AppTheme.spacing10),

            // Twitter/X
            _SocialSignInButton(
              onPressed: () => _signInWithTwitter(context),
              icon: _XLogo(),
              label: context.l10n.accountSubContinueX,
              backgroundColor: Colors.black,
              textColor: Colors.white,
            ),
          ],
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // CLOUD SYNC CARD
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildCloudSyncCard() {
    final entitlementAsync = ref.watch(cloudSyncEntitlementProvider);
    final authState = ref.watch(authStateProvider);
    final isSignedIn = authState.when(
      data: (user) => user != null,
      loading: () => false,
      error: (_, _) => false,
    );

    return entitlementAsync.when(
      data: (entitlement) {
        final hasAccess = entitlement.hasFullAccess;
        final isGracePeriod =
            entitlement.state == CloudSyncEntitlementState.gracePeriod;
        final isCancelled =
            entitlement.state == CloudSyncEntitlementState.cancelled;
        final isExpired =
            entitlement.state == CloudSyncEntitlementState.expired;

        // Format expiration date for cancelled subscriptions
        String? expiresText;
        if (isCancelled && entitlement.expiresAt != null) {
          final expiresAt = entitlement.expiresAt!;
          final daysLeft = expiresAt.difference(DateTime.now()).inDays;
          if (daysLeft <= 0) {
            expiresText = context.l10n.accountSubExpiresToday;
          } else if (daysLeft == 1) {
            expiresText = context.l10n.accountSubExpiresTomorrow;
          } else {
            expiresText = context.l10n.accountSubExpiresDate(
              expiresAt.day,
              _monthName(context, expiresAt.month),
            );
          }
        }

        // Determine subtitle and colors based on state
        // Use GREEN consistently for "owned/active" states
        String subtitle;
        Color subtitleColor;
        Color borderColor;
        String badgeText;

        if (isCancelled) {
          subtitle = context.l10n.accountSubCancelledExpires(expiresText!);
          subtitleColor = AccentColors.orange;
          borderColor = AccentColors.orange.withValues(alpha: 0.3);
          badgeText = context.l10n.accountSubBadgeCancelled;
        } else if (isGracePeriod) {
          subtitle = context.l10n.accountSubPaymentIssue;
          subtitleColor = AccentColors.orange;
          borderColor = AccentColors.green.withValues(alpha: 0.3);
          badgeText = context.l10n.accountSubBadgeActive;
        } else if (hasAccess && !isSignedIn) {
          // Subscription is active (billing) but user signed out - sync
          // cannot function without a Firebase user.
          subtitle = context.l10n.accountSubSignInToSyncShort;
          subtitleColor = AccentColors.orange;
          borderColor = AccentColors.green.withValues(alpha: 0.3);
          badgeText = context.l10n.accountSubBadgeActive;
        } else if (hasAccess) {
          // Name the plan the access actually comes from. Store product IDs
          // can carry a base-plan suffix (cloud_yearly:yearly on Play).
          final productId = entitlement.productId ?? '';
          subtitle =
              entitlement.state == CloudSyncEntitlementState.grandfathered
              ? context.l10n.accountSubIncludedWithAccount
              : productId.startsWith(ProductCatalog.cloudYearly.id)
              ? context.l10n.accountSubYearlySubscription
              : context.l10n.accountSubMonthlySubscription;
          subtitleColor = context.textSecondary;
          borderColor = AccentColors.green.withValues(alpha: 0.3);
          badgeText = context.l10n.accountSubBadgeActive;
        } else if (isExpired) {
          subtitle = context.l10n.accountSubSubscriptionExpired;
          subtitleColor = AppTheme.errorRed;
          borderColor = AppTheme.errorRed.withValues(alpha: 0.3);
          badgeText = context.l10n.accountSubBadgeExpired;
        } else if (!isSignedIn) {
          // Not signed in and no subscription
          subtitle = context.l10n.accountSubSignInToEnable;
          subtitleColor = context.textTertiary;
          borderColor = context.border;
          badgeText = '';
        } else {
          subtitle = context.l10n.accountSubSyncAllDevices;
          subtitleColor = context.textSecondary;
          borderColor = context.border;
          badgeText = '';
        }

        return Container(
          decoration: BoxDecoration(
            color: context.card,
            borderRadius: BorderRadius.circular(AppTheme.radius16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            children: [
              // Header
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(AppTheme.spacing8),
                  decoration: BoxDecoration(
                    color: AccentColors.green.withValues(
                      alpha: hasAccess ? 0.15 : 0.08,
                    ),
                    borderRadius: BorderRadius.circular(AppTheme.radius8),
                  ),
                  child: Icon(
                    Icons.cloud_sync,
                    color: hasAccess
                        ? AccentColors.green
                        : context.textSecondary,
                    size: 24,
                  ),
                ),
                title: Text(
                  context.l10n.accountSubCloudSync,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: context.textPrimary,
                  ),
                ),
                subtitle: Text(
                  subtitle,
                  style: context.bodySmallStyle?.copyWith(color: subtitleColor),
                ),
                trailing: badgeText.isNotEmpty
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (isCancelled
                                      ? AccentColors.orange
                                      : isExpired
                                      ? AppTheme.errorRed
                                      : AccentColors.green)
                                  .withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(
                            AppTheme.radius12,
                          ),
                        ),
                        child: Text(
                          badgeText,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isCancelled
                                ? AccentColors.orange
                                : isExpired
                                ? AppTheme.errorRed
                                : AccentColors.green,
                          ),
                        ),
                      )
                    : null,
              ),

              // Cancelled info banner
              if (isCancelled) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: StatusBanner.custom(
                    color: AccentColors.orange,
                    title: context.l10n.accountSubWontRenew,
                    borderRadius: 8,
                  ),
                ),
              ],

              // Features list (collapsed when active and not cancelled)
              if (!hasAccess || isCancelled) ...[
                if (!isCancelled) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.spacing16,
                    12,
                    16,
                    4,
                  ),
                  child: Column(
                    children: [
                      if (AppFeatureFlags.isNodeDexCloudUploadEnabled)
                        _FeatureRow(
                          icon: Icons.hexagon_outlined,
                          text: context.l10n.accountSubFeatureNodedex,
                        ),
                      _FeatureRow(
                        icon: Icons.auto_awesome,
                        text: context.l10n.accountSubFeatureAutomations,
                      ),
                      _FeatureRow(
                        icon: Icons.widgets_outlined,
                        text: context.l10n.accountSubFeatureWidgets,
                      ),
                      _FeatureRow(
                        icon: Icons.restore,
                        text: context.l10n.accountSubFeatureBackup,
                      ),
                      _FeatureRow(
                        icon: Icons.offline_bolt,
                        text: context.l10n.accountSubFeatureOffline,
                      ),
                    ],
                  ),
                ),
              ],

              // Subscribe/Manage button
              Padding(
                padding: const EdgeInsets.all(AppTheme.spacing16),
                child: SizedBox(
                  width: double.infinity,
                  child: hasAccess
                      ? OutlinedButton(
                          onPressed: () => _manageSubscription(entitlement),
                          child: Text(
                            isCancelled
                                ? context.l10n.accountSubRenewSubscription
                                : context.l10n.accountSubManageSubscription,
                          ),
                        )
                      : !isSignedIn
                      // Not signed in - show disabled button with hint
                      ? OutlinedButton(
                          onPressed: null, // Disabled
                          child: Text(context.l10n.accountSubSignInToSubscribe),
                        )
                      : FilledButton.icon(
                          onPressed: _isPurchasing
                              ? null
                              : () {
                                  final online = ref.read(isOnlineProvider);
                                  if (!online) {
                                    showErrorSnackBar(
                                      context,
                                      context
                                          .l10n
                                          .accountSubSubRequiresInternet,
                                    );
                                    return;
                                  }
                                  _showCloudSyncPaywall();
                                },
                          icon: _isPurchasing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.cloud_sync, size: 18),
                          label: Text(
                            isExpired
                                ? context.l10n.accountSubRenew
                                : context.l10n.accountSubSubscribe,
                          ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
      loading: () => const _LoadingCard(),
      error: (e, _) =>
          _buildErrorCard(context.l10n.accountSubCouldNotLoadStatus),
    );
  }

  String _monthName(BuildContext context, int month) {
    final l10n = context.l10n;
    final months = [
      '',
      l10n.accountSubMonthJanuary,
      l10n.accountSubMonthFebruary,
      l10n.accountSubMonthMarch,
      l10n.accountSubMonthApril,
      l10n.accountSubMonthMay,
      l10n.accountSubMonthJune,
      l10n.accountSubMonthJuly,
      l10n.accountSubMonthAugust,
      l10n.accountSubMonthSeptember,
      l10n.accountSubMonthOctober,
      l10n.accountSubMonthNovember,
      l10n.accountSubMonthDecember,
    ];
    return months[month];
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FEATURE PACKS CARD (One-time purchases)
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildFeaturePacksCard() {
    final purchaseState = ref.watch(purchaseStateProvider);
    final storeProductsAsync = ref.watch(storeProductsProvider);
    final storeProducts = storeProductsAsync.when(
      data: (data) => data,
      loading: () => <String, StoreProductInfo>{},
      error: (e, s) => <String, StoreProductInfo>{},
    );

    // Visible packs: drop Translation Pack when its feature flag is
    // off (default). Without this filter the card surfaces a product
    // the rest of the app never exposes, breaking the "X of Y" count.
    final visiblePacks = OneTimePurchases.allPurchases
        .where(
          (p) =>
              p.unlocksFeature != PremiumFeature.translation ||
              AppFeatureFlags.isTranslationEnabled,
        )
        .toList(growable: false);
    final ownedCount = visiblePacks
        .where((p) => purchaseState.hasPurchased(p.productId))
        .length;
    final totalCount = visiblePacks.length;
    final allUnlocked = ownedCount == totalCount;

    return Container(
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(
          color: allUnlocked
              ? AccentColors.green.withValues(alpha: 0.3)
              : context.border,
        ),
      ),
      child: Column(
        children: [
          // Header
          ListTile(
            leading: Container(
              padding: const EdgeInsets.all(AppTheme.spacing8),
              decoration: BoxDecoration(
                color: AccentColors.green.withValues(
                  alpha: allUnlocked ? 0.15 : 0.08,
                ),
                borderRadius: BorderRadius.circular(AppTheme.radius8),
              ),
              child: Icon(
                Icons.extension,
                color: allUnlocked ? AccentColors.green : context.textSecondary,
                size: 24,
              ),
            ),
            title: Text(
              context.l10n.accountSubFeaturePacks,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: context.textPrimary,
              ),
            ),
            subtitle: Text(
              allUnlocked
                  ? context.l10n.accountSubAllUnlocked
                  : context.l10n.accountSubOneTimePurchases(
                      ownedCount,
                      totalCount,
                    ),
              style: context.bodySmallStyle?.copyWith(
                color: context.textSecondary,
              ),
            ),
            trailing: allUnlocked
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AccentColors.green.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(AppTheme.radius12),
                    ),
                    child: Text(
                      context.l10n.accountSubBadgeActive,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AccentColors.green,
                      ),
                    ),
                  )
                : null,
          ),

          // Features preview (collapsed when all unlocked)
          if (!allUnlocked) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTheme.spacing16, 12, 16, 4),
              child: Column(
                children: visiblePacks.map((purchase) {
                  return _FeatureRow(
                    icon: _getIconForFeature(purchase.unlocksFeature),
                    text:
                        storeProducts[purchase.productId]?.title ??
                        purchase.name,
                    isUnlocked: purchaseState.hasFeature(
                      purchase.unlocksFeature,
                    ),
                  );
                }).toList(),
              ),
            ),
          ],

          // View all button
          Padding(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            child: SizedBox(
              width: double.infinity,
              child: allUnlocked
                  ? OutlinedButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SubscriptionScreen(),
                        ),
                      ),
                      child: Text(context.l10n.accountSubViewFeatures),
                    )
                  : FilledButton.icon(
                      onPressed: () {
                        final online = ref.read(isOnlineProvider);
                        if (!online) {
                          showErrorSnackBar(
                            context,
                            context.l10n.accountSubPremiumRequiresInternet,
                          );
                          return;
                        }
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SubscriptionScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.shopping_bag_outlined, size: 18),
                      label: Text(context.l10n.accountSubViewAndPurchase),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // MANAGE CARD
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildManageCard() {
    final isSignedIn = ref.watch(isSignedInProvider);
    final restorePaused =
        ref.watch(cloudSettingsRestoreProvider).asData?.value ?? false;
    return Container(
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(color: context.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radius16 - 1),
        child: Column(
          children: [
            _ManageListTile(
              icon: Icons.restore,
              title: context.l10n.accountSubRestorePurchases,
              subtitle: context.l10n.accountSubRestorePurchasesSubtitle,
              enabled: !_isRestoringPurchases,
              loading: _isRestoringPurchases,
              onTap: () async {
                if (_isRestoringPurchases) return;

                final online = ref.read(isOnlineProvider);
                if (!online) {
                  AppLogging.subscriptions(
                    '[ManageCard] Restore blocked - offline',
                  );
                  showErrorSnackBar(
                    context,
                    context.l10n.accountSubRestoreRequiresInternet,
                  );
                  return;
                }

                safeSetState(() => _isRestoringPurchases = true);

                try {
                  // Use canonical restore flow (includes RevenueCat + Firebase sync)
                  AppLogging.subscriptions(
                    'User tapped restore from Manage Card',
                  );

                  // CRITICAL: Capture ALL providers before any await to prevent
                  // ref.read() on a disposed ConsumerStatefulElement.
                  final purchaseNotifier = ref.read(purchaseStateProvider);
                  final countBefore =
                      purchaseNotifier.purchasedProductIds.length;
                  final cloudService = ref.read(
                    cloudSyncEntitlementServiceProvider,
                  );

                  final success = await restorePurchases(ref);
                  if (!mounted) return;

                  // Refresh cloud entitlement service
                  await cloudService.refreshEntitlement();
                  if (!mounted) return;

                  ref.invalidate(cloudSyncEntitlementProvider);

                  // Check if new purchases were restored
                  final stateAfter = ref.read(purchaseStateProvider);
                  final countAfter = stateAfter.purchasedProductIds.length;
                  final restoredNew = countAfter > countBefore;

                  if (success && restoredNew) {
                    showSuccessSnackBar(
                      context,
                      context.l10n.accountSubPurchasesRestored,
                    );
                  } else if (success) {
                    showInfoSnackBar(
                      context,
                      context.l10n.accountSubPurchasesAlreadyActive,
                    );
                  } else {
                    showInfoSnackBar(
                      context,
                      context.l10n.accountSubNoPurchasesFound,
                    );
                  }
                } finally {
                  safeSetState(() => _isRestoringPurchases = false);
                }
              },
              isFirst: true,
            ),
            if (isSignedIn && restorePaused) ...[
              Divider(height: 1, color: context.border),
              _ManageListTile(
                icon: Icons.settings_backup_restore,
                title: context.l10n.accountSubRestoreCloudSettings,
                subtitle: context.l10n.accountSubRestoreCloudSettingsSubtitle,
                onTap: _restoreCloudSettings,
              ),
            ],
            if (isSignedIn) ...[
              Divider(height: 1, color: context.border),
              _ManageListTile(
                icon: Icons.delete_outline,
                title: context.l10n.accountSubDeleteCloudData,
                subtitle: context.l10n.accountSubDeleteCloudDataSubtitle,
                enabled: !_isDeletingCloudData,
                loading: _isDeletingCloudData,
                onTap: _deleteCloudData,
              ),
            ],
            Divider(height: 1, color: context.border),
            _ManageListTile(
              icon: Icons.description_outlined,
              title: context.l10n.accountSubTermsOfService,
              onTap: () => LegalDocumentSheet.showTerms(context),
            ),
            Divider(height: 1, color: context.border),
            _ManageListTile(
              icon: Icons.privacy_tip_outlined,
              title: context.l10n.accountSubPrivacyPolicy,
              onTap: () => LegalDocumentSheet.showPrivacy(context),
              isLast: true,
            ),
          ],
        ),
      ),
    );
  }

  /// End the pause Clear app data set; the app shell then restores the
  /// settings saved to the account.
  Future<void> _restoreCloudSettings() async {
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    final l10n = context.l10n;
    await ref.read(cloudSettingsRestoreProvider.notifier).resume();
    if (!mounted) return;
    showInfoSnackBar(context, l10n.accountSubRestoreCloudSettingsDone);
  }

  /// Delete what Cloud Sync and the saved settings keep on the server.
  /// Works without a subscription: removing stored data never requires
  /// paying. Success is reported only when the server finds nothing left.
  Future<void> _deleteCloudData() async {
    if (_isDeletingCloudData) return;
    ref.read(hapticServiceProvider).trigger(HapticType.selection);
    final l10n = context.l10n;
    if (!ref.read(isOnlineProvider)) {
      showErrorSnackBar(
        context,
        l10n.accountSubDeleteCloudDataRequiresInternet,
      );
      return;
    }
    final service = ref.read(cloudDataServiceProvider);

    final confirmed = await AppBottomSheet.showDeletionConfirm(
      context: context,
      title: l10n.accountSubDeleteCloudDataConfirmTitle,
      intro: l10n.accountSubDeleteCloudDataIntro,
      deletesTitle: l10n.settingsDeletionDeletesHeading,
      deletes: [
        l10n.accountSubDeleteCloudDataDeletesSync,
        l10n.accountSubDeleteCloudDataDeletesSettings,
      ],
      keepsTitle: l10n.settingsDeletionKeepsHeading,
      keeps: [
        l10n.accountSubDeleteCloudDataKeepsAccount,
        l10n.accountSubDeleteCloudDataKeepsLocal,
      ],
      footnote: l10n.accountSubDeleteCloudDataFootnote,
      confirmLabel: l10n.accountSubDeleteCloudData,
      cancelLabel: l10n.commonCancel,
    );
    if (confirmed != true || !mounted) return;

    safeSetState(() => _isDeletingCloudData = true);
    final result = await service.deleteAll();
    if (!mounted) return;
    safeSetState(() => _isDeletingCloudData = false);

    switch (result.status) {
      case CloudDataDeleteStatus.deleted:
        if (result.deletedCount == 0) {
          showInfoSnackBar(context, l10n.accountSubDeleteCloudDataNothing);
        } else {
          showSuccessSnackBar(context, l10n.accountSubDeleteCloudDataDone);
        }
      case CloudDataDeleteStatus.signedOut:
      case CloudDataDeleteStatus.failed:
        showErrorSnackBar(context, l10n.accountSubDeleteCloudDataFailed);
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ═══════════════════════════════════════════════════════════════════════════

  IconData _getIconForFeature(PremiumFeature feature) {
    return switch (feature) {
      PremiumFeature.customRingtones => Icons.music_note,
      PremiumFeature.premiumThemes => Icons.palette,
      PremiumFeature.automations => Icons.auto_awesome,
      PremiumFeature.homeWidgets => Icons.widgets,
      PremiumFeature.iftttIntegration => Icons.webhook,
      PremiumFeature.translation => Icons.translate,
    };
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: context.textTertiary,
        ),
      ),
    );
  }

  Widget _buildErrorCard(String message) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing16),
      decoration: BoxDecoration(
        color: AppTheme.errorRed.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: AppTheme.errorRed),
          const SizedBox(width: AppTheme.spacing12),
          Expanded(
            child: Text(message, style: TextStyle(color: AppTheme.errorRed)),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // ACTIONS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Returns the [AuthService] if Firebase is ready, or `null` when
  /// Firebase has not finished initializing or failed.
  AuthService? _guardedAuthService() {
    final online = ref.read(isOnlineProvider);
    if (!online) {
      AppLogging.subscriptions('| Sign-in blocked - offline');
      showErrorSnackBar(context, context.l10n.accountSubSignInRequiresInternet);
      return null;
    }
    final isReady =
        ref.read(firebaseReadyProvider).whenOrNull(data: (v) => v) ?? false;
    if (!isReady) {
      AppLogging.subscriptions('| Firebase not ready - sign-in blocked');
      showErrorSnackBar(context, context.l10n.accountSubCannotConnectSignIn);
      return null;
    }
    return ref.read(authServiceProvider);
  }

  Future<void> _signInWithGoogle(BuildContext _) async {
    if (_isSigningIn) return;
    safeSetState(() => _isSigningIn = true);
    final l10n = context.l10n;
    AppLogging.subscriptions('');
    AppLogging.subscriptions(
      '+==============================================================',
    );
    AppLogging.subscriptions('| SIGN IN WITH GOOGLE STARTED');
    AppLogging.subscriptions(
      '+==============================================================',
    );

    // Guard: Firebase must be initialized before accessing authServiceProvider
    final authService = _guardedAuthService();
    if (authService == null) {
      safeSetState(() => _isSigningIn = false);
      return;
    }

    try {
      await authService.signInWithGoogle();
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Google sign-in SUCCESS');
      AppLogging.subscriptions('| Invalidating userProfileProvider...');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      // Force profile to reload with new auth state
      ref.invalidate(userProfileProvider);

      // Sync RevenueCat with Firebase to link purchases to this account
      AppLogging.subscriptions('| Syncing RevenueCat with Firebase...');
      await syncRevenueCatWithFirebase(ref);
    } on FirebaseAuthMultiFactorException catch (e) {
      AppLogging.subscriptions('| Google sign-in requires MFA');
      AppLogging.mfa(
        '_signInWithGoogle - caught FirebaseAuthMultiFactorException '
        '(mounted=$mounted, hints=${e.resolver.hints.length})',
      );
      if (mounted) {
        final credential = await MFAVerificationDialog.show(
          context,
          e.resolver,
        );
        AppLogging.mfa(
          '_signInWithGoogle - MFAVerificationDialog.show returned '
          '(credential=${credential != null ? "non-null" : "null"}, '
          'mounted=$mounted)',
        );
        if (credential != null && mounted) {
          ref.invalidate(userProfileProvider);
          await syncRevenueCatWithFirebase(ref);
          AppLogging.mfa(
            '_signInWithGoogle - MFA resolved, profile invalidated',
          );
        } else if (credential == null) {
          AppLogging.mfa(
            '_signInWithGoogle - MFA dialog returned null - user not signed in',
          );
        }
      } else {
        AppLogging.mfa(
          '_signInWithGoogle - screen unmounted before MFA dialog could show',
        );
      }
    } on FirebaseAuthException catch (e) {
      // User cancelled - don't show error
      if (e.code == 'sign-in-cancelled') {
        AppLogging.subscriptions('| Google sign-in cancelled by user');
        return;
      }
      AppLogging.subscriptions('| Google sign-in FAILED: ${e.message}');
      if (mounted) {
        showErrorSnackBar(
          context,
          l10n.accountSubSignInFailed(e.message ?? ''),
        );
      }
    } catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Google sign-in FAILED: $e');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.app('Google sign-in error: $e');
      if (mounted) {
        showErrorSnackBar(context, l10n.accountSubSignInFailedRetry);
      }
    } finally {
      safeSetState(() => _isSigningIn = false);
    }
  }

  Future<void> _signInWithApple(BuildContext _) async {
    if (_isSigningIn) return;
    safeSetState(() => _isSigningIn = true);
    final l10n = context.l10n;
    AppLogging.subscriptions('');
    AppLogging.subscriptions(
      '+==============================================================',
    );
    AppLogging.subscriptions('| SIGN IN WITH APPLE STARTED');
    AppLogging.subscriptions(
      '+==============================================================',
    );

    // Guard: Firebase must be initialized before accessing authServiceProvider
    final authService = _guardedAuthService();
    if (authService == null) {
      safeSetState(() => _isSigningIn = false);
      return;
    }

    try {
      await authService.signInWithApple();
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Apple sign-in SUCCESS');
      AppLogging.subscriptions('| Invalidating userProfileProvider...');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      // Force profile to reload with new auth state
      ref.invalidate(userProfileProvider);

      // Sync RevenueCat with Firebase to link purchases to this account
      AppLogging.subscriptions('| Syncing RevenueCat with Firebase...');
      await syncRevenueCatWithFirebase(ref);
    } on FirebaseAuthMultiFactorException catch (e) {
      AppLogging.subscriptions('| Apple sign-in requires MFA');
      if (mounted) {
        final credential = await MFAVerificationDialog.show(
          context,
          e.resolver,
        );
        if (credential != null && mounted) {
          ref.invalidate(userProfileProvider);
          await syncRevenueCatWithFirebase(ref);
        }
      }
    } on SignInWithAppleAuthorizationException catch (e) {
      // User cancelled - don't show error
      if (e.code == AuthorizationErrorCode.canceled) {
        AppLogging.subscriptions('| Apple sign-in cancelled by user');
        return;
      }
      AppLogging.subscriptions('| Apple sign-in FAILED: ${e.message}');
      if (mounted) {
        showErrorSnackBar(context, l10n.accountSubSignInFailed(e.message));
      }
    } catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Apple sign-in FAILED: $e');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.app('Apple sign-in error: $e');
      if (mounted) {
        showErrorSnackBar(context, l10n.accountSubSignInFailedRetry);
      }
    } finally {
      safeSetState(() => _isSigningIn = false);
    }
  }

  Future<void> _signInWithGitHub(BuildContext _) async {
    if (_isSigningIn) return;
    safeSetState(() => _isSigningIn = true);
    final l10n = context.l10n;
    AppLogging.subscriptions('');
    AppLogging.subscriptions(
      '+==============================================================',
    );
    AppLogging.subscriptions('| SIGN IN WITH GITHUB STARTED');
    AppLogging.subscriptions(
      '+==============================================================',
    );

    // Guard: Firebase must be initialized before accessing authServiceProvider
    final authService = _guardedAuthService();
    if (authService == null) {
      safeSetState(() => _isSigningIn = false);
      return;
    }

    try {
      await authService.signInWithGitHub();
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| GitHub sign-in SUCCESS');
      AppLogging.subscriptions('| Invalidating userProfileProvider...');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      // Force profile to reload with new auth state
      ref.invalidate(userProfileProvider);

      // Sync RevenueCat with Firebase to link purchases to this account
      AppLogging.subscriptions('| Syncing RevenueCat with Firebase...');
      await syncRevenueCatWithFirebase(ref);
    } on FirebaseAuthMultiFactorException catch (e) {
      AppLogging.subscriptions('| GitHub sign-in requires MFA');
      if (mounted) {
        final credential = await MFAVerificationDialog.show(
          context,
          e.resolver,
        );
        if (credential != null && mounted) {
          ref.invalidate(userProfileProvider);
          await syncRevenueCatWithFirebase(ref);
        }
      }
    } on AccountLinkingRequiredException catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| GitHub sign-in requires account linking');
      AppLogging.subscriptions('|    Email: ${e.email}');
      AppLogging.subscriptions(
        '|    Existing providers: ${e.existingProviders}',
      );
      AppLogging.subscriptions(
        '+==============================================================',
      );
      if (mounted) {
        await _showAccountLinkingDialog(context, e);
      }
    } on FirebaseAuthException catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| GitHub sign-in FAILED: ${e.code}');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      if (mounted && e.code != 'web-context-cancelled') {
        showErrorSnackBar(
          context,
          l10n.accountSubSignInFailed(e.message ?? ''),
        );
      }
    } catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| GitHub sign-in FAILED: $e');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.app('GitHub sign-in error: $e');
      // User cancelled - don't show error
    } finally {
      safeSetState(() => _isSigningIn = false);
    }
  }

  Future<void> _signInWithTwitter(BuildContext _) async {
    if (_isSigningIn) return;
    safeSetState(() => _isSigningIn = true);
    final l10n = context.l10n;
    AppLogging.subscriptions('');
    AppLogging.subscriptions(
      '+==============================================================',
    );
    AppLogging.subscriptions('| SIGN IN WITH TWITTER/X STARTED');
    AppLogging.subscriptions(
      '+==============================================================',
    );

    // Guard: Firebase must be initialized before accessing authServiceProvider
    final authService = _guardedAuthService();
    if (authService == null) {
      safeSetState(() => _isSigningIn = false);
      return;
    }

    try {
      await authService.signInWithTwitter();
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Twitter/X sign-in SUCCESS');
      AppLogging.subscriptions('| Invalidating userProfileProvider...');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      ref.invalidate(userProfileProvider);

      AppLogging.subscriptions('| Syncing RevenueCat with Firebase...');
      await syncRevenueCatWithFirebase(ref);
    } on FirebaseAuthMultiFactorException catch (e) {
      AppLogging.subscriptions('| Twitter/X sign-in requires MFA');
      if (mounted) {
        final credential = await MFAVerificationDialog.show(
          context,
          e.resolver,
        );
        if (credential != null && mounted) {
          ref.invalidate(userProfileProvider);
          await syncRevenueCatWithFirebase(ref);
        }
      }
    } on AccountLinkingRequiredException catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Twitter/X sign-in requires account linking');
      AppLogging.subscriptions('|    Email: ${e.email}');
      AppLogging.subscriptions(
        '|    Existing providers: ${e.existingProviders}',
      );
      AppLogging.subscriptions(
        '+==============================================================',
      );
      if (mounted) {
        await _showAccountLinkingDialog(context, e);
      }
    } on FirebaseAuthException catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Twitter/X sign-in FAILED: ${e.code}');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      if (mounted && e.code != 'web-context-cancelled') {
        showErrorSnackBar(
          context,
          l10n.accountSubSignInFailed(e.message ?? ''),
        );
      }
    } catch (e) {
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.subscriptions('| Twitter/X sign-in FAILED: $e');
      AppLogging.subscriptions(
        '+==============================================================',
      );
      AppLogging.app('Twitter/X sign-in error: $e');
    } finally {
      safeSetState(() => _isSigningIn = false);
    }
  }

  Future<void> _showAccountLinkingDialog(
    BuildContext context,
    AccountLinkingRequiredException e,
  ) async {
    final providerName = e.existingProviders.contains('google.com')
        ? 'Google'
        : e.existingProviders.contains('apple.com')
        ? 'Apple'
        : e.existingProviders.first;

    // Capture before async gap
    final authService = ref.read(authServiceProvider);
    final l10n = context.l10n;

    final shouldLink = await AppBottomSheet.show<bool>(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.accountSubLinkGitHubTitle,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing12),
          Text(
            l10n.accountSubAccountExistsLinking(e.email, providerName),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.textSecondary),
          ),
          const SizedBox(height: AppTheme.spacing24),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    side: BorderSide(color: SemanticColors.divider),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radius12),
                    ),
                  ),
                  child: Text(l10n.accountSubCancel),
                ),
              ),
              const SizedBox(width: AppTheme.spacing12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radius12),
                    ),
                  ),
                  child: Text(l10n.accountSubSignInWithProvider(providerName)),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (shouldLink == true && mounted) {
      try {
        // Sign in with the existing provider
        if (e.existingProviders.contains('google.com')) {
          await authService.signInWithGoogle();
        } else if (e.existingProviders.contains('apple.com')) {
          await authService.signInWithApple();
        }

        // Now link the GitHub credential
        await authService.linkPendingCredential(e.pendingCredential);

        if (mounted) {
          showSuccessSnackBar(this.context, l10n.accountSubGitHubLinked);
          ref.invalidate(userProfileProvider);
          await syncRevenueCatWithFirebase(ref);
        }
      } catch (linkError) {
        if (mounted) {
          showErrorSnackBar(this.context, l10n.accountSubFailedLinkAccounts);
          AppLogging.auth('Account linking error: $linkError');
        }
      }
    }
  }

  Future<void> _signOut(BuildContext _) async {
    final l10n = context.l10n;
    // Force a fresh connectivity check before blocking. iOS
    // connectivity_plus occasionally reports transient `none` events
    // during view controller transitions (Stripe Payment Sheet,
    // share sheets, etc.) which leaves isOnlineProvider stuck false
    // for ~10s. Without this refresh, sign-out (and every other
    // online-gated action) gets a spurious "requires internet" error
    // on a genuinely-online device.
    if (!ref.read(isOnlineProvider)) {
      await ref.read(connectivityStatusProvider.notifier).checkNow();
      if (!mounted) return;
      if (!ref.read(isOnlineProvider)) {
        AppLogging.subscriptions(
          'Sign out blocked - offline (confirmed after refresh)',
        );
        showErrorSnackBar(context, l10n.accountSubSignOutRequiresInternet);
        return;
      }
      AppLogging.subscriptions(
        'Sign out: stale-offline corrected by refresh, proceeding',
      );
    }

    // Capture provider ref before await
    final authService = ref.read(authServiceProvider);

    final confirmed = await AppBottomSheet.showConfirm(
      context: context,
      title: l10n.accountSubSignOutConfirmTitle,
      message: l10n.accountSubSignOutConfirmMsg,
      confirmLabel: l10n.accountSubSignOutBtn,
      cancelLabel: l10n.accountSubCancel,
    );

    if (confirmed == true && mounted) {
      try {
        AppLogging.subscriptions('');
        AppLogging.subscriptions(
          '+==============================================================',
        );
        AppLogging.subscriptions('| SIGN OUT INITIATED');
        AppLogging.subscriptions(
          '+==============================================================',
        );
        await authService.signOut();
        AppLogging.subscriptions(
          '+==============================================================',
        );
        AppLogging.subscriptions('| Auth signOut() completed');
        AppLogging.subscriptions('| Invalidating userProfileProvider...');
        AppLogging.subscriptions(
          '+==============================================================',
        );
        // Force the provider to rebuild with new auth state
        ref.invalidate(userProfileProvider);
        if (mounted) {
          showSuccessSnackBar(context, l10n.accountSubSignedOutSuccess);
        }
      } catch (e) {
        AppLogging.subscriptions(
          '+==============================================================',
        );
        AppLogging.subscriptions('| Sign out ERROR: $e');
        AppLogging.subscriptions(
          '+==============================================================',
        );
        if (mounted) {
          showErrorSnackBar(context, l10n.accountSubGenericError(e.toString()));
        }
      }
    }
  }

  void _showLinkAccountSheet(BuildContext context) {
    final online = ref.read(isOnlineProvider);
    if (!online) {
      AppLogging.subscriptions('[LinkAccount] blocked - offline');
      showErrorSnackBar(
        context,
        context.l10n.accountSubLinkingRequiresInternet,
      );
      return;
    }
    AppBottomSheet.show<void>(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.l10n.accountSubLinkAccountSheetTitle,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: context.textPrimary,
            ),
          ),
          SizedBox(height: AppTheme.spacing8),
          Text(
            context.l10n.accountSubLinkSignInMethod,
            style: TextStyle(color: context.textSecondary),
          ),
          const SizedBox(height: AppTheme.spacing24),
          _SocialSignInButton(
            onPressed: () {
              Navigator.pop(context);
              _signInWithGoogle(context);
            },
            icon: _GoogleLogo(),
            label: context.l10n.accountSubLinkWithGoogle,
            backgroundColor: Colors.white,
            textColor: Colors.black87,
          ),
          if (Platform.isIOS || Platform.isMacOS) ...[
            const SizedBox(height: AppTheme.spacing10),
            _SocialSignInButton(
              onPressed: () {
                Navigator.pop(context);
                _signInWithApple(context);
              },
              icon: const Icon(Icons.apple, color: Colors.white, size: 22),
              label: context.l10n.accountSubLinkWithApple,
              backgroundColor: Colors.black,
              textColor: Colors.white,
            ),
          ],
          const SizedBox(height: AppTheme.spacing10),
          // Official brand color per GitHub's identity guidelines; sign-in
          // buttons must use exact brand colors, so this intentionally
          // bypasses the app palette.
          _SocialSignInButton(
            onPressed: () {
              Navigator.pop(context);
              _signInWithGitHub(context);
            },
            icon: _GitHubLogo(),
            label: context.l10n.accountSubLinkWithGitHub,
            backgroundColor: const Color(0xFF24292F),
            textColor: Colors.white,
          ),
          const SizedBox(height: AppTheme.spacing10),
          _SocialSignInButton(
            onPressed: () {
              Navigator.pop(context);
              _signInWithTwitter(context);
            },
            icon: _XLogo(),
            label: context.l10n.accountSubLinkWithX,
            backgroundColor: Colors.black,
            textColor: Colors.white,
          ),
        ],
      ),
    );
  }

  void _showCloudSyncPaywall() {
    final online = ref.read(isOnlineProvider);
    if (!online) {
      showErrorSnackBar(context, context.l10n.accountSubSubRequiresInternet);
      return;
    }
    AppBottomSheet.showRaw<void>(
      context: context,
      builder: (context) => _CloudSyncPaywallSheet(
        onPurchaseStart: () {
          if (mounted) setState(() => _isPurchasing = true);
        },
        onPurchaseEnd: () {
          if (mounted) setState(() => _isPurchasing = false);
        },
      ),
    );
  }

  Future<void> _manageSubscription(CloudSyncEntitlement entitlement) async {
    final l10n = context.l10n;
    final online = ref.read(isOnlineProvider);
    if (!online) {
      AppLogging.subscriptions('[ManageSubscription] blocked - offline');
      showErrorSnackBar(context, l10n.accountSubManageSubRequiresInternet);
      return;
    }

    if (await openSubscriptionManagement(entitlement.managementURL)) return;

    // Last resort: Show instructions
    if (mounted) {
      showInfoSnackBar(
        context,
        Platform.isIOS
            ? l10n.accountSubIosManageHint
            : l10n.accountSubAndroidManageHint,
        duration: const Duration(seconds: 4),
      );
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// HELPER WIDGETS
// ═══════════════════════════════════════════════════════════════════════════════

class _ProfilePreviewCard extends StatelessWidget {
  final UserProfile? profile;
  final bool isSignedIn;
  final VoidCallback? onEditTap;

  const _ProfilePreviewCard({
    required this.profile,
    required this.isSignedIn,
    this.onEditTap,
  });

  @override
  Widget build(BuildContext context) {
    final accentColor = context.accentColor;
    final displayName = isSignedIn
        ? (profile?.displayName ?? context.l10n.accountSubGuestName)
        : context.l10n.accountSubGuestName;
    final avatarUrl = isSignedIn ? profile?.avatarUrl : null;
    final initials = isSignedIn ? (profile?.initials ?? '?') : 'G';
    final isInteractive = isSignedIn && onEditTap != null;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isSignedIn
              ? [
                  accentColor.withValues(alpha: 0.15),
                  accentColor.withValues(alpha: 0.05),
                ]
              : [
                  context.textTertiary.withValues(alpha: 0.1),
                  context.textTertiary.withValues(alpha: 0.05),
                ],
        ),
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(
          color: isSignedIn
              ? accentColor.withValues(alpha: 0.3)
              : context.border,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isInteractive ? onEditTap : null,
          borderRadius: BorderRadius.circular(AppTheme.radius16),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            child: Row(
              children: [
                // Avatar
                UserAvatar(
                  imageUrl: avatarUrl,
                  initials: initials,
                  size: 56,
                  borderWidth: 2,
                  borderColor: isSignedIn
                      ? accentColor.withValues(alpha: 0.5)
                      : context.textTertiary.withValues(alpha: 0.3),
                  foregroundColor: isSignedIn
                      ? accentColor
                      : context.textTertiary,
                  backgroundColor: isSignedIn
                      ? accentColor.withValues(alpha: 0.2)
                      : context.textTertiary.withValues(alpha: 0.1),
                ),
                SizedBox(width: AppTheme.spacing16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: isSignedIn
                              ? context.textPrimary
                              : context.textSecondary,
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacing2),
                      if (isSignedIn && profile?.callsign != null)
                        Text(
                          profile!.callsign!,
                          style: TextStyle(
                            fontSize: 13,
                            color: accentColor,
                            fontWeight: FontWeight.w500,
                          ),
                        )
                      else
                        Text(
                          isSignedIn
                              ? context.l10n.accountSubTapToEditProfile
                              : context.l10n.accountSubSignInToCreateProfile,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (isSignedIn)
                  Icon(Icons.chevron_right, color: accentColor)
                else
                  Icon(
                    Icons.lock_outline,
                    size: 20,
                    color: context.textTertiary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing32),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: BorderRadius.circular(AppTheme.radius16),
        border: Border.all(color: context.border),
      ),
      child: const Center(child: CircularProgressIndicator()),
    );
  }
}

/// Button showing 2FA status inline - active (green shield) or not enabled.
class _MFAStatusButton extends ConsumerWidget {
  final VoidCallback onTap;

  const _MFAStatusButton({required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mfaAsync = ref.watch(enrolledMFAFactorsProvider);
    final isOnline = ref.watch(isOnlineProvider);

    AppLogging.mfa(
      '[MFAStatusButton] build - '
      'state: ${mfaAsync.isLoading
          ? "loading"
          : mfaAsync.hasError
          ? "error(${mfaAsync.error})"
          : "data(${mfaAsync.value?.length ?? 0} factors)"}, '
      'isOnline: $isOnline',
    );

    // When offline and still loading, show a non-spinning fallback
    // instead of an infinite spinner (user.reload() hangs without network)
    final showAsUnavailable = !isOnline && mfaAsync is AsyncLoading;

    if (showAsUnavailable) {
      AppLogging.mfa(
        '[MFAStatusButton] Offline + loading - showing offline fallback '
        'instead of infinite spinner',
      );
    }

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: showAsUnavailable
            ? null
            : (mfaAsync is AsyncLoading ? null : onTap),
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          side: BorderSide(
            color:
                mfaAsync.whenOrNull(
                  data: (factors) => factors.isNotEmpty
                      ? AccentColors.green.withValues(alpha: 0.5)
                      : null,
                ) ??
                context.border,
          ),
        ),
        child: showAsUnavailable
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.security, size: 18, color: context.textTertiary),
                  const SizedBox(width: AppTheme.spacing8),
                  Expanded(
                    child: Text(
                      context.l10n.accountSubTwoFactorAuth,
                      style: TextStyle(color: context.textTertiary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacing8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.textTertiary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppTheme.radius6),
                    ),
                    child: Text(
                      context.l10n.accountSubBadgeOffline,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: context.textTertiary,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: context.textTertiary,
                  ),
                ],
              )
            : mfaAsync.when(
                loading: () => Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: context.textSecondary,
                      ),
                    ),
                    const SizedBox(width: AppTheme.spacing8),
                    Expanded(
                      child: Text(
                        context.l10n.accountSubTwoFactorAuth,
                        style: TextStyle(color: context.textSecondary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: AppTheme.spacing8),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: context.textTertiary,
                    ),
                  ],
                ),
                error: (error, _) {
                  AppLogging.mfa('[MFAStatusButton] error state: $error');
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.security,
                        size: 18,
                        color: context.textTertiary,
                      ),
                      const SizedBox(width: AppTheme.spacing8),
                      Expanded(
                        child: Text(
                          context.l10n.accountSubTwoFactorAuth,
                          style: TextStyle(color: context.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppTheme.spacing8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.errorRed.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(AppTheme.radius6),
                        ),
                        child: Text(
                          context.l10n.accountSubBadgeUnavailable,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.errorRed,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: context.textTertiary,
                      ),
                    ],
                  );
                },
                data: (factors) {
                  final hasMFA = factors.isNotEmpty;
                  AppLogging.mfa(
                    '[MFAStatusButton] data - ${factors.length} factor(s), '
                    'hasMFA: $hasMFA',
                  );
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        hasMFA ? Icons.verified_user : Icons.security,
                        size: 18,
                        color: hasMFA ? AccentColors.green : null,
                      ),
                      const SizedBox(width: AppTheme.spacing8),
                      Expanded(
                        child: Text(
                          context.l10n.accountSubTwoFactorAuth,
                          style: TextStyle(
                            color: hasMFA ? AccentColors.green : null,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (hasMFA) ...[
                        const SizedBox(width: AppTheme.spacing8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AccentColors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(
                              AppTheme.radius6,
                            ),
                          ),
                          child: Text(
                            context.l10n.accountSubBadgeOn,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AccentColors.green,
                            ),
                          ),
                        ),
                      ],
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: hasMFA
                            ? AccentColors.green.withValues(alpha: 0.7)
                            : context.textTertiary,
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _SyncStatusBadge extends ConsumerWidget {
  final SyncStatus status;

  const _SyncStatusBadge({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isOnlineProvider);

    // When idle and online, don't show a badge - nothing interesting to report
    if (status == SyncStatus.idle && isOnline) {
      return const SizedBox.shrink();
    }

    final (color, text) = switch (status) {
      SyncStatus.syncing => (
        AccentColors.blue,
        context.l10n.accountSubSyncSyncing,
      ),
      SyncStatus.synced => (
        AccentColors.green,
        context.l10n.accountSubSyncSynced,
      ),
      SyncStatus.error => (AppTheme.errorRed, context.l10n.accountSubSyncError),
      // Idle + offline = show "Offline" instead of confusing "Idle"
      SyncStatus.idle => (
        context.textTertiary,
        isOnline
            ? context.l10n.accountSubSyncReady
            : context.l10n.accountSubSyncOffline,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppTheme.radius8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool isUnlocked;

  const _FeatureRow({
    required this.icon,
    required this.text,
    this.isUnlocked = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isUnlocked ? AccentColors.green : context.textSecondary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: AppTheme.spacing10),
          Expanded(
            child: Text(
              text,
              style: context.bodySmallStyle?.copyWith(color: color),
            ),
          ),
          if (isUnlocked)
            Icon(Icons.check_circle, size: 16, color: AccentColors.green),
        ],
      ),
    );
  }
}

class _ProviderIcon extends StatelessWidget {
  final String providerId;

  const _ProviderIcon({required this.providerId});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: context.background,
        shape: BoxShape.circle,
        border: Border.all(color: context.border),
      ),
      child: Center(child: _getIcon(context)),
    );
  }

  Widget _getIcon(BuildContext context) {
    return switch (providerId) {
      'google.com' => SizedBox(
        width: 14,
        height: 14,
        child: CustomPaint(painter: _GoogleLogoSmallPainter()),
      ),
      'apple.com' => Icon(Icons.apple, size: 16, color: Colors.white),
      'github.com' => SizedBox(
        width: 14,
        height: 14,
        child: CustomPaint(painter: _GitHubLogoSmallPainter()),
      ),
      'twitter.com' => SizedBox(
        width: 14,
        height: 14,
        child: CustomPaint(painter: _XLogoSmallPainter()),
      ),
      'password' => const Icon(Icons.email, size: 14, color: AccentColors.blue),
      _ => Icon(Icons.link, size: 14, color: context.textSecondary),
    };
  }
}

/// Custom painter for Google's 4-color "G" logo (small version)
class _GoogleLogoSmallPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    final bluePaint = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.fill;
    final bluePath = Path()
      ..moveTo(22.56, 12.25)
      ..cubicTo(22.56, 11.47, 22.49, 10.72, 22.36, 10)
      ..lineTo(12, 10)
      ..lineTo(12, 14.26)
      ..lineTo(17.92, 14.26)
      ..cubicTo(17.66, 15.63, 16.88, 16.79, 15.71, 17.57)
      ..lineTo(15.71, 20.34)
      ..lineTo(19.28, 20.34)
      ..cubicTo(21.36, 18.42, 22.56, 15.6, 22.56, 12.25)
      ..close();
    canvas.drawPath(bluePath, bluePaint);

    final greenPaint = Paint()
      ..color = const Color(0xFF34A853)
      ..style = PaintingStyle.fill;
    final greenPath = Path()
      ..moveTo(12, 23)
      ..cubicTo(14.97, 23, 17.46, 22.02, 19.28, 20.34)
      ..lineTo(15.71, 17.57)
      ..cubicTo(14.73, 18.23, 13.48, 18.63, 12, 18.63)
      ..cubicTo(9.14, 18.63, 6.71, 16.7, 5.84, 14.1)
      ..lineTo(2.18, 14.1)
      ..lineTo(2.18, 16.94)
      ..cubicTo(3.99, 20.53, 7.7, 23, 12, 23)
      ..close();
    canvas.drawPath(greenPath, greenPaint);

    final yellowPaint = Paint()
      ..color = const Color(0xFFFBBC05)
      ..style = PaintingStyle.fill;
    final yellowPath = Path()
      ..moveTo(5.84, 14.09)
      ..cubicTo(5.62, 13.43, 5.49, 12.73, 5.49, 12)
      ..cubicTo(5.49, 11.27, 5.62, 10.57, 5.84, 9.91)
      ..lineTo(5.84, 7.07)
      ..lineTo(2.18, 7.07)
      ..cubicTo(1.43, 8.55, 1, 10.22, 1, 12)
      ..cubicTo(1, 13.78, 1.43, 15.45, 2.18, 16.93)
      ..lineTo(5.84, 14.09)
      ..close();
    canvas.drawPath(yellowPath, yellowPaint);

    final redPaint = Paint()
      ..color = const Color(0xFFEA4335)
      ..style = PaintingStyle.fill;
    final redPath = Path()
      ..moveTo(12, 5.38)
      ..cubicTo(13.62, 5.38, 15.06, 5.94, 16.21, 7.02)
      ..lineTo(19.36, 3.87)
      ..cubicTo(17.45, 2.09, 14.97, 1, 12, 1)
      ..cubicTo(7.7, 1, 3.99, 3.47, 2.18, 7.07)
      ..lineTo(5.84, 9.91)
      ..cubicTo(6.71, 7.31, 9.14, 5.38, 12, 5.38)
      ..close();
    canvas.drawPath(redPath, redPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Custom painter for GitHub's octocat logo (small version)
class _GitHubLogoSmallPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(12, 0.297)
      ..cubicTo(5.37, 0.297, 0, 5.67, 0, 12.297)
      ..cubicTo(0, 17.6, 3.438, 22.097, 8.205, 23.682)
      ..cubicTo(8.805, 23.795, 9.025, 23.424, 9.025, 23.105)
      ..cubicTo(9.025, 22.82, 9.015, 22.065, 9.01, 21.065)
      ..cubicTo(5.672, 21.789, 4.968, 19.455, 4.968, 19.455)
      ..cubicTo(4.422, 18.07, 3.633, 17.7, 3.633, 17.7)
      ..cubicTo(2.546, 16.956, 3.717, 16.971, 3.717, 16.971)
      ..cubicTo(4.922, 17.055, 5.555, 18.207, 5.555, 18.207)
      ..cubicTo(6.625, 20.042, 8.364, 19.512, 9.05, 19.205)
      ..cubicTo(9.158, 18.429, 9.467, 17.9, 9.81, 17.6)
      ..cubicTo(7.145, 17.3, 4.344, 16.268, 4.344, 11.67)
      ..cubicTo(4.344, 10.36, 4.809, 9.29, 5.579, 8.45)
      ..cubicTo(5.444, 8.147, 5.039, 6.927, 5.684, 5.274)
      ..cubicTo(5.684, 5.274, 6.689, 4.952, 8.984, 6.504)
      ..cubicTo(9.944, 6.237, 10.964, 6.105, 11.984, 6.099)
      ..cubicTo(13.004, 6.105, 14.024, 6.237, 14.984, 6.504)
      ..cubicTo(17.264, 4.952, 18.269, 5.274, 18.269, 5.274)
      ..cubicTo(18.914, 6.927, 18.509, 8.147, 18.389, 8.45)
      ..cubicTo(19.154, 9.29, 19.619, 10.36, 19.619, 11.67)
      ..cubicTo(19.619, 16.28, 16.814, 17.295, 14.144, 17.59)
      ..cubicTo(14.564, 17.95, 14.954, 18.686, 14.954, 19.81)
      ..cubicTo(14.954, 21.416, 14.939, 22.706, 14.939, 23.096)
      ..cubicTo(14.939, 23.411, 15.149, 23.786, 15.764, 23.666)
      ..cubicTo(20.565, 22.092, 24, 17.592, 24, 12.297)
      ..cubicTo(24, 5.67, 18.627, 0.297, 12, 0.297)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SocialSignInButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget icon;
  final String label;
  final Color backgroundColor;
  final Color textColor;

  const _SocialSignInButton({
    required this.onPressed,
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: textColor,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radius12),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            icon,
            const SizedBox(width: AppTheme.spacing12),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _GoogleLogo extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _GoogleLogoPainter()),
    );
  }
}

class _GoogleLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    // Blue
    final bluePaint = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.fill;
    final bluePath = Path()
      ..moveTo(22.56, 12.25)
      ..cubicTo(22.56, 11.47, 22.49, 10.72, 22.36, 10)
      ..lineTo(12, 10)
      ..lineTo(12, 14.26)
      ..lineTo(17.92, 14.26)
      ..cubicTo(17.66, 15.63, 16.88, 16.79, 15.71, 17.57)
      ..lineTo(15.71, 20.34)
      ..lineTo(19.28, 20.34)
      ..cubicTo(21.36, 18.42, 22.56, 15.6, 22.56, 12.25)
      ..close();
    canvas.drawPath(bluePath, bluePaint);

    // Green
    final greenPaint = Paint()
      ..color = const Color(0xFF34A853)
      ..style = PaintingStyle.fill;
    final greenPath = Path()
      ..moveTo(12, 23)
      ..cubicTo(14.97, 23, 17.46, 22.02, 19.28, 20.34)
      ..lineTo(15.71, 17.57)
      ..cubicTo(14.73, 18.23, 13.48, 18.63, 12, 18.63)
      ..cubicTo(9.14, 18.63, 6.71, 16.7, 5.84, 14.1)
      ..lineTo(2.18, 14.1)
      ..lineTo(2.18, 16.94)
      ..cubicTo(3.99, 20.53, 7.7, 23, 12, 23)
      ..close();
    canvas.drawPath(greenPath, greenPaint);

    // Yellow
    final yellowPaint = Paint()
      ..color = const Color(0xFFFBBC05)
      ..style = PaintingStyle.fill;
    final yellowPath = Path()
      ..moveTo(5.84, 14.09)
      ..cubicTo(5.62, 13.43, 5.49, 12.73, 5.49, 12)
      ..cubicTo(5.49, 11.27, 5.62, 10.57, 5.84, 9.91)
      ..lineTo(5.84, 7.07)
      ..lineTo(2.18, 7.07)
      ..cubicTo(1.43, 8.55, 1, 10.22, 1, 12)
      ..cubicTo(1, 13.78, 1.43, 15.45, 2.18, 16.93)
      ..lineTo(5.03, 14.71)
      ..lineTo(5.84, 14.09)
      ..close();
    canvas.drawPath(yellowPath, yellowPaint);

    // Red
    final redPaint = Paint()
      ..color = const Color(0xFFEA4335)
      ..style = PaintingStyle.fill;
    final redPath = Path()
      ..moveTo(12, 5.38)
      ..cubicTo(13.62, 5.38, 15.06, 5.94, 16.21, 7.02)
      ..lineTo(19.36, 3.87)
      ..cubicTo(17.45, 2.09, 14.97, 1, 12, 1)
      ..cubicTo(7.7, 1, 3.99, 3.47, 2.18, 7.07)
      ..lineTo(5.84, 9.91)
      ..cubicTo(6.71, 7.31, 9.14, 5.38, 12, 5.38)
      ..close();
    canvas.drawPath(redPath, redPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Custom GitHub logo widget
class _GitHubLogo extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _GitHubLogoPainter()),
    );
  }
}

class _GitHubLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    // GitHub Octocat logo path
    final path = Path()
      ..moveTo(12, 0.297)
      ..cubicTo(5.37, 0.297, 0, 5.67, 0, 12.297)
      ..cubicTo(0, 17.6, 3.438, 22.097, 8.205, 23.682)
      ..cubicTo(8.805, 23.795, 9.025, 23.424, 9.025, 23.105)
      ..cubicTo(9.025, 22.82, 9.015, 22.065, 9.01, 21.065)
      ..cubicTo(5.672, 21.789, 4.968, 19.455, 4.968, 19.455)
      ..cubicTo(4.422, 18.07, 3.633, 17.7, 3.633, 17.7)
      ..cubicTo(2.546, 16.956, 3.717, 16.971, 3.717, 16.971)
      ..cubicTo(4.922, 17.055, 5.555, 18.207, 5.555, 18.207)
      ..cubicTo(6.625, 20.042, 8.364, 19.512, 9.05, 19.205)
      ..cubicTo(9.158, 18.429, 9.467, 17.9, 9.81, 17.6)
      ..cubicTo(7.145, 17.3, 4.344, 16.268, 4.344, 11.67)
      ..cubicTo(4.344, 10.36, 4.809, 9.29, 5.579, 8.45)
      ..cubicTo(5.444, 8.147, 5.039, 6.927, 5.684, 5.274)
      ..cubicTo(5.684, 5.274, 6.689, 4.952, 8.984, 6.504)
      ..cubicTo(9.944, 6.237, 10.964, 6.105, 11.984, 6.099)
      ..cubicTo(13.004, 6.105, 14.024, 6.237, 14.984, 6.504)
      ..cubicTo(17.264, 4.952, 18.269, 5.274, 18.269, 5.274)
      ..cubicTo(18.914, 6.927, 18.509, 8.147, 18.389, 8.45)
      ..cubicTo(19.154, 9.29, 19.619, 10.36, 19.619, 11.67)
      ..cubicTo(19.619, 16.28, 16.814, 17.295, 14.144, 17.59)
      ..cubicTo(14.564, 17.95, 14.954, 18.686, 14.954, 19.81)
      ..cubicTo(14.954, 21.416, 14.939, 22.706, 14.939, 23.096)
      ..cubicTo(14.939, 23.411, 15.149, 23.786, 15.764, 23.666)
      ..cubicTo(20.565, 22.092, 24, 17.592, 24, 12.297)
      ..cubicTo(24, 5.67, 18.627, 0.297, 12, 0.297)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Custom X (Twitter) logo widget
class _XLogo extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _XLogoPainter()),
    );
  }
}

class _XLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    // X logo path (the new Twitter/X brand mark)
    final path = Path()
      ..moveTo(18.244, 2.25)
      ..lineTo(21.552, 2.25)
      ..lineTo(14.325, 10.51)
      ..lineTo(22.827, 21.75)
      ..lineTo(16.17, 21.75)
      ..lineTo(10.956, 14.933)
      ..lineTo(4.99, 21.75)
      ..lineTo(1.68, 21.75)
      ..lineTo(9.41, 12.915)
      ..lineTo(1.254, 2.25)
      ..lineTo(8.08, 2.25)
      ..lineTo(12.793, 8.481)
      ..lineTo(18.244, 2.25)
      ..close()
      ..moveTo(17.083, 19.77)
      ..lineTo(18.916, 19.77)
      ..lineTo(7.084, 4.126)
      ..lineTo(5.117, 4.126)
      ..lineTo(17.083, 19.77)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _XLogoSmallPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);

    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final path = Path()
      ..moveTo(18.244, 2.25)
      ..lineTo(21.552, 2.25)
      ..lineTo(14.325, 10.51)
      ..lineTo(22.827, 21.75)
      ..lineTo(16.17, 21.75)
      ..lineTo(10.956, 14.933)
      ..lineTo(4.99, 21.75)
      ..lineTo(1.68, 21.75)
      ..lineTo(9.41, 12.915)
      ..lineTo(1.254, 2.25)
      ..lineTo(8.08, 2.25)
      ..lineTo(12.793, 8.481)
      ..lineTo(18.244, 2.25)
      ..close()
      ..moveTo(17.083, 19.77)
      ..lineTo(18.916, 19.77)
      ..lineTo(7.084, 4.126)
      ..lineTo(5.117, 4.126)
      ..lineTo(17.083, 19.77)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ═══════════════════════════════════════════════════════════════════════════════
// CLOUD SYNC PAYWALL SHEET
// ═══════════════════════════════════════════════════════════════════════════════

class _CloudSyncPaywallSheet extends ConsumerStatefulWidget {
  final VoidCallback onPurchaseStart;
  final VoidCallback onPurchaseEnd;

  const _CloudSyncPaywallSheet({
    required this.onPurchaseStart,
    required this.onPurchaseEnd,
  });

  @override
  ConsumerState<_CloudSyncPaywallSheet> createState() =>
      _CloudSyncPaywallSheetState();
}

class _CloudSyncPaywallSheetState extends ConsumerState<_CloudSyncPaywallSheet>
    with LifecycleSafeMixin<_CloudSyncPaywallSheet> {
  bool _isLoading = true;
  List<StoreProduct> _products = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    final isOnline = ref.read(isOnlineProvider);
    if (!isOnline) {
      AppLogging.subscriptions(
        '[CloudSyncPaywall] _loadProducts blocked - offline',
      );
      safeSetState(() {
        _error = context.l10n.accountSubSubRequiresInternet;
        _isLoading = false;
      });
      return;
    }

    try {
      final products = await Purchases.getProducts([
        'cloud_monthly',
        'cloud_yearly',
      ], productCategory: ProductCategory.subscription);
      if (!mounted) return;
      safeSetState(() {
        _products = products;
        _isLoading = false;
      });
    } catch (e) {
      safeSetState(() {
        _error = context.l10n.accountSubCouldNotLoadPrices;
        _isLoading = false;
      });
    }
  }

  Future<void> _purchase(StoreProduct product) async {
    final isOnline = ref.read(isOnlineProvider);
    if (!isOnline) {
      AppLogging.subscriptions(
        '[CloudSyncPaywall] _purchase blocked - offline',
      );
      showErrorSnackBar(context, context.l10n.premiumPurchaseRequiresInternet);
      return;
    }

    widget.onPurchaseStart();
    try {
      await Purchases.purchase(PurchaseParams.storeProduct(product));
      if (!mounted) return;
      safeNavigatorPop();
      showSuccessSnackBar(context, context.l10n.accountSubSubActivated);
    } catch (e) {
      AppLogging.subscriptions('Purchase error: $e');
      if (!mounted) return;
      showErrorSnackBar(context, context.l10n.accountSubPurchaseFailed);
    } finally {
      if (mounted) {
        widget.onPurchaseEnd();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = context.accentColor;

    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing24),
      decoration: BoxDecoration(
        color: context.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: context.border,
              borderRadius: BorderRadius.circular(AppTheme.radius2),
            ),
          ),
          SizedBox(height: AppTheme.spacing24),

          // Icon
          Container(
            padding: const EdgeInsets.all(AppTheme.spacing16),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.cloud_sync, size: 40, color: accentColor),
          ),
          const SizedBox(height: AppTheme.spacing16),

          // Title
          Text(
            context.l10n.accountSubUnlockCloudSync,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),

          Text(
            context.l10n.accountSubSyncBackupAll,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.textSecondary),
          ),
          SizedBox(height: AppTheme.spacing24),

          // Features - list actual premium sync types. NodeDex is listed
          // only while its entries are actually uploaded.
          if (AppFeatureFlags.isNodeDexCloudUploadEnabled)
            _FeatureRow(
              icon: Icons.hexagon_outlined,
              text: context.l10n.accountSubFeatureNodedex,
            ),
          _FeatureRow(
            icon: Icons.auto_awesome,
            text: context.l10n.accountSubFeatureAutomations,
          ),
          _FeatureRow(
            icon: Icons.widgets_outlined,
            text: context.l10n.accountSubFeatureWidgets,
          ),
          _FeatureRow(
            icon: Icons.restore,
            text: context.l10n.accountSubFeatureBackup,
          ),
          _FeatureRow(
            icon: Icons.offline_bolt,
            text: context.l10n.accountSubFeatureOffline,
          ),

          const SizedBox(height: AppTheme.spacing24),

          // Products
          if (_isLoading)
            const CircularProgressIndicator()
          else if (_error != null)
            Text(_error!, style: TextStyle(color: AppTheme.errorRed))
          else
            ..._products.map((p) => _buildProductButton(p)),

          const SizedBox(height: AppTheme.spacing16),

          // Restore - dismiss sheet so snackbar is visible
          const RestorePurchasesButton(dismissSheetOnComplete: true),

          const SizedBox(height: AppTheme.spacing8),

          // Terms
          Text(
            context.l10n.accountSubAutoRenewDisclaimer,
            textAlign: TextAlign.center,
            style: context.captionStyle?.copyWith(color: context.textTertiary),
          ),

          const SizedBox(height: AppTheme.spacing16),
        ],
      ),
    );
  }

  // Local restore handler removed in favor of the canonical restore flow.
  // Use RestorePurchasesButton or call `restorePurchases(ref)` directly.

  Widget _buildProductButton(StoreProduct product) {
    final isYearly = product.identifier.contains('yearly');
    final accentColor = context.accentColor;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: () => _purchase(product),
          style: ElevatedButton.styleFrom(
            backgroundColor: isYearly ? accentColor : context.card,
            foregroundColor: isYearly ? Colors.white : accentColor,
            padding: const EdgeInsets.symmetric(vertical: 16),
            side: isYearly ? null : BorderSide(color: accentColor),
          ),
          child: Column(
            children: [
              Text(
                isYearly
                    ? context.l10n.accountSubYearlySave
                    : context.l10n.accountSubMonthlyProduct,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                product.priceString,
                style: TextStyle(
                  fontSize: 13,
                  color: isYearly
                      ? Colors.white.withValues(alpha: 0.8)
                      : accentColor.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom list tile for Manage section with proper InkWell clipping
class _ManageListTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool isFirst;
  final bool isLast;
  final bool enabled;
  final bool loading;

  const _ManageListTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.isFirst = false,
    this.isLast = false,
    this.enabled = true,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDisabled = !enabled || loading;
    final opacity = isDisabled ? 0.4 : 1.0;

    return Opacity(
      opacity: opacity,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isDisabled ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: context.textSecondary, size: 24),
                SizedBox(width: AppTheme.spacing16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          color: context.textPrimary,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: AppTheme.spacing2),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textTertiary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (loading)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.textTertiary,
                    ),
                  )
                else
                  Icon(Icons.chevron_right, color: context.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
