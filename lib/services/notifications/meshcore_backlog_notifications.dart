// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Channel messages and room posts that waited on a MeshCore radio while the
// app was disconnected all come off its queue in one drain after it
// reconnects. Announcing each would sound one alert per message, so they
// are counted per conversation and announced once when the drain ends.
// Direct messages are not collected here: each still gets its own alert.

/// One backlog message that would have been notified on its own.
class MeshCoreBacklogMessage {
  /// A channel message: [conversationName] is the channel name.
  const MeshCoreBacklogMessage.channel({
    required int this.channelIndex,
    required this.conversationName,
    required this.senderName,
    required this.text,
  }) : pubKeyHex = null;

  /// A room post: [conversationName] is the room server's name.
  const MeshCoreBacklogMessage.room({
    required String this.pubKeyHex,
    required this.conversationName,
    required this.text,
  }) : channelIndex = null,
       senderName = conversationName;

  final int? channelIndex;
  final String? pubKeyHex;
  final String conversationName;
  final String senderName;
  final String text;

  String get _key =>
      channelIndex != null ? 'channel:$channelIndex' : 'room:$pubKeyHex';
}

/// The backlog of one conversation: its latest message and how many there
/// were.
class MeshCoreBacklogGroup {
  const MeshCoreBacklogGroup({required this.latest, required this.count});

  final MeshCoreBacklogMessage latest;
  final int count;
}

/// Counts the backlog of one drain, per conversation, in the order each
/// conversation was first heard.
class MeshCoreBacklogNotifications {
  final Map<String, MeshCoreBacklogGroup> _groups = {};
  bool _closed = false;

  /// Counts [message]. Returns false once [close] has run, when the caller
  /// should notify the message on its own.
  bool add(MeshCoreBacklogMessage message) {
    if (_closed) return false;
    final key = message._key;
    final count = (_groups[key]?.count ?? 0) + 1;
    // Re-inserting keeps the first-heard position in a Dart map.
    _groups[key] = MeshCoreBacklogGroup(latest: message, count: count);
    return true;
  }

  /// Ends the drain and returns what it collected.
  List<MeshCoreBacklogGroup> close() {
    _closed = true;
    return _groups.values.toList(growable: false);
  }
}
