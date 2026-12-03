// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:socialmesh/l10n/l10n_utils.dart';

/// All supported deep link types in SocialMesh.
///
/// Each type corresponds to a specific feature/screen that can be
/// reached via deep link. The `invalid` type is used for malformed
/// links that should fail gracefully.
enum DeepLinkType {
  /// Node sharing: socialmesh://node/{base64} or https://socialmesh.app/share/node/{id}
  node,

  /// Channel import: socialmesh://channel/{base64} or socialmesh://channel/id:{firestoreId} or https://socialmesh.app/share/channel/{id}
  channel,

  /// User profile: socialmesh://profile/{displayName} or https://socialmesh.app/share/profile/{displayName}
  profile,

  /// Shared widget: socialmesh://widget/{widgetId} or https://socialmesh.app/share/widget/{id}
  widget,

  /// Social post: socialmesh://post/{postId} or https://socialmesh.app/share/post/{id}
  post,

  /// Map location: socialmesh://location?lat=X&lng=Y or https://socialmesh.app/share/location?...
  location,

  /// Automation template: socialmesh://automation/{base64} or https://socialmesh.app/share/automation/{id}
  automation,

  /// Channel invite: socialmesh://channel-invite/{inviteId}#t={secret}
  /// or https://socialmesh.app/share/channel/{inviteId}#t={secret}
  channelInvite,

  /// Help Circle invite: socialmesh://help-circle/{base64} or
  /// https://socialmesh.app/share/help-circle/{base64}. The base64 payload is
  /// JSON {nodeNum, longName, shortName} identifying the inviter's node. Adding
  /// the inviter to the local Help Circle is ALWAYS gated behind an explicit
  /// user confirm (no silent auto-add) - trust is consent-based.
  helpCircleInvite,

  /// Aether flight: socialmesh://aether/flight/{shareId}
  /// or https://socialmesh.app/aether/flight/{shareId}
  aetherFlight,

  /// Legal document: https://socialmesh.app/terms or https://socialmesh.app/privacy
  /// or socialmesh://legal/terms or socialmesh://legal/privacy
  legal,

  /// External purchase return: socialmesh://purchase-return?sessionId=XYZ
  /// The redirect itself NEVER unlocks anything - it kicks off polling
  /// against the backend, which only flips to `paid` once the
  /// Buy Me a Coffee webhook lands.
  purchaseReturn,

  /// License org invite (slice N+5): socialmesh://invite/{token}
  /// or https://socialmesh.app/invite/{token}. Token is a single-use
  /// LINV-prefixed string the server validates inside
  /// acceptLicenseOrgInvite. The screen MUST gate redemption behind
  /// an explicit user accept tap (no silent auto-redeem).
  licenseOrgInvite,

  /// Invalid/unrecognized deep link - routes to fallback
  invalid,
}

/// Represents a fully parsed and validated deep link.
///
/// This is the canonical model for all deep links in the app.
/// All deep link handlers receive this type after parsing.
class ParsedDeepLink {
  const ParsedDeepLink({
    required this.type,
    required this.originalUri,
    this.nodeNum,
    this.nodeLongName,
    this.nodeShortName,
    this.nodeUserId,
    this.nodeLatitude,
    this.nodeLongitude,
    this.nodeFirestoreId,
    this.channelBase64Data,
    this.channelFirestoreId,
    this.profileDisplayName,
    this.widgetId,
    this.widgetBase64Data,
    this.widgetFirestoreId,
    this.postId,
    this.locationLatitude,
    this.locationLongitude,
    this.locationLabel,
    this.automationBase64Data,
    this.automationFirestoreId,
    this.channelInviteId,
    this.channelInviteSecret,
    this.helpCircleInviteNodeNum,
    this.helpCircleInviteLongName,
    this.helpCircleInviteShortName,
    this.aetherFlightShareId,
    this.legalDocument,
    this.legalSectionAnchor,
    this.purchaseSessionId,
    this.licenseOrgInviteToken,
    this.validationErrors = const [],
  });

  /// The type of deep link.
  final DeepLinkType type;

  /// The original URI string that was parsed.
  final String originalUri;

  // Node-specific fields
  final int? nodeNum;
  final String? nodeLongName;
  final String? nodeShortName;
  final String? nodeUserId;
  final double? nodeLatitude;
  final double? nodeLongitude;
  final String? nodeFirestoreId;

  // Channel-specific fields
  final String? channelBase64Data;

  /// Firestore document ID for cloud-stored shared channels
  final String? channelFirestoreId;

  // Profile-specific fields
  final String? profileDisplayName;

  // Widget-specific fields
  /// Shared widget ID (Firestore document ID)
  final String? widgetId;

  /// Base64-encoded widget schema for direct sharing (QR code/deep link)
  final String? widgetBase64Data;

  /// Firestore document ID for cloud-stored shared widgets
  final String? widgetFirestoreId;

  // Post-specific fields
  final String? postId;

  // Location-specific fields
  final double? locationLatitude;
  final double? locationLongitude;
  final String? locationLabel;

  // Automation-specific fields
  final String? automationBase64Data;
  final String? automationFirestoreId;

  // Channel invite fields
  /// Invite ID from the URL path
  final String? channelInviteId;

  /// Invite secret from the URL fragment (#t=...)
  final String? channelInviteSecret;

  // Help Circle invite fields
  /// Inviter's node number (Meshtastic nodeNum) from the invite payload.
  final int? helpCircleInviteNodeNum;

  /// Inviter's long/display name (used as the Help Circle display snapshot).
  final String? helpCircleInviteLongName;

  /// Inviter's short name (fallback label).
  final String? helpCircleInviteShortName;

  // Aether flight fields
  /// Share ID for the Aether flight (e.g. 'ae_cf31d1ccc6faef3a')
  final String? aetherFlightShareId;

  // Legal document fields
  /// Which legal document: 'terms' or 'privacy'
  final String? legalDocument;

  /// Optional section anchor within the document (e.g. 'radio-compliance')
  final String? legalSectionAnchor;

  // External purchase return fields
  /// Session id from socialmesh://purchase-return?sessionId=… - handed
  /// to ExternalPurchaseService to start polling for webhook confirmation.
  final String? purchaseSessionId;

  // License org invite fields (slice N+5)
  /// Plaintext LINV-XXXXXX-XXXXXX-XXXXXX-XXXXXX token from
  /// `/invite/{token}` deep links. Routed to [InviteAcceptScreen]
  /// where the user explicitly accepts before the token is sent to
  /// `acceptLicenseOrgInvite`. The token is opaque to the client;
  /// the server validates the LINV shape + redemption state.
  final String? licenseOrgInviteToken;

  /// Validation errors encountered during parsing.
  /// Empty list means the deep link is valid.
  final List<String> validationErrors;

  /// Whether this deep link is valid and can be routed.
  bool get isValid => type != DeepLinkType.invalid && validationErrors.isEmpty;

  /// Whether this node link needs to fetch data from Firestore.
  bool get needsFirestoreFetch =>
      type == DeepLinkType.node && nodeFirestoreId != null && nodeNum == null;

  /// Whether this node link has complete data for local processing.
  bool get hasCompleteNodeData => type == DeepLinkType.node && nodeNum != null;

  /// Whether this widget link has base64 data for direct import.
  bool get hasWidgetBase64Data =>
      type == DeepLinkType.widget && widgetBase64Data != null;

  /// Whether this widget link needs to fetch data from Firestore.
  bool get hasWidgetFirestoreId =>
      type == DeepLinkType.widget && widgetFirestoreId != null;

  /// Whether this channel link has base64 data for direct import.
  bool get hasChannelBase64Data =>
      type == DeepLinkType.channel && channelBase64Data != null;

  /// Whether this channel link needs to fetch data from Firestore.
  bool get hasChannelFirestoreId =>
      type == DeepLinkType.channel && channelFirestoreId != null;

  /// Whether this is a complete channel invite link.
  bool get hasChannelInvite =>
      type == DeepLinkType.channelInvite &&
      channelInviteId != null &&
      channelInviteSecret != null;

  /// Whether this is a complete Help Circle invite link.
  bool get hasHelpCircleInvite =>
      type == DeepLinkType.helpCircleInvite && helpCircleInviteNodeNum != null;

  /// Whether this is a valid Aether flight link.
  bool get hasAetherFlightShareId =>
      type == DeepLinkType.aetherFlight && aetherFlightShareId != null;

  /// Whether this is a legal document link.
  bool get isLegalLink => type == DeepLinkType.legal && legalDocument != null;

  /// Whether this is a valid purchase-return link with a session id.
  bool get hasPurchaseSessionId =>
      type == DeepLinkType.purchaseReturn &&
      purchaseSessionId != null &&
      purchaseSessionId!.isNotEmpty;

  /// Whether this legal link targets the terms of service.
  bool get isTermsLink => legalDocument == 'terms';

  /// Whether this legal link targets the privacy policy.
  bool get isPrivacyLink => legalDocument == 'privacy';

  /// Create an invalid deep link with errors.
  factory ParsedDeepLink.invalid(String originalUri, List<String> errors) {
    return ParsedDeepLink(
      type: DeepLinkType.invalid,
      originalUri: originalUri,
      validationErrors: errors,
    );
  }

  /// Create a copy with updated node data (after Firestore fetch).
  ParsedDeepLink copyWithNodeData({
    int? nodeNum,
    String? nodeLongName,
    String? nodeShortName,
    String? nodeUserId,
    double? nodeLatitude,
    double? nodeLongitude,
  }) {
    return ParsedDeepLink(
      type: type,
      originalUri: originalUri,
      nodeNum: nodeNum ?? this.nodeNum,
      nodeLongName: nodeLongName ?? this.nodeLongName,
      nodeShortName: nodeShortName ?? this.nodeShortName,
      nodeUserId: nodeUserId ?? this.nodeUserId,
      nodeLatitude: nodeLatitude ?? this.nodeLatitude,
      nodeLongitude: nodeLongitude ?? this.nodeLongitude,
      nodeFirestoreId: nodeFirestoreId,
      channelBase64Data: channelBase64Data,
      channelFirestoreId: channelFirestoreId,
      profileDisplayName: profileDisplayName,
      widgetId: widgetId,
      widgetFirestoreId: widgetFirestoreId,
      postId: postId,
      locationLatitude: locationLatitude,
      automationBase64Data: automationBase64Data,
      automationFirestoreId: automationFirestoreId,
      channelInviteId: channelInviteId,
      channelInviteSecret: channelInviteSecret,
      aetherFlightShareId: aetherFlightShareId,
      legalDocument: legalDocument,
      legalSectionAnchor: legalSectionAnchor,
      locationLongitude: locationLongitude,
      locationLabel: locationLabel,
      validationErrors: validationErrors,
    );
  }

  @override
  String toString() {
    return 'ParsedDeepLink(type: $type, uri: $originalUri, valid: $isValid, errors: $validationErrors)';
  }
}

/// Result of a deep link routing operation.
class DeepLinkRouteResult {
  const DeepLinkRouteResult({
    required this.routeName,
    this.arguments,
    this.requiresAuth = false,
    this.requiresDevice = false,
    this.fallbackMessage,
    this.messageOnly = false,
  });

  /// The route name to navigate to.
  final String routeName;

  /// Arguments to pass to the route.
  final Map<String, dynamic>? arguments;

  /// Whether this route requires authentication.
  final bool requiresAuth;

  /// Whether this route requires a connected device.
  final bool requiresDevice;

  /// Message to show if navigation fails.
  final String? fallbackMessage;

  /// When true the link opens nothing: [fallbackMessage] is shown instead.
  final bool messageOnly;

  /// Fallback route when the primary route cannot be reached.
  static DeepLinkRouteResult get fallback => DeepLinkRouteResult(
    routeName: '/main',
    fallbackMessage: safeL10n().deepLinkUnableToOpenLink,
  );

  @override
  String toString() {
    return 'DeepLinkRouteResult(route: $routeName, args: $arguments)';
  }
}
