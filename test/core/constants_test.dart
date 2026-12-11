// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socialmesh/core/constants.dart';
import 'package:socialmesh/services/config/remote_flag_overrides_service.dart';

void main() {
  setUpAll(() {
    // Initialize dotenv with minimal env to use default values
    // We use a dummy key since flutter_dotenv requires non-empty content
    dotenv.loadFromString(envString: 'TEST_MODE=true');
  });

  group('AppUrls', () {
    group('Share URLs', () {
      test('shareNodeUrl generates correct URL', () {
        final url = AppUrls.shareNodeUrl('abc123');
        expect(url, contains('/share/node/abc123'));
        expect(url, startsWith('https://'));
      });

      test('shareProfileUrl generates correct URL', () {
        final url = AppUrls.shareProfileUrl('user456');
        expect(url, contains('/share/profile/user456'));
        expect(url, startsWith('https://'));
      });

      test('shareWidgetUrl generates correct URL', () {
        final url = AppUrls.shareWidgetUrl('widget789');
        expect(url, contains('/share/widget/widget789'));
        expect(url, startsWith('https://'));
      });

      test('shareLocationUrl without label generates correct URL', () {
        final url = AppUrls.shareLocationUrl(37.7749, -122.4194);
        expect(url, contains('/share/location?'));
        expect(url, contains('lat=37.7749'));
        expect(url, contains('lng=-122.4194'));
        expect(url, isNot(contains('label=')));
      });

      test('shareLocationUrl with label encodes properly', () {
        final url = AppUrls.shareLocationUrl(
          37.7749,
          -122.4194,
          label: 'San Francisco',
        );
        expect(url, contains('lat=37.7749'));
        expect(url, contains('lng=-122.4194'));
        expect(url, contains('label=San%20Francisco'));
      });
    });

    group('Legal URLs', () {
      test('termsUrl ends with /terms', () {
        expect(AppUrls.termsUrl, endsWith('/terms'));
      });

      test('privacyUrl ends with /privacy', () {
        expect(AppUrls.privacyUrl, endsWith('/privacy'));
      });

      test('supportUrl ends with /support', () {
        expect(AppUrls.supportUrl, endsWith('/support'));
      });

      test('docsUrl ends with /docs', () {
        expect(AppUrls.docsUrl, endsWith('/docs'));
      });

      test('faqUrl ends with /faq', () {
        expect(AppUrls.faqUrl, endsWith('/faq'));
      });

      test('deleteAccountUrl ends with /delete-account', () {
        expect(AppUrls.deleteAccountUrl, endsWith('/delete-account'));
      });
    });

    group('Default base URL', () {
      test('baseUrl defaults to socialmesh.app', () {
        expect(AppUrls.baseUrl, 'https://socialmesh.app');
      });

      test('cloudFunctionsUrl defaults to us-central1', () {
        expect(
          AppUrls.cloudFunctionsUrl,
          'https://us-central1-social-mesh-app.cloudfunctions.net',
        );
      });

      test('worldMeshApiUrl defaults to api subdomain', () {
        expect(AppUrls.worldMeshApiUrl, 'https://api.socialmesh.app');
      });
    });

    group('App identifiers', () {
      test('iosAppId is correct format', () {
        expect(AppUrls.iosAppId, matches(RegExp(r'^\d+$')));
        expect(AppUrls.iosAppId.length, greaterThan(5));
      });

      test('androidPackage follows reverse domain notation', () {
        expect(AppUrls.androidPackage, 'com.gotnull.socialmesh');
        expect(AppUrls.androidPackage, contains('.'));
      });

      test('deepLinkScheme is lowercase', () {
        expect(AppUrls.deepLinkScheme, 'socialmesh');
        expect(AppUrls.deepLinkScheme, AppUrls.deepLinkScheme.toLowerCase());
      });
    });

    group('Store URLs', () {
      test('appStoreUrl is valid Apple URL', () {
        expect(AppUrls.appStoreUrl, startsWith('https://apps.apple.com'));
        // The URL contains the app ID, not necessarily the name
        expect(AppUrls.appStoreUrl, contains('app/id'));
      });

      test('playStoreUrl is valid Google URL', () {
        expect(AppUrls.playStoreUrl, startsWith('https://play.google.com'));
        expect(AppUrls.playStoreUrl, contains('com.gotnull.socialmesh'));
      });
    });
  });

  group('StorageConstants', () {
    test('has correct database version', () {
      expect(StorageConstants.databaseVersion, 1);
    });

    test('has reasonable cache size', () {
      expect(StorageConstants.maxCacheSizeMb, 500);
    });

    test('has reasonable message TTL', () {
      expect(StorageConstants.defaultMessageTtlHours, 72);
    });

    test('has reasonable offline queue size', () {
      expect(StorageConstants.maxOfflineQueueSize, 100);
    });
  });

  group('AppUrls map provider tokens', () {
    test('cartoApiKey and maptilerToken are empty when unset', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppUrls.cartoApiKey, isEmpty);
      expect(AppUrls.maptilerToken, isEmpty);
    });

    test('cartoApiKey reads CARTO_API_KEY', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true\nCARTO_API_KEY=abc123');
      expect(AppUrls.cartoApiKey, 'abc123');
    });

    test('cartoApiKey is empty before dotenv is initialised', () {
      // MapConfig reads the key with no feature-flag short-circuit, so the
      // getter must not throw NotInitializedError in dotenv-less tests.
      dotenv.clean();
      expect(AppUrls.cartoApiKey, isEmpty);
      dotenv.loadFromString(envString: 'TEST_MODE=true');
    });
  });

  group('AppFeatureFlags', () {
    test('NodeDex cloud upload defaults to off', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isNodeDexCloudUploadEnabled, isFalse);
    });

    test('NodeDex cloud upload turns on only from env', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nNODEDEX_CLOUD_UPLOAD_ENABLED=true',
      );
      expect(AppFeatureFlags.isNodeDexCloudUploadEnabled, isTrue);
    });

    test('NodeDex cloud upload is not remotely overridable', () {
      expect(
        RemoteFlagOverridesService.allowedKeys,
        isNot(contains('NODEDEX_CLOUD_UPLOAD_ENABLED')),
      );
    });

    test('adaptive layout defaults to off', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isAdaptiveLayoutEnabled, isFalse);
    });

    test('adaptive layout can be switched off remotely', () {
      expect(
        RemoteFlagOverridesService.allowedKeys,
        contains('ADAPTIVE_LAYOUT_ENABLED'),
      );
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nADAPTIVE_LAYOUT_ENABLED=true',
      );
      expect(AppFeatureFlags.isAdaptiveLayoutEnabled, isTrue);
      // The override service writes its value into dotenv.env, and the
      // getter reads it on every call.
      dotenv.env['ADAPTIVE_LAYOUT_ENABLED'] = 'false';
      expect(AppFeatureFlags.isAdaptiveLayoutEnabled, isFalse);
    });

    test('message timeline defaults to disabled', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isMessageTimelineEnabled, isFalse);
    });

    test('message timeline can be enabled from env', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nMESSAGE_TIMELINE_ENABLED=true',
      );
      expect(AppFeatureFlags.isMessageTimelineEnabled, isTrue);
    });

    test('pet feature defaults to disabled', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isPetEnabled, isFalse);
    });

    test('pet feature stays disabled when PET_ENABLED is unset', () {
      // Sibling flag set but not PET_ENABLED - isPetEnabled must remain
      // false so partial env configs don't accidentally flip it on.
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nMESSAGE_TIMELINE_ENABLED=true',
      );
      expect(AppFeatureFlags.isPetEnabled, isFalse);
    });

    test('pet feature stays disabled when PET_ENABLED=false', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true\nPET_ENABLED=false');
      expect(AppFeatureFlags.isPetEnabled, isFalse);
    });

    test('pet feature enables only when PET_ENABLED=true', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true\nPET_ENABLED=true');
      expect(AppFeatureFlags.isPetEnabled, isTrue);
    });

    test('HANDSHAKE_ENABLED defaults to false', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isHandshakeEnabled, isFalse);
      expect(AppFeatureFlags.isSipEnabled, isFalse);
      expect(AppFeatureFlags.isMrrpEnabled, isFalse);
    });

    test('HANDSHAKE_ENABLED=true forces SIP and MRRP on', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nHANDSHAKE_ENABLED=true',
      );
      expect(AppFeatureFlags.isHandshakeEnabled, isTrue);
      expect(AppFeatureFlags.isSipEnabled, isTrue);
      expect(AppFeatureFlags.isMrrpEnabled, isTrue);
    });

    test(
      'HANDSHAKE_ENABLED=true overrides explicitly-false granular flags',
      () {
        dotenv.loadFromString(
          envString:
              'TEST_MODE=true\n'
              'HANDSHAKE_ENABLED=true\n'
              'SIP_ENABLED=false\n'
              'MRRP_ENABLED=false',
        );
        expect(AppFeatureFlags.isSipEnabled, isTrue);
        expect(AppFeatureFlags.isMrrpEnabled, isTrue);
      },
    );

    test(
      'granular SIP_ENABLED still works when HANDSHAKE_ENABLED is unset',
      () {
        dotenv.loadFromString(
          envString: 'TEST_MODE=true\nSIP_ENABLED=true\nMRRP_ENABLED=true',
        );
        expect(AppFeatureFlags.isHandshakeEnabled, isFalse);
        expect(AppFeatureFlags.isSipEnabled, isTrue);
        expect(AppFeatureFlags.isMrrpEnabled, isTrue);
      },
    );

    test('BLE state restoration defaults to enabled', () {
      dotenv.loadFromString(envString: 'TEST_MODE=true');
      expect(AppFeatureFlags.isBleStateRestorationEnabled, isTrue);
    });

    test('BLE state restoration stays enabled when explicitly true', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nBLE_STATE_RESTORATION_ENABLED=true',
      );
      expect(AppFeatureFlags.isBleStateRestorationEnabled, isTrue);
    });

    test('BLE state restoration disables via false', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nBLE_STATE_RESTORATION_ENABLED=false',
      );
      expect(AppFeatureFlags.isBleStateRestorationEnabled, isFalse);
    });

    test('BLE state restoration disables via 0', () {
      dotenv.loadFromString(
        envString: 'TEST_MODE=true\nBLE_STATE_RESTORATION_ENABLED=0',
      );
      expect(AppFeatureFlags.isBleStateRestorationEnabled, isFalse);
    });
  });

  group('IdentityConstants', () {
    test('has correct key rotation interval', () {
      expect(IdentityConstants.keyRotationIntervalHours, 24);
    });

    test('has correct key lengths', () {
      expect(IdentityConstants.identityKeyLengthBytes, 32);
      expect(IdentityConstants.encryptionKeyLengthBytes, 32);
      expect(IdentityConstants.signatureKeyLengthBytes, 64);
    });

    test('has correct nonce and salt lengths', () {
      expect(IdentityConstants.nonceLength, 12);
      expect(IdentityConstants.saltLength, 16);
    });

    test('has avatar seed', () {
      expect(IdentityConstants.avatarSeed, 8);
    });
  });

  group('FeedConstants', () {
    test('has correct radius values', () {
      expect(FeedConstants.defaultRadiusMeters, 5000);
      expect(FeedConstants.maxRadiusMeters, 50000);
      expect(FeedConstants.minRadiusMeters, 100);
    });

    test('has correct post limits', () {
      expect(FeedConstants.maxPostLengthChars, 1000);
      expect(FeedConstants.maxMediaAttachments, 4);
      expect(FeedConstants.maxMediaSizeMb, 10);
    });

    test('has correct feed settings', () {
      expect(FeedConstants.trendingWindowHours, 24);
      expect(FeedConstants.maxFeedItems, 500);
    });

    test('weights sum to 1.0', () {
      final totalWeight =
          FeedConstants.proximityWeight +
          FeedConstants.recencyWeight +
          FeedConstants.propagationWeight;
      expect(totalWeight, 1.0);
    });
  });

  group('CommunityConstants', () {
    test('has correct member limits', () {
      expect(CommunityConstants.maxMembersPerGroup, 100);
    });

    test('has correct name/description limits', () {
      expect(CommunityConstants.maxGroupNameLength, 50);
      expect(CommunityConstants.maxGroupDescriptionLength, 500);
    });

    test('has correct join settings', () {
      expect(CommunityConstants.joinCodeLength, 8);
      expect(CommunityConstants.proximityJoinRadiusMeters, 50);
    });

    test('has correct voting duration', () {
      expect(CommunityConstants.votingDurationHours, 24);
    });
  });

  group('MeshConstants', () {
    test('has correct hop settings', () {
      expect(MeshConstants.maxHopCount, 7);
      expect(MeshConstants.defaultTtlHops, 3);
    });

    test('has correct packet settings', () {
      expect(MeshConstants.packetRetryCount, 3);
      expect(MeshConstants.packetRetryDelayMs, 500);
      expect(MeshConstants.maxPacketSizeBytes, 256);
      expect(MeshConstants.chunkSizeBytes, 200);
    });

    test('has correct discovery settings', () {
      expect(MeshConstants.discoveryIntervalSeconds, 30);
      expect(MeshConstants.presenceTimeoutSeconds, 300);
    });
  });

  group('UiConstants', () {
    test('has correct padding and radius values', () {
      expect(UiConstants.defaultPadding, 16.0);
      expect(UiConstants.cardBorderRadius, 16.0);
      expect(UiConstants.buttonBorderRadius, 12.0);
    });

    test('has correct avatar sizes', () {
      expect(UiConstants.avatarSizeSmall, 32.0);
      expect(UiConstants.avatarSizeMedium, 48.0);
      expect(UiConstants.avatarSizeLarge, 72.0);
    });

    test('has correct animation durations', () {
      expect(UiConstants.animationDurationMs, 200);
      expect(UiConstants.longAnimationDurationMs, 400);
    });
  });

  group('ContentTtl', () {
    test('has all expected values', () {
      expect(ContentTtl.values.length, 6);
    });

    test('oneHour has correct hours', () {
      expect(ContentTtl.oneHour.hours, 1);
      expect(ContentTtl.oneHour.displayName, '1 hour');
    });

    test('sixHours has correct hours', () {
      expect(ContentTtl.sixHours.hours, 6);
      expect(ContentTtl.sixHours.displayName, '6 hours');
    });

    test('oneDay has correct hours', () {
      expect(ContentTtl.oneDay.hours, 24);
      expect(ContentTtl.oneDay.displayName, '1 day');
    });

    test('threeDays has correct hours', () {
      expect(ContentTtl.threeDays.hours, 72);
      expect(ContentTtl.threeDays.displayName, '3 days');
    });

    test('oneWeek has correct hours', () {
      expect(ContentTtl.oneWeek.hours, 168);
      expect(ContentTtl.oneWeek.displayName, '1 week');
    });

    test('permanent has zero hours', () {
      expect(ContentTtl.permanent.hours, 0);
      expect(ContentTtl.permanent.displayName, 'Permanent');
    });
  });

  group('EncryptionLevel', () {
    test('has all expected values', () {
      expect(EncryptionLevel.values.length, 3);
    });

    test('none has zero key bytes', () {
      expect(EncryptionLevel.none.keyBytes, 0);
      expect(EncryptionLevel.none.name, 'None');
      expect(EncryptionLevel.none.description, 'No encryption');
    });

    test('basic has 16 key bytes', () {
      expect(EncryptionLevel.basic.keyBytes, 16);
      expect(EncryptionLevel.basic.name, 'Basic');
      expect(EncryptionLevel.basic.description, '128-bit encryption');
    });

    test('e2ee has 32 key bytes', () {
      expect(EncryptionLevel.e2ee.keyBytes, 32);
      expect(EncryptionLevel.e2ee.name, 'E2EE');
      expect(EncryptionLevel.e2ee.description, 'End-to-end encryption');
    });
  });

  group('NetworkMode', () {
    test('has all expected values', () {
      expect(NetworkMode.values.length, 3);
    });

    test('meshOnly has correct properties', () {
      expect(NetworkMode.meshOnly.displayName, 'Mesh Only');
      expect(
        NetworkMode.meshOnly.description,
        'Communication only via mesh network',
      );
    });

    test('internetOnly has correct properties', () {
      expect(NetworkMode.internetOnly.displayName, 'Internet Only');
      expect(
        NetworkMode.internetOnly.description,
        'Communication only via internet',
      );
    });

    test('hybrid has correct properties', () {
      expect(NetworkMode.hybrid.displayName, 'Hybrid');
      expect(NetworkMode.hybrid.description, 'Use both mesh and internet');
    });
  });

  group('PrivacyLevel', () {
    test('has all expected values', () {
      expect(PrivacyLevel.values.length, 4);
    });

    test('public has correct properties', () {
      expect(PrivacyLevel.public.displayName, 'Public');
      expect(PrivacyLevel.public.description, 'Visible to all nodes in radius');
    });

    test('friends has correct properties', () {
      expect(PrivacyLevel.friends.displayName, 'Friends');
      expect(
        PrivacyLevel.friends.description,
        'Visible to verified friends only',
      );
    });

    test('meshOnly has correct properties', () {
      expect(PrivacyLevel.meshOnly.displayName, 'Mesh Only');
      expect(PrivacyLevel.meshOnly.description, 'Never leaves mesh network');
    });

    test('private_ has correct properties', () {
      expect(PrivacyLevel.private_.displayName, 'Private');
      expect(PrivacyLevel.private_.description, 'End-to-end encrypted');
    });
  });
}
