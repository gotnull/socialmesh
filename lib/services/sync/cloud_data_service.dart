// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Deletes the signed-in user's cloud data through the deleteCloudData Cloud
// Function: every Cloud Sync collection and the app settings saved to the
// account. The account, its subscription and the public profile stay. The
// function works whatever the subscription state and counts what is left
// before it answers, so success is reported only when nothing remains.

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../core/logging.dart';

/// Outcome of [CloudDataService.deleteAll].
enum CloudDataDeleteStatus {
  /// Everything was deleted and the server found nothing left.
  deleted,

  /// No user is signed in.
  signedOut,

  /// The server could not be reached, refused, or still found data.
  failed,
}

class CloudDataDeleteResult {
  const CloudDataDeleteResult(this.status, {this.deletedCount = 0});

  final CloudDataDeleteStatus status;

  /// Documents deleted, plus one when saved settings were removed.
  final int deletedCount;
}

class CloudDataService {
  CloudDataService({FirebaseFunctions? functions, FirebaseAuth? auth})
    : _functionsOverride = functions,
      _authOverride = auth;

  final FirebaseFunctions? _functionsOverride;
  final FirebaseAuth? _authOverride;

  static const Duration timeout = Duration(minutes: 5);

  Future<CloudDataDeleteResult> deleteAll() async {
    if ((_authOverride ?? FirebaseAuth.instance).currentUser == null) {
      return const CloudDataDeleteResult(CloudDataDeleteStatus.signedOut);
    }
    try {
      final callable = (_functionsOverride ?? FirebaseFunctions.instance)
          .httpsCallable(
            'deleteCloudData',
            options: HttpsCallableOptions(timeout: timeout),
          );
      final response = await callable.call<Map<String, dynamic>>();
      return parse(response.data);
    } on FirebaseFunctionsException catch (e) {
      AppLogging.sync('Cloud data deletion failed: ${e.code}');
      return const CloudDataDeleteResult(CloudDataDeleteStatus.failed);
    } catch (e) {
      AppLogging.sync('Cloud data deletion failed: $e');
      return const CloudDataDeleteResult(CloudDataDeleteStatus.failed);
    }
  }

  /// Read the function's answer. Anything other than zero remaining is a
  /// failure, whatever was deleted.
  static CloudDataDeleteResult parse(Map<String, dynamic> data) {
    final remaining = data['remaining'];
    final deleted = data['deleted'];
    if (remaining is! int || deleted is! Map) {
      AppLogging.sync('Cloud data deletion: unexpected answer');
      return const CloudDataDeleteResult(CloudDataDeleteStatus.failed);
    }
    var count = 0;
    for (final value in deleted.values) {
      if (value is int) count += value;
    }
    if (data['preferencesRemoved'] == true) count += 1;
    if (remaining != 0) {
      AppLogging.sync('Cloud data deletion left $remaining items');
      return CloudDataDeleteResult(
        CloudDataDeleteStatus.failed,
        deletedCount: count,
      );
    }
    AppLogging.sync('Cloud data deleted: $count items');
    return CloudDataDeleteResult(
      CloudDataDeleteStatus.deleted,
      deletedCount: count,
    );
  }
}
