// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// The Handshake introduction: at most three steps. Brand, how it works,
// then notifications only when they are not yet allowed. It never asks for
// Bluetooth or Location and makes no claim about encryption; the encrypted
// connection is shown where it happens, inside a conversation.
//
// It opens once, the first time Handshake opens, but never over a pending
// request: a request waits only a short time, so the person answers it
// first and sees this on a later visit. A request that arrives while the
// first-visit introduction is open closes it the same way. Leaving by
// any other route, the system back gesture included, counts as seen.
// "How Handshake works" in the Handshake overflow menu opens it again.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/logging.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/bottom_action_bar.dart';
import '../../../core/widgets/glass_scaffold.dart';
import '../../../core/widgets/platform_text_scale.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/sip_providers.dart';
import '../../../services/haptic_service.dart';
import 'animation/onboarding_backdrop.dart';
import 'handshake_onboarding_permission.dart';

/// Whether the first-visit introduction may open now. It waits while an
/// incoming request is pending, or when Handshake was opened from a
/// request notification, so the request is answered before it lapses.
bool shouldOfferHandshakeOnboarding({
  required bool seen,
  required bool requestPending,
  required bool openedFromRequest,
}) {
  return !seen && !requestPending && !openedFromRequest;
}

enum _Step { brand, howItWorks, notifications }

/// The Handshake introduction screen.
class HandshakeOnboardingScreen extends ConsumerStatefulWidget {
  const HandshakeOnboardingScreen({
    super.key,
    required this.askForNotifications,
    this.firstVisit = false,
  });

  /// Adds the notifications step. False when notifications are already
  /// allowed.
  final bool askForNotifications;

  /// Opened by itself on the first visit rather than from the menu. It
  /// then gives way to an incoming request: it closes without counting
  /// as seen, so it opens again on a later visit.
  final bool firstVisit;

  /// Opens the introduction. The permission is read first so the number of
  /// steps is known before the first frame. On a [firstVisit], the
  /// introduction is not opened when a request arrived or another screen
  /// opened over Handshake while the permission was read.
  static Future<void> open(
    BuildContext context,
    WidgetRef ref, {
    bool firstVisit = false,
  }) async {
    final navigator = Navigator.of(context);
    final granted = await ref
        .read(handshakeNotificationPermissionProvider)
        .isGranted();
    if (!context.mounted) return;
    if (firstVisit &&
        (ref.read(sipPendingHandshakeProvider).isNotEmpty ||
            !(ModalRoute.isCurrentOf(context) ?? true))) {
      return;
    }
    await navigator.push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => HandshakeOnboardingScreen(
          askForNotifications: !granted,
          firstVisit: firstVisit,
        ),
      ),
    );
  }

  @override
  ConsumerState<HandshakeOnboardingScreen> createState() =>
      _HandshakeOnboardingScreenState();
}

class _HandshakeOnboardingScreenState
    extends ConsumerState<HandshakeOnboardingScreen>
    with LifecycleSafeMixin<HandshakeOnboardingScreen> {
  int _index = 0;
  bool _seenWritten = false;
  bool _requesting = false;

  /// Closed for an incoming request; not counted as seen.
  bool _deferred = false;

  List<_Step> get _steps => [
    _Step.brand,
    _Step.howItWorks,
    if (widget.askForNotifications) _Step.notifications,
  ];

  _Step get _step => _steps[_index];

  bool get _isLast => _index == _steps.length - 1;

  // Written once, on the first exit of any kind except giving way to a
  // request.
  void _markSeen() {
    if (_seenWritten || _deferred) return;
    _seenWritten = true;
    final settings = ref.read(settingsServiceProvider.future);
    unawaited(
      settings.then((s) => s.setHandshakeOnboardingSeen(true)).catchError((
        Object error,
      ) {
        AppLogging.sip('HANDSHAKE_ONBOARDING: seen flag not saved: $error');
      }),
    );
  }

  void _finish() {
    _markSeen();
    safeNavigatorPop();
  }

  void _onContinue() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    if (_isLast) {
      _finish();
      return;
    }
    safeSetState(() => _index += 1);
  }

  Future<void> _onAllowNotifications() async {
    if (_requesting) return;
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    final permission = ref.read(handshakeNotificationPermissionProvider);
    safeSetState(() => _requesting = true);
    final granted = await permission.request();
    AppLogging.sip('HANDSHAKE_ONBOARDING: notifications allowed=$granted');
    if (!mounted) return;
    _finish();
  }

  void _onNotNow() {
    ref.read(hapticServiceProvider).trigger(HapticType.light);
    _finish();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final step = _step;
    // A request waits only a short time: the first-visit introduction
    // closes for it and opens again on a later visit.
    if (widget.firstVisit) {
      ref.listen<List<int>>(sipPendingHandshakeProvider, (_, pending) {
        if (pending.isEmpty || _deferred) return;
        _deferred = true;
        AppLogging.sip('HANDSHAKE_ONBOARDING: closed for a request');
        safeNavigatorPop();
      });
    }
    return FullSystemTextScale(
      child: PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _markSeen();
        },
        child: GlassScaffold(
          title: l10n.handshakeOnboardingStep(_index + 1, _steps.length),
          backgroundLayer: step == _Step.brand
              ? OnboardingBackdrop(accent: context.accentColor)
              : null,
          slivers: [
            SliverFillRemaining(
              hasScrollBody: true,
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        padding: const EdgeInsets.all(AppTheme.spacing24),
                        // The brand step sits in the middle of the screen
                        // when it fits and scrolls when it does not; the
                        // other steps read from the top.
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: math.max(
                              0,
                              constraints.maxHeight - AppTheme.spacing24 * 2,
                            ),
                          ),
                          child: Align(
                            alignment: step == _Step.brand
                                ? Alignment.center
                                : Alignment.topCenter,
                            // A new key per step gives each step fresh
                            // semantics, so its live-region heading is
                            // announced on arrival.
                            child: KeyedSubtree(
                              key: ValueKey<_Step>(step),
                              child: switch (step) {
                                _Step.brand => const _BrandStep(),
                                _Step.howItWorks => const _HowItWorksStep(),
                                _Step.notifications =>
                                  const _NotificationsStep(),
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  BottomActionBar(
                    child: step == _Step.notifications
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PrimaryGradientButton(
                                label:
                                    l10n.handshakeOnboardingAllowNotifications,
                                isLoading: _requesting,
                                onPressed: _onAllowNotifications,
                              ),
                              const SizedBox(height: AppTheme.spacing8),
                              TextButton(
                                onPressed: _requesting ? null : _onNotNow,
                                style: TextButton.styleFrom(
                                  minimumSize: const Size.fromHeight(
                                    kMinInteractiveDimension,
                                  ),
                                  foregroundColor: context.accentTextColor,
                                ),
                                child: Text(l10n.handshakeOnboardingNotNow),
                              ),
                            ],
                          )
                        : PrimaryGradientButton(
                            label: _isLast
                                ? l10n.handshakeOnboardingDone
                                : l10n.handshakeOnboardingContinue,
                            onPressed: _onContinue,
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Step heading: a header for screen readers and a live region, so moving
/// to a step announces it.
class _StepHeading extends StatelessWidget {
  const _StepHeading({required this.text, this.textAlign, this.style});

  final String text;
  final TextAlign? textAlign;

  // Theme style of the heading; the theme's small headline when null.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      liveRegion: true,
      child: Text(
        text,
        textAlign: textAlign,
        style: (style ?? Theme.of(context).textTheme.headlineSmall)?.copyWith(
          color: context.textPrimary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _BrandStep extends StatelessWidget {
  const _BrandStep();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final exclusive = l10n.handshakeOnboardingBrandExclusive;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The product name leads the screen, larger than the tagline.
        _StepHeading(
          text: l10n.handshakeOnboardingBrandName,
          textAlign: TextAlign.center,
          style: textTheme.displaySmall,
        ),
        const SizedBox(height: AppTheme.spacing8),
        Text(
          // Shown in capitals; read in the stored case so it is spoken as
          // words, not letters.
          exclusive.toUpperCase(),
          semanticsLabel: exclusive,
          textAlign: TextAlign.center,
          style: textTheme.labelLarge?.copyWith(
            color: context.accentTextColor,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppTheme.spacing24),
        Text(
          l10n.handshakeOnboardingBrandTagline,
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(color: context.textPrimary),
        ),
        const SizedBox(height: AppTheme.spacing12),
        Text(
          l10n.handshakeOnboardingBrandFeatures,
          textAlign: TextAlign.center,
          style: textTheme.bodyLarge?.copyWith(color: context.textPrimary),
        ),
        const SizedBox(height: AppTheme.spacing24),
        Text(
          l10n.handshakeOnboardingBrandRequirements,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: context.textSecondary),
        ),
      ],
    );
  }
}

class _HowItWorksStep extends StatelessWidget {
  const _HowItWorksStep();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepHeading(text: l10n.handshakeOnboardingHowTitle),
        const SizedBox(height: AppTheme.spacing24),
        _Point(
          icon: Icons.people_outline,
          text: l10n.handshakeOnboardingHowWho,
        ),
        _Point(
          icon: Icons.settings_input_antenna,
          text: l10n.handshakeOnboardingHowRadio,
        ),
        _Point(
          icon: Icons.handshake_outlined,
          text: l10n.handshakeOnboardingHowRequest,
        ),
        _Point(icon: Icons.schedule, text: l10n.handshakeOnboardingHowAirtime),
      ],
    );
  }
}

class _NotificationsStep extends StatelessWidget {
  const _NotificationsStep();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepHeading(text: l10n.handshakeOnboardingNotificationsTitle),
        const SizedBox(height: AppTheme.spacing24),
        _Point(
          icon: Icons.notifications_none,
          text: l10n.handshakeOnboardingNotificationsBody,
        ),
      ],
    );
  }
}

/// One point of a step: a decorative icon beside wrapping text.
class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacing16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: context.accentColor)),
          const SizedBox(width: AppTheme.spacing16),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: context.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
