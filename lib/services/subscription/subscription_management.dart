// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../../core/logging.dart';

/// Opens the page where the user manages or cancels a store subscription:
/// the management URL RevenueCat supplies, otherwise the App Store or Google
/// Play subscriptions page. Returns false when nothing could be opened.
Future<bool> openSubscriptionManagement(String? managementURL) async {
  final urls = [
    if (managementURL != null && managementURL.isNotEmpty) managementURL,
    if (Platform.isIOS) 'https://apps.apple.com/account/subscriptions',
    if (Platform.isAndroid)
      'https://play.google.com/store/account/subscriptions',
  ];
  for (final url in urls) {
    final uri = Uri.parse(url);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return true;
      }
    } catch (e) {
      AppLogging.subscriptions('Error opening subscription management: $e');
    }
  }
  return false;
}
