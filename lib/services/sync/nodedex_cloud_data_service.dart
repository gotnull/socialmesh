// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Deletes the signed-in user's NodeDex documents from Cloud Sync.
//
// Works whatever the user's Cloud Sync entitlement: the Firestore rules let
// an owner read and delete their own `nodedex_sync` documents without a
// subscription, so a lapsed subscriber can still remove what was uploaded.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../core/logging.dart';
import 'sync_contract.dart';

/// Outcome of [NodeDexCloudDataService.deleteAll].
enum NodeDexCloudDeleteStatus {
  /// Every document was deleted ([NodeDexCloudDeleteResult.deletedCount]
  /// may be zero when there was nothing stored).
  deleted,

  /// No user is signed in, so there is no cloud copy to reach.
  signedOut,

  /// The server could not be reached or refused the request. Some
  /// documents may already have been deleted.
  failed,
}

/// Result of a cloud NodeDex deletion.
class NodeDexCloudDeleteResult {
  final NodeDexCloudDeleteStatus status;
  final int deletedCount;

  const NodeDexCloudDeleteResult(this.status, {this.deletedCount = 0});
}

/// Removes the NodeDex copy stored under `users/{uid}/nodedex_sync`.
class NodeDexCloudDataService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;

  /// Documents deleted per batch; below Firestore's 500-write batch limit.
  static const int pageSize = 400;

  NodeDexCloudDataService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestoreOverride = firestore,
      _authOverride = auth;

  /// Delete every NodeDex document of the signed-in user.
  ///
  /// Pages are read from the server, never the local cache, so an offline
  /// device reports [NodeDexCloudDeleteStatus.failed] instead of an empty
  /// (and wrong) "nothing to delete".
  Future<NodeDexCloudDeleteResult> deleteAll() async {
    var deleted = 0;
    try {
      final user = (_authOverride ?? FirebaseAuth.instance).currentUser;
      if (user == null) {
        return const NodeDexCloudDeleteResult(
          NodeDexCloudDeleteStatus.signedOut,
        );
      }
      final firestore = _firestoreOverride ?? FirebaseFirestore.instance;
      final collection = firestore
          .collection('users')
          .doc(user.uid)
          .collection(
            syncTypeConfigs[SyncType.nodedexEntry]!.cloudCollectionPath,
          );

      deleted = await deletePages((limit) async {
        final page = await collection
            .limit(limit)
            .get(const GetOptions(source: Source.server));
        if (page.docs.isEmpty) return 0;
        final batch = firestore.batch();
        for (final doc in page.docs) {
          batch.delete(doc.reference);
        }
        await batch.commit();
        return page.docs.length;
      }, onPage: (deletedSoFar) => deleted = deletedSoFar);

      AppLogging.sync('NodeDex cloud copy deleted: $deleted documents');
      return NodeDexCloudDeleteResult(
        NodeDexCloudDeleteStatus.deleted,
        deletedCount: deleted,
      );
    } catch (e) {
      AppLogging.sync(
        'NodeDex cloud copy deletion failed after $deleted documents: $e',
      );
      return NodeDexCloudDeleteResult(
        NodeDexCloudDeleteStatus.failed,
        deletedCount: deleted,
      );
    }
  }

  /// Call [deletePage] with [pageSize] until a page comes back short, and
  /// return the total deleted. [deletePage] deletes up to `limit` documents
  /// and returns how many it deleted; [onPage] receives the running total
  /// after each page, so a caller still knows it if a later page throws.
  static Future<int> deletePages(
    Future<int> Function(int limit) deletePage, {
    void Function(int deletedSoFar)? onPage,
  }) async {
    var total = 0;
    while (true) {
      final count = await deletePage(pageSize);
      total += count;
      onPage?.call(total);
      if (count < pageSize) return total;
    }
  }
}
