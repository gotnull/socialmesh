// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../core/logging.dart';
import '../core/secure_storage_options.dart';
import '../main.dart' show firebaseReady;
import '../services/local_data_wipe_service.dart';
import '../services/notifications/push_notification_service.dart';

import 'package:socialmesh/l10n/l10n_utils.dart';

/// Exception thrown when account linking is required
/// (e.g., GitHub sign-in with an email that's already linked to Google)
class AccountLinkingRequiredException implements Exception {
  final String email;
  final AuthCredential pendingCredential;
  final List<String> existingProviders;

  AccountLinkingRequiredException({
    required this.email,
    required this.pendingCredential,
    required this.existingProviders,
  });

  String get message =>
      'Account exists with different credential. Sign in with ${existingProviders.join(" or ")} to link GitHub.'; // lint-allow: hardcoded-string
}

/// Reactive provider that completes when Firebase is initialized (or fails).
///
/// Wraps the global [firebaseReady] Future so that any provider watching it
/// will automatically rebuild once Firebase finishes initializing. Without
/// this, providers that check Firebase state at build time can get permanently
/// stuck if Firebase initializes after the provider's first evaluation.
final firebaseReadyProvider = FutureProvider<bool>((ref) async {
  return firebaseReady;
});

/// Provider for the Firebase Auth instance.
///
/// Watches [firebaseReadyProvider] so it re-evaluates when Firebase finishes
/// initializing. Before Firebase is ready, this provider throws (putting
/// [authStateProvider] into error/loading state). Once Firebase is ready,
/// the entire auth chain - authStateProvider -> currentUserProvider ->
/// isSignedInProvider - re-evaluates automatically.
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) {
  final isReady =
      ref.watch(firebaseReadyProvider).whenOrNull(data: (v) => v) ?? false;
  if (!isReady) {
    throw StateError('Firebase not initialized yet');
  }
  return FirebaseAuth.instance;
});

/// Stream provider for auth state changes.
///
/// Guards against [firebaseAuthProvider] throwing [StateError] when Firebase
/// has not finished initializing (common on Android where init is slower).
/// Returns a single-element stream of `null` (treated as signed-out) until
/// Firebase is ready, then automatically rebuilds via [firebaseReadyProvider].
final authStateProvider = StreamProvider<User?>((ref) {
  final isReady =
      ref.watch(firebaseReadyProvider).whenOrNull(data: (v) => v) ?? false;
  if (!isReady) {
    return Stream.value(null);
  }
  final auth = ref.watch(firebaseAuthProvider);
  return auth.authStateChanges();
});

/// Provider for the current user (nullable)
final currentUserProvider = Provider<User?>((ref) {
  final authState = ref.watch(authStateProvider);
  return authState.when(
    data: (user) => user,
    loading: () => null,
    error: (_, _) => null,
  );
});

/// Provider to check if user is signed in
final isSignedInProvider = Provider<bool>((ref) {
  return ref.watch(currentUserProvider) != null;
});

/// Service for authentication operations
class AuthService {
  final FirebaseAuth _auth;

  AuthService(this._auth);

  User? get currentUser => _auth.currentUser;

  bool get isSignedIn => currentUser != null;

  /// Log user info for debugging (masks sensitive data)
  void _logUserInfo(String context, User? user) {
    if (user == null) {
      AppLogging.auth('$context - User: null');
      return;
    }
    final email = user.email;
    final maskedEmail = email != null
        ? '${email.substring(0, email.indexOf('@').clamp(0, 3))}***@${email.split('@').last}'
        : 'none';
    AppLogging.auth(
      '$context - User: uid=${user.uid.length >= 8 ? user.uid.substring(0, 8) : user.uid}..., '
      'email=$maskedEmail, isAnonymous=${user.isAnonymous}, '
      'providers=${user.providerData.map((p) => p.providerId).join(", ")}',
    );
  }

  /// Get the current user's ID token for API requests
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('getIdToken - No user signed in');
      return null;
    }
    AppLogging.auth(
      'getIdToken - Fetching token (forceRefresh=$forceRefresh) for uid=${user.uid.length >= 8 ? user.uid.substring(0, 8) : user.uid}...',
    );
    try {
      final token = await user.getIdToken(forceRefresh);
      AppLogging.auth(
        'getIdToken - Token fetched (length=${token?.length ?? 0})',
      );
      return token;
    } catch (e) {
      AppLogging.auth('getIdToken - Error: $e');
      rethrow;
    }
  }

  /// Get the current user's ID token result for claims extraction.
  ///
  /// Returns the full [IdTokenResult] including custom claims (orgId, role)
  /// and expiration time. Used by [ClaimsNotifier] to extract and cache
  /// enterprise org claims from the JWT.
  Future<IdTokenResult?> getIdTokenResult({bool forceRefresh = false}) async {
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('getIdTokenResult - No user signed in');
      return null;
    }
    try {
      final result = await user.getIdTokenResult(forceRefresh);
      AppLogging.auth(
        'getIdTokenResult - Token result fetched '
        '(claims keys=${result.claims?.keys.toList()}, '
        'expiry=${result.expirationTime})',
      );
      return result;
    } catch (e) {
      AppLogging.auth('getIdTokenResult - Error: $e');
      rethrow;
    }
  }

  /// Sign in anonymously (for basic functionality)
  Future<UserCredential> signInAnonymously() async {
    AppLogging.auth('signInAnonymously - START');
    try {
      final credential = await _auth.signInAnonymously();
      _logUserInfo('signInAnonymously - ✅ SUCCESS', credential.user);
      return credential;
    } catch (e) {
      AppLogging.auth('signInAnonymously - ERROR: $e');
      rethrow;
    }
  }

  /// If the current user is anonymous, upgrade their account in place
  /// by linking the supplied credential. Otherwise plain
  /// `signInWithCredential`.
  ///
  /// Why this matters: every install gets an anonymous Firebase uid at
  /// app launch (see `_ensureAnonymousAuth` in main.dart). When the user
  /// later signs in with a real provider, calling `signInWithCredential`
  /// directly would discard the anonymous uid and produce a fresh one -
  /// orphaning any data keyed on the previous uid (profile prefs, bug
  /// history, RevenueCat alias chain, app-state Firestore docs).
  /// `linkWithCredential` preserves the uid through the upgrade.
  ///
  /// Conflict path: when the credential already belongs to an existing
  /// real account (different person previously signed up with the same
  /// email/Google/Apple identity), the link operation fails with
  /// `credential-already-in-use` or `email-already-in-use`. In that
  /// case we fall back to a plain sign-in - the anon data is orphaned,
  /// but successfully signing the user into their existing real
  /// account is a stronger requirement than preserving anon state.
  ///
  /// Marked `@visibleForTesting` so the helper can be exercised
  /// directly without spinning up the upstream OAuth flows
  /// (GoogleSignIn, AppleSignIn, etc.) that the public sign-in
  /// methods wrap. NOT a public API surface - call only from tests
  /// or from the sign-in methods on this class.
  @visibleForTesting
  Future<UserCredential> linkAnonOrSignInWithCredential(
    AuthCredential credential,
  ) async {
    final current = _auth.currentUser;
    if (current != null && current.isAnonymous) {
      try {
        AppLogging.auth(
          'linkAnonOrSignInWithCredential - linking anon uid=${current.uid.length >= 8 ? current.uid.substring(0, 8) : current.uid}...',
        );
        return await current.linkWithCredential(credential);
      } on FirebaseAuthException catch (e) {
        if (e.code == 'credential-already-in-use' ||
            e.code == 'email-already-in-use') {
          AppLogging.auth(
            'linkAnonOrSignInWithCredential - link conflict (${e.code}) - falling back to signInWithCredential, anon data orphaned',
          );
          return await _auth.signInWithCredential(credential);
        }
        rethrow;
      }
    }
    return await _auth.signInWithCredential(credential);
  }

  /// Provider-flow equivalent of [linkAnonOrSignInWithCredential] for
  /// flows that go through `signInWithProvider` (GitHub, Twitter) where
  /// no `AuthCredential` is constructed client-side.
  ///
  /// Marked `@visibleForTesting` for the same reason as
  /// [linkAnonOrSignInWithCredential].
  @visibleForTesting
  Future<UserCredential> linkAnonOrSignInWithProvider(
    AuthProvider provider,
  ) async {
    final current = _auth.currentUser;
    if (current != null && current.isAnonymous) {
      try {
        AppLogging.auth(
          'linkAnonOrSignInWithProvider - linking anon uid=${current.uid.length >= 8 ? current.uid.substring(0, 8) : current.uid}...',
        );
        return await current.linkWithProvider(provider);
      } on FirebaseAuthException catch (e) {
        if (e.code == 'credential-already-in-use' ||
            e.code == 'email-already-in-use') {
          AppLogging.auth(
            'linkAnonOrSignInWithProvider - link conflict (${e.code}) - falling back to signInWithProvider, anon data orphaned',
          );
          return await _auth.signInWithProvider(provider);
        }
        rethrow;
      }
    }
    return await _auth.signInWithProvider(provider);
  }

  /// Sign in with email and password
  Future<UserCredential> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final maskedEmail =
        '${email.substring(0, email.indexOf('@').clamp(0, 3))}***@${email.split('@').last}';
    AppLogging.auth('signInWithEmail - START - email=$maskedEmail');
    try {
      final emailCredential = EmailAuthProvider.credential(
        email: email,
        password: password,
      );
      final credential = await linkAnonOrSignInWithCredential(emailCredential);
      _logUserInfo('signInWithEmail - ✅ SUCCESS', credential.user);
      return credential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('signInWithEmail - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('signInWithEmail - ERROR: $e');
      rethrow;
    }
  }

  /// Create a new account with email and password.
  ///
  /// If the user is currently anonymous, upgrades the anon account in
  /// place by linking the email credential - preserves the uid and any
  /// data tied to it. Conflict (`email-already-in-use`) is NOT
  /// silently downgraded to a sign-in: the caller explicitly asked to
  /// CREATE an account, so a conflict should surface as an error and
  /// let the UI guide them to the sign-in path instead.
  Future<UserCredential> createAccount({
    required String email,
    required String password,
  }) async {
    final maskedEmail =
        '${email.substring(0, email.indexOf('@').clamp(0, 3))}***@${email.split('@').last}';
    AppLogging.auth('createAccount - START - email=$maskedEmail');
    try {
      final current = _auth.currentUser;
      UserCredential credential;
      if (current != null && current.isAnonymous) {
        AppLogging.auth(
          'createAccount - linking anon uid=${current.uid.length >= 8 ? current.uid.substring(0, 8) : current.uid}...',
        );
        final emailCredential = EmailAuthProvider.credential(
          email: email,
          password: password,
        );
        credential = await current.linkWithCredential(emailCredential);
      } else {
        credential = await _auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      }
      _logUserInfo('createAccount - ✅ SUCCESS', credential.user);
      return credential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('createAccount - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('createAccount - ERROR: $e');
      rethrow;
    }
  }

  /// Sign in with Google using google_sign_in v7 API
  ///
  /// v7 separates authentication (identity) from authorization (access tokens).
  /// For Firebase Auth, we only need the idToken (identity proof).
  /// The accessToken is optional and only needed for Google API access.
  ///
  /// This implementation uses idToken-only authentication to avoid
  /// showing two separate sign-in prompts to the user.
  Future<UserCredential> signInWithGoogle() async {
    AppLogging.auth('signInWithGoogle - START');

    // Step 1: Get the singleton and initialize
    // initialize() is idempotent - safe to call multiple times
    final googleSignIn = GoogleSignIn.instance;
    await googleSignIn.initialize();
    AppLogging.auth('signInWithGoogle - GoogleSignIn initialized');

    // Step 2: Authenticate - this proves user identity and returns idToken
    // authenticate() shows the Google sign-in UI if needed
    final GoogleSignInAccount googleUser;
    try {
      googleUser = await googleSignIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        AppLogging.auth('signInWithGoogle - CANCELLED by user');
        final l10n = safeL10n();
        throw FirebaseAuthException(
          code: 'sign-in-cancelled',
          message: l10n.authErrorGoogleSignInCancelled,
        );
      }
      AppLogging.auth('signInWithGoogle - GoogleSignInException: ${e.code}');
      rethrow;
    }
    AppLogging.auth(
      'signInWithGoogle - Google user obtained: ${googleUser.email}',
    );

    // Step 3: Get idToken from authentication
    // In v7, authentication provides idToken (identity proof)
    // This is sufficient for Firebase Auth - no accessToken needed
    final idToken = googleUser.authentication.idToken;
    if (idToken == null) {
      AppLogging.auth('signInWithGoogle - No idToken received');
      final l10n = safeL10n();
      throw FirebaseAuthException(
        code: 'missing-id-token',
        message: l10n.authErrorGoogleNoIdToken,
      );
    }
    AppLogging.auth('signInWithGoogle - idToken obtained');

    // Step 4: Create Firebase credential with idToken only
    // accessToken is null - Firebase Auth works fine without it
    final credential = GoogleAuthProvider.credential(idToken: idToken);

    try {
      final userCredential = await linkAnonOrSignInWithCredential(credential);
      _logUserInfo('signInWithGoogle - ✅ SUCCESS', userCredential.user);
      return userCredential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('signInWithGoogle - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('signInWithGoogle - ERROR: $e');
      rethrow;
    }
  }

  /// Sign in with Apple
  Future<UserCredential> signInWithApple() async {
    AppLogging.auth('signInWithApple - START');

    // Generate nonce for security
    final rawNonce = _generateNonce();
    final nonce = _sha256ofString(rawNonce);
    AppLogging.auth('signInWithApple - Nonce generated');

    try {
      final appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: nonce,
      );
      AppLogging.auth(
        'signInWithApple - Apple credential obtained (email provided: ${appleCredential.email != null})',
      );

      final oauthCredential = OAuthProvider('apple.com').credential(
        idToken: appleCredential.identityToken,
        rawNonce: rawNonce,
        accessToken: appleCredential.authorizationCode,
      );

      final userCredential = await linkAnonOrSignInWithCredential(
        oauthCredential,
      );
      _logUserInfo('signInWithApple - ✅ SUCCESS', userCredential.user);

      // Apple only sends name on first sign-in, so save it if available
      if (appleCredential.givenName != null &&
          userCredential.user?.displayName == null) {
        final fullName =
            '${appleCredential.givenName ?? ''} ${appleCredential.familyName ?? ''}'
                .trim();
        if (fullName.isNotEmpty) {
          AppLogging.auth(
            'signInWithApple - Updating display name to: $fullName',
          );
          await userCredential.user?.updateDisplayName(fullName);
        }
      }

      return userCredential;
    } on SignInWithAppleAuthorizationException catch (e) {
      AppLogging.auth('signInWithApple - APPLE ERROR: code=${e.code}');
      rethrow;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('signInWithApple - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('signInWithApple - ERROR: $e');
      rethrow;
    }
  }

  /// Generate a random nonce string
  String _generateNonce([int length = 32]) {
    const charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._'; // lint-allow: hardcoded-string
    final random = Random.secure();
    return List.generate(
      length,
      (_) => charset[random.nextInt(charset.length)],
    ).join();
  }

  /// SHA256 hash of a string
  String _sha256ofString(String input) {
    final bytes = utf8.encode(input);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  /// Sign in with GitHub
  /// Note: GitHub is an "untrusted" provider in Firebase Auth.
  /// If the user already signed in with a "trusted" provider (Google, Apple)
  /// using the same email, this will throw 'account-exists-with-different-credential'.
  /// In that case, we need to link the GitHub credential to the existing account.
  ///
  /// KNOWN PLATFORM ISSUES:
  /// - Android: `signInWithProvider` requires SHA-1/SHA-256 fingerprints to be
  ///   registered in Firebase console. Missing fingerprints produce
  ///   `invalid-cert-hash`. See [_handleProviderAuthError].
  /// - iOS: `signInWithProvider` fatally crashes when MFA is required because
  ///   the native `FIRMultiFactorResolver` cannot be serialized through
  ///   Flutter's standard method channel codec (firebase_auth plugin bug).
  ///   [_guardSignInWithProviderOnIOS] blocks the attempt when MFA is enrolled.
  Future<UserCredential> signInWithGitHub() async {
    AppLogging.auth('signInWithGitHub - START');

    // iOS + MFA guard: signInWithProvider fatally crashes on iOS when MFA
    // is required (FIRMultiFactorResolver cannot be serialized through the
    // platform channel). Block the attempt and surface a helpful message.
    await _guardSignInWithProviderOnIOS('GitHub');

    final githubProvider = GithubAuthProvider();
    githubProvider.addScope('read:user');
    githubProvider.addScope('user:email');

    try {
      UserCredential userCredential;
      // Use redirect on web, popup on mobile
      if (Platform.isIOS || Platform.isAndroid) {
        AppLogging.auth('signInWithGitHub - Using signInWithProvider (mobile)');
        userCredential = await linkAnonOrSignInWithProvider(githubProvider);
      } else {
        AppLogging.auth('signInWithGitHub - Using signInWithPopup (web)');
        userCredential = await _auth.signInWithPopup(githubProvider);
      }
      _logUserInfo('signInWithGitHub - ✅ SUCCESS', userCredential.user);
      return userCredential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('signInWithGitHub - AUTH ERROR: code=${e.code}');
      _handleProviderAuthError(e, 'GitHub');
      rethrow;
    } catch (e) {
      AppLogging.auth('signInWithGitHub - ERROR: $e');
      rethrow;
    }
  }

  /// Sign in with Twitter/X
  /// Uses Firebase's built-in TwitterAuthProvider with signInWithProvider.
  /// Like GitHub, Twitter is an "untrusted" provider - if the same email
  /// exists with a trusted provider, account linking may be required.
  ///
  /// See [signInWithGitHub] for known platform issues.
  Future<UserCredential> signInWithTwitter() async {
    AppLogging.auth('signInWithTwitter - START');

    // iOS + MFA guard (see signInWithGitHub doc comment for details).
    await _guardSignInWithProviderOnIOS('Twitter/X');

    final twitterProvider = TwitterAuthProvider();

    try {
      UserCredential userCredential;
      if (Platform.isIOS || Platform.isAndroid) {
        AppLogging.auth(
          'signInWithTwitter - Using signInWithProvider (mobile)',
        );
        userCredential = await linkAnonOrSignInWithProvider(twitterProvider);
      } else {
        AppLogging.auth('signInWithTwitter - Using signInWithPopup (web)');
        userCredential = await _auth.signInWithPopup(twitterProvider);
      }
      _logUserInfo('signInWithTwitter - ✅ SUCCESS', userCredential.user);
      return userCredential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('signInWithTwitter - AUTH ERROR: code=${e.code}');
      _handleProviderAuthError(e, 'Twitter/X');
      rethrow;
    } catch (e) {
      AppLogging.auth('signInWithTwitter - ERROR: $e');
      rethrow;
    }
  }

  /// Guards against a fatal iOS crash when `signInWithProvider` encounters
  /// an MFA-enabled account.
  ///
  /// The firebase_auth iOS plugin cannot serialize `FIRMultiFactorResolver`
  /// through Flutter's standard method channel codec, causing an
  /// `NSInternalInconsistencyException` that terminates the app. This guard
  /// checks whether the currently signed-in user (if any) has MFA enrolled
  /// and throws a descriptive [FirebaseAuthException] instead of letting
  /// the native crash occur.
  ///
  /// Limitation: This only protects users who are re-authenticating (already
  /// signed in with MFA). It cannot protect the cold-sign-in case where a
  /// signed-out user tries to sign in with GitHub/Twitter and their account
  /// happens to have MFA - that scenario will still crash on iOS until
  /// the firebase_auth plugin is fixed upstream.
  Future<void> _guardSignInWithProviderOnIOS(String providerLabel) async {
    if (!Platform.isIOS) return;

    final user = _auth.currentUser;
    if (user == null) return;

    final factors = await user.multiFactor.getEnrolledFactors();
    final hasMFA = factors.isNotEmpty;
    if (hasMFA) {
      AppLogging.auth(
        '$providerLabel sign-in blocked on iOS - MFA enrolled, '
        'signInWithProvider would crash (FIRMultiFactorResolver '
        'serialization bug)',
      );
      throw FirebaseAuthException(
        code: 'provider-signin-mfa-unsupported',
        message:
            '$providerLabel sign-in with two-factor authentication is not '
            'supported on iOS. Please sign in with Google or Apple instead.',
      );
    }
  }

  /// Handles common [FirebaseAuthException] errors from `signInWithProvider`,
  /// re-throwing a more specific exception when appropriate.
  ///
  /// - `account-exists-with-different-credential` → [AccountLinkingRequiredException]
  /// - `invalid-cert-hash` → [FirebaseAuthException] with a user-friendly message
  ///   explaining the SHA fingerprint configuration issue.
  void _handleProviderAuthError(FirebaseAuthException e, String provider) {
    if (e.code == 'account-exists-with-different-credential' &&
        e.credential != null) {
      final email = e.email;
      if (email != null) {
        AppLogging.auth(
          '$provider - Account linking required for email: $email',
        );
        throw AccountLinkingRequiredException(
          email: email,
          pendingCredential: e.credential!,
          existingProviders: ['google.com', 'apple.com'],
        );
      }
    }

    if (e.code == 'invalid-cert-hash') {
      AppLogging.auth(
        '$provider - INVALID_CERT_HASH: SHA fingerprints not registered '
        'in Firebase console for this Android build',
      );
      throw FirebaseAuthException(
        code: 'invalid-cert-hash',
        message:
            '$provider sign-in is not available on this device. '
            'The app signing certificate is not registered with Firebase. '
            'Please sign in with Google or Apple instead.',
      );
    }
  }

  /// Link a pending credential to the current user
  Future<UserCredential> linkPendingCredential(
    AuthCredential credential,
  ) async {
    AppLogging.auth('linkPendingCredential - START');
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('linkPendingCredential - No current user');
      final l10n = safeL10n();
      throw FirebaseAuthException(
        code: 'no-current-user',
        message: l10n.authErrorNoCurrentUser,
      );
    }
    try {
      final userCredential = await user.linkWithCredential(credential);
      _logUserInfo('linkPendingCredential - ✅ SUCCESS', userCredential.user);
      return userCredential;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('linkPendingCredential - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('linkPendingCredential - ERROR: $e');
      rethrow;
    }
  }

  /// Check if Apple Sign-In is available (iOS/macOS only)
  Future<bool> isAppleSignInAvailable() async {
    if (!Platform.isIOS && !Platform.isMacOS) {
      AppLogging.auth('isAppleSignInAvailable - false (not iOS/macOS)');
      return false;
    }
    final available = await SignInWithApple.isAvailable();
    AppLogging.auth('isAppleSignInAvailable - $available');
    return available;
  }

  /// Update the user's display name
  Future<void> updateDisplayName(String displayName) async {
    AppLogging.auth('updateDisplayName - START - newName=$displayName');
    final user = _auth.currentUser;
    if (user != null) {
      try {
        await user.updateDisplayName(displayName);
        await user.reload();
        AppLogging.auth('updateDisplayName - SUCCESS');
      } catch (e) {
        AppLogging.auth('updateDisplayName - ERROR: $e');
        rethrow;
      }
    } else {
      AppLogging.auth('updateDisplayName - No current user');
    }
  }

  /// Send password reset email
  Future<void> sendPasswordResetEmail(String email) async {
    final maskedEmail =
        '${email.substring(0, email.indexOf('@').clamp(0, 3))}***@${email.split('@').last}';
    AppLogging.auth('sendPasswordResetEmail - START - email=$maskedEmail');
    try {
      await _auth.sendPasswordResetEmail(email: email);
      AppLogging.auth('sendPasswordResetEmail - SUCCESS');
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('sendPasswordResetEmail - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('sendPasswordResetEmail - ERROR: $e');
      rethrow;
    }
  }

  /// Sign out
  Future<void> signOut() async {
    final user = _auth.currentUser;
    _logUserInfo('signOut - START', user);
    try {
      // Remove FCM token before signing out
      AppLogging.auth('signOut - Removing FCM token...');
      await PushNotificationService().onUserSignOut();
      AppLogging.auth('signOut - FCM token removed, signing out...');
      await _auth.signOut();
      AppLogging.auth('signOut - SUCCESS');
    } catch (e) {
      AppLogging.auth('signOut - ERROR: $e');
      rethrow;
    }
  }

  /// Re-authenticate the current user with Google using v7 API
  ///
  /// Re-authentication is required for sensitive operations like:
  /// - Deleting account
  /// - Changing email/password
  /// - Linking new auth providers
  ///
  /// Uses the same v7 flow as signInWithGoogle but calls
  /// reauthenticateWithCredential instead of signInWithCredential.
  ///
  /// Uses idToken-only authentication to avoid double sign-in prompts.
  Future<void> reauthenticateWithGoogle() async {
    AppLogging.auth('reauthenticateWithGoogle - START');
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('reauthenticateWithGoogle - No current user');
      return;
    }

    // Step 1: Initialize singleton
    final googleSignIn = GoogleSignIn.instance;
    await googleSignIn.initialize();

    // Step 2: Authenticate to get user identity
    final GoogleSignInAccount googleUser;
    try {
      googleUser = await googleSignIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        AppLogging.auth('reauthenticateWithGoogle - CANCELLED by user');
        final l10n = safeL10n();
        throw FirebaseAuthException(
          code: 'reauthentication-cancelled',
          message: l10n.authErrorGoogleReauthCancelled,
        );
      }
      rethrow;
    }
    AppLogging.auth(
      'reauthenticateWithGoogle - Google user obtained: ${googleUser.email}',
    );

    // Step 2b: Verify the selected Google account matches the signed-in user.
    // This MUST happen before reauthenticateWithCredential because Firebase
    // checks MFA before user-mismatch - if the wrong account also has MFA,
    // we'd get second-factor-required instead of user-mismatch, leading to
    // the user completing MFA for the wrong account and corrupting the session.
    final linkedGoogleEmail = user.providerData
        .where((p) => p.providerId == 'google.com')
        .firstOrNull
        ?.email
        ?.toLowerCase();
    final selectedEmail = googleUser.email.toLowerCase();

    if (linkedGoogleEmail != null && linkedGoogleEmail != selectedEmail) {
      AppLogging.auth(
        'reauthenticateWithGoogle - WRONG ACCOUNT: '
        'signed-in=$linkedGoogleEmail, selected=$selectedEmail',
      );
      throw FirebaseAuthException(
        code: 'wrong-account-selected',
        message:
            'You selected $selectedEmail but you are signed in as '
            '$linkedGoogleEmail. Please select the correct account.',
      );
    }

    // Step 3: Get idToken from authentication
    // idToken is sufficient for Firebase - no accessToken needed
    final idToken = googleUser.authentication.idToken;
    if (idToken == null) {
      AppLogging.auth('reauthenticateWithGoogle - No idToken received');
      final l10n = safeL10n();
      throw FirebaseAuthException(
        code: 'missing-id-token',
        message: l10n.authErrorGoogleNoIdToken,
      );
    }

    // Step 4: Create credential with idToken only and re-authenticate
    final credential = GoogleAuthProvider.credential(idToken: idToken);

    try {
      await user.reauthenticateWithCredential(credential);
      AppLogging.auth('reauthenticateWithGoogle - SUCCESS');
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('reauthenticateWithGoogle - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('reauthenticateWithGoogle - ERROR: $e');
      rethrow;
    }
  }

  /// Re-authenticate the current user with Apple
  Future<void> reauthenticateWithApple() async {
    AppLogging.auth('reauthenticateWithApple - START');
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('reauthenticateWithApple - No current user');
      return;
    }

    final rawNonce = _generateNonce();
    final nonce = _sha256ofString(rawNonce);

    try {
      final appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: nonce,
      );
      AppLogging.auth('reauthenticateWithApple - Apple credential obtained');

      final oauthCredential = OAuthProvider('apple.com').credential(
        idToken: appleCredential.identityToken,
        rawNonce: rawNonce,
        accessToken: appleCredential.authorizationCode,
      );

      await user.reauthenticateWithCredential(oauthCredential);
      AppLogging.auth('reauthenticateWithApple - SUCCESS');
    } on SignInWithAppleAuthorizationException catch (e) {
      AppLogging.auth('reauthenticateWithApple - APPLE ERROR: code=${e.code}');
      rethrow;
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('reauthenticateWithApple - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.auth('reauthenticateWithApple - ERROR: $e');
      rethrow;
    }
  }

  /// Re-authenticate the current user with their primary provider
  Future<void> reauthenticate() async {
    AppLogging.auth('reauthenticate - START');
    final user = _auth.currentUser;
    if (user == null) {
      AppLogging.auth('reauthenticate - No current user');
      return;
    }

    final providers = user.providerData.map((info) => info.providerId).toList();
    AppLogging.auth('reauthenticate - User providers: $providers');

    if (providers.contains('google.com')) {
      AppLogging.auth('reauthenticate - Using Google provider');
      await reauthenticateWithGoogle();
    } else if (providers.contains('apple.com')) {
      AppLogging.auth('reauthenticate - Using Apple provider');
      await reauthenticateWithApple();
    } else {
      AppLogging.auth('reauthenticate - No supported provider found');
      final l10n = safeL10n();
      throw FirebaseAuthException(
        code: 'no-supported-provider',
        message: l10n.authErrorNoSupportedProvider,
      );
    }
  }

  /// Delete the current user's account with full cascade.
  ///
  /// 1. Calls `deleteUserData` Cloud Function to purge all server-side data
  ///    (Firestore, Storage, RevenueCat).
  /// 2. Wipes all local SQLite databases.
  /// 3. Clears SharedPreferences and FlutterSecureStorage.
  /// 4. Calls RevenueCat logOut().
  /// 5. Removes FCM token.
  /// 6. Deletes Firebase Auth user (with re-auth if needed).
  ///
  /// Sprint 006 W2.2 - closes R-03 (account deletion cascade).
  Future<void> deleteAccount({
    Future<void> Function()? closeLocalDatabases,
  }) async {
    final user = _auth.currentUser;
    _logUserInfo('deleteAccount - START', user);
    if (user == null) {
      AppLogging.auth('deleteAccount - No current user to delete');
      return;
    }

    // Step 0: Re-authenticate before anything is deleted, so cancelling the
    // sign-in prompt leaves the account and every piece of data untouched.
    // Providers without an in-app re-authentication flow fall back to the
    // requires-recent-login retry at the end.
    final providers = user.providerData.map((info) => info.providerId);
    if (providers.contains('google.com') || providers.contains('apple.com')) {
      await reauthenticate();
    }

    // Step 1: Server-side cascade via Cloud Function.
    // If this fails, we abort - do NOT delete Auth user with orphaned data.
    AppLogging.auth('deleteAccount - Calling deleteUserData CF...');
    try {
      final callable = FirebaseFunctions.instance.httpsCallable(
        'deleteUserData',
        options: HttpsCallableOptions(timeout: const Duration(minutes: 5)),
      );
      final result = await callable.call<dynamic>({});
      final data = result.data as Map<String, dynamic>?;
      AppLogging.auth(
        'deleteAccount - CF complete: docs=${data?['docsDeleted']}, '
        'storage=${data?['storageDeletedCount']}, '
        'rc=${data?['revenueCatDeleted']}, '
        'errors=${(data?['errors'] as List?)?.length ?? 0}',
      );
      // Any server error stops here, before the phone is wiped or the
      // account is deleted, so data never outlives the account unnoticed.
      AccountDeletionIncompleteException.throwIfServerErrors(data);
    } on FirebaseFunctionsException catch (e) {
      AppLogging.auth(
        'deleteAccount - CF failed: code=${e.code}, message=${e.message}',
      );
      rethrow;
    }

    // Step 2: Wipe local SQLite databases.
    // Close all open database handles first to avoid SQLite "vnode unlinked
    // while in use" integrity errors when deleting backing files.
    AppLogging.auth('deleteAccount - Wiping local databases...');
    final filesDeleted = await LocalDataWipeService.wipeAll(
      closeAllDatabases: closeLocalDatabases,
    );
    AppLogging.auth('deleteAccount - Local wipe: $filesDeleted files deleted');

    // Step 3: Clear SharedPreferences.
    AppLogging.auth('deleteAccount - Clearing SharedPreferences...');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (e) {
      AppLogging.auth('deleteAccount - SharedPreferences clear error: $e');
    }

    // Step 4: Clear FlutterSecureStorage.
    AppLogging.auth('deleteAccount - Clearing SecureStorage...');
    try {
      const storage = FlutterSecureStorage(
        aOptions: kSecureStorageAndroidOptions,
      );
      await storage.deleteAll();
    } catch (e) {
      AppLogging.auth('deleteAccount - SecureStorage clear error: $e');
    }

    // Step 5: RevenueCat logOut (best-effort).
    AppLogging.auth('deleteAccount - RevenueCat logOut...');
    try {
      await Purchases.logOut();
    } catch (e) {
      AppLogging.auth('deleteAccount - RevenueCat logOut error: $e');
    }

    // Step 6: Remove FCM token (best-effort).
    AppLogging.auth('deleteAccount - Removing FCM token...');
    try {
      await PushNotificationService().onUserSignOut();
    } catch (e) {
      AppLogging.auth('deleteAccount - FCM cleanup error: $e');
    }

    // Step 7: Delete Firebase Auth user.
    AppLogging.auth('deleteAccount - Deleting Firebase Auth user...');
    try {
      await user.delete();
      AppLogging.auth('deleteAccount - SUCCESS (direct deletion)');
    } on FirebaseAuthException catch (e) {
      AppLogging.auth('deleteAccount - AUTH ERROR: code=${e.code}');
      if (e.code == 'requires-recent-login') {
        AppLogging.auth(
          'deleteAccount - Requires recent login, re-authenticating...',
        );
        await reauthenticate();
        AppLogging.auth(
          'deleteAccount - Re-authenticated, attempting deletion again...',
        );
        await user.delete();
        AppLogging.auth('deleteAccount - SUCCESS (after re-authentication)');
      } else {
        rethrow;
      }
    }
  }

  // ========================================================================
  // Multi-Factor Authentication
  // ========================================================================

  /// Enroll user in SMS-based multi-factor authentication
  /// Returns true if enrollment is successful
  Future<bool> enrollMFA({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String error) onError,
  }) async {
    final user = currentUser;
    if (user == null) {
      AppLogging.mfa('enrollMFA - No user signed in');
      onError('no-current-user');
      return false;
    }

    AppLogging.mfa('enrollMFA - START for phone=$phoneNumber');

    try {
      // Start phone verification session - may require recent auth
      MultiFactorSession session;
      try {
        session = await user.multiFactor.getSession();
      } on FirebaseAuthException catch (e) {
        if (e.code == 'requires-recent-login') {
          AppLogging.mfa(
            'enrollMFA - getSession requires recent login, '
            're-authenticating...',
          );

          try {
            await reauthenticate();
          } on FirebaseAuthMultiFactorException {
            // Re-auth itself needs MFA - propagate to UI
            AppLogging.mfa(
              'enrollMFA - Re-auth requires MFA verification, '
              'propagating to UI',
            );
            rethrow;
          }

          AppLogging.mfa(
            'enrollMFA - Re-authenticated, retrying getSession...',
          );

          final freshUser = currentUser;
          if (freshUser == null) {
            AppLogging.mfa('enrollMFA - No user after re-auth');
            onError('no-current-user');
            return false;
          }

          session = await freshUser.multiFactor.getSession();
          AppLogging.mfa('enrollMFA - getSession succeeded after re-auth');
        } else {
          rethrow;
        }
      }

      await _verifyPhoneForEnrollment(
        phoneNumber: phoneNumber,
        session: session,
        onCodeSent: onCodeSent,
        onError: onError,
        allowReauthRetry: true,
      );

      return true;
    } on FirebaseAuthMultiFactorException {
      // Re-auth required MFA - let the UI layer handle it
      rethrow;
    } on FirebaseAuthException catch (e) {
      AppLogging.mfa('enrollMFA - AUTH ERROR: code=${e.code}');
      onError(e.code);
      return false;
    } catch (e) {
      AppLogging.mfa('enrollMFA - ERROR: $e');
      onError('unknown');
      return false;
    }
  }

  /// Internal: Run verifyPhoneNumber for MFA enrollment, with automatic
  /// re-auth retry when Firebase returns requires-recent-login via the
  /// verificationFailed callback.
  Future<void> _verifyPhoneForEnrollment({
    required String phoneNumber,
    required MultiFactorSession session,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String error) onError,
    required bool allowReauthRetry,
  }) async {
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber,
      multiFactorSession: session,
      verificationCompleted: (PhoneAuthCredential credential) async {
        AppLogging.mfa('enrollMFA - Auto-verification completed');
        try {
          await _enrollWithCredential(credential);
          AppLogging.mfa('enrollMFA - Auto-enrollment SUCCESS');
        } catch (e) {
          AppLogging.mfa('enrollMFA - Auto-enrollment ERROR: $e');
          onError('unknown');
        }
      },
      verificationFailed: (FirebaseAuthException e) async {
        if (e.code == 'requires-recent-login' && allowReauthRetry) {
          AppLogging.mfa(
            'enrollMFA - verificationFailed requires-recent-login, '
            're-authenticating and retrying...',
          );
          try {
            await reauthenticate();
            AppLogging.mfa(
              'enrollMFA - Re-authenticated, getting fresh session...',
            );

            final freshUser = currentUser;
            if (freshUser == null) {
              AppLogging.mfa(
                'enrollMFA - No user after re-auth (verificationFailed path)',
              );
              onError('no-current-user');
              return;
            }

            final freshSession = await freshUser.multiFactor.getSession();
            AppLogging.mfa(
              'enrollMFA - Fresh session obtained, retrying verifyPhoneNumber',
            );

            await _verifyPhoneForEnrollment(
              phoneNumber: phoneNumber,
              session: freshSession,
              onCodeSent: onCodeSent,
              onError: onError,
              allowReauthRetry: false, // prevent infinite retry loop
            );
          } on FirebaseAuthMultiFactorException catch (mfaEx) {
            AppLogging.mfa(
              'enrollMFA - Re-auth requires MFA verification '
              '(verificationFailed path, hints=${mfaEx.resolver.hints.length})',
            );
            // Cannot propagate via throw from async callback - call onError
            // with a special code so the UI knows MFA re-auth is needed.
            onError('second-factor-required');
          } catch (retryErr) {
            AppLogging.mfa(
              'enrollMFA - Re-auth retry failed '
              '(verificationFailed path): $retryErr',
            );
            if (retryErr is FirebaseAuthException) {
              onError(retryErr.code);
            } else {
              onError('unknown');
            }
          }
        } else {
          AppLogging.mfa('enrollMFA - Verification FAILED: ${e.code}');
          onError(e.code);
        }
      },
      codeSent: (String verificationId, int? resendToken) {
        AppLogging.mfa('enrollMFA - Code sent to $phoneNumber');
        onCodeSent(verificationId, resendToken);
      },
      codeAutoRetrievalTimeout: (String verificationId) {
        AppLogging.mfa('enrollMFA - Auto-retrieval timeout');
      },
    );
  }

  /// Complete MFA enrollment with SMS code
  Future<void> completeMFAEnrollment({
    required String verificationId,
    required String smsCode,
    String? displayName,
  }) async {
    AppLogging.mfa('completeMFAEnrollment - START');

    final credential = PhoneAuthProvider.credential(
      verificationId: verificationId,
      smsCode: smsCode,
    );

    await _enrollWithCredential(credential, displayName: displayName);
    AppLogging.mfa('completeMFAEnrollment - SUCCESS');
  }

  /// Internal: Enroll with phone credential
  Future<void> _enrollWithCredential(
    PhoneAuthCredential credential, {
    String? displayName,
  }) async {
    final user = currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'no-current-user',
        message: safeL10n().authErrorNoUserSignedIn,
      );
    }

    final multiFactorAssertion = PhoneMultiFactorGenerator.getAssertion(
      credential,
    );

    await user.multiFactor.enroll(
      multiFactorAssertion,
      displayName: displayName ?? 'Phone',
    );
  }

  /// Unenroll from MFA (remove a second factor)
  Future<void> unenrollMFA(String factorUid) async {
    final user = currentUser;
    if (user == null) {
      AppLogging.mfa('unenrollMFA - No user signed in');
      throw FirebaseAuthException(
        code: 'no-current-user',
        message: safeL10n().authErrorNoUserSignedIn,
      );
    }

    AppLogging.mfa('unenrollMFA - Removing factor $factorUid');

    try {
      await user.multiFactor.unenroll(factorUid: factorUid);

      // Reload user to sync local cache with server-side MFA state
      await user.reload();

      // Force token refresh so subsequent sign-ins reflect the change
      await _auth.currentUser?.getIdToken(true);

      AppLogging.mfa('unenrollMFA - SUCCESS (reloaded + token refreshed)');
    } on FirebaseAuthException catch (e) {
      if (e.code == 'unenroll-failed' || e.code == 'requires-recent-login') {
        AppLogging.mfa(
          'unenrollMFA - Requires recent login (code=${e.code}), '
          're-authenticating...',
        );

        try {
          await reauthenticate();
        } on FirebaseAuthMultiFactorException catch (_) {
          // Re-auth itself requires MFA verification (the account has
          // MFA enabled). Rethrow so the UI layer can show the MFA
          // verification dialog with the resolver, then retry unenroll.
          AppLogging.mfa(
            'unenrollMFA - Re-auth requires MFA verification, '
            'propagating to UI for resolver handling',
          );
          rethrow;
        } on FirebaseAuthException catch (reauthErr) {
          AppLogging.mfa(
            'unenrollMFA - Re-auth failed: code=${reauthErr.code}',
          );

          // user-mismatch is the standard code when the credential belongs
          // to a different user (surfaces when the other account has no MFA).
          if (reauthErr.code == 'user-mismatch') {
            AppLogging.mfa(
              'unenrollMFA - Wrong account selected during re-auth '
              '(code=${reauthErr.code}), throwing wrong-account-selected',
            );
            throw FirebaseAuthException(
              code: 'wrong-account-selected',
              message:
                  'The account you selected does not match the account '
                  'you are signed into. Please try again and select the '
                  'correct account.',
            );
          }

          rethrow;
        }

        AppLogging.mfa('unenrollMFA - Re-authenticated, retrying unenroll...');

        // Retry after fresh authentication
        try {
          // Re-fetch user after re-auth to get a fresh session
          final freshUser = _auth.currentUser;
          if (freshUser == null) {
            AppLogging.mfa('unenrollMFA - No user after re-auth');
            throw FirebaseAuthException(
              code: 'no-current-user',
              message: safeL10n().authErrorSessionLost,
            );
          }

          await freshUser.multiFactor.unenroll(factorUid: factorUid);
          await freshUser.reload();
          await _auth.currentUser?.getIdToken(true);

          AppLogging.mfa('unenrollMFA - SUCCESS (after re-authentication)');
        } on FirebaseAuthException catch (retryErr) {
          AppLogging.mfa('unenrollMFA - Retry failed: code=${retryErr.code}');
          rethrow;
        }
      } else {
        AppLogging.mfa('unenrollMFA - AUTH ERROR: code=${e.code}');
        rethrow;
      }
    } catch (e) {
      AppLogging.mfa('unenrollMFA - ERROR: $e');
      rethrow;
    }
  }

  /// Get list of enrolled MFA factors
  ///
  /// Reloads the user first to ensure we read server-side state,
  /// not stale local cache. [getEnrolledFactors] is a local-only
  /// read - without reload it can return empty after MFA sign-in
  /// or stale data after unenroll.
  Future<List<MultiFactorInfo>> getEnrolledMFAFactors() async {
    final user = currentUser;
    AppLogging.mfa(
      '[getEnrolledMFAFactors] START - user: ${user?.uid ?? "NULL"}',
    );
    if (user == null) {
      AppLogging.mfa('[getEnrolledMFAFactors] No current user, returning []');
      return [];
    }

    try {
      AppLogging.mfa(
        '[getEnrolledMFAFactors] Calling user.reload() with 5s timeout...',
      );
      await user.reload().timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          AppLogging.mfa(
            '[getEnrolledMFAFactors] user.reload() TIMED OUT after 5s '
            '- using cached factors',
          );
        },
      );
      AppLogging.mfa('[getEnrolledMFAFactors] user.reload() completed');
    } catch (e) {
      AppLogging.mfa(
        '[getEnrolledMFAFactors] user.reload() FAILED (using cached): $e',
      );
    }

    // Read from the refreshed user reference
    final refreshedUser = _auth.currentUser;
    if (refreshedUser == null) {
      AppLogging.mfa(
        '[getEnrolledMFAFactors] refreshedUser is NULL after reload, '
        'returning []',
      );
      return [];
    }
    final factors = await refreshedUser.multiFactor.getEnrolledFactors();
    AppLogging.mfa(
      '[getEnrolledMFAFactors] DONE - ${factors.length} factor(s) enrolled: '
      '${factors.map((f) => '${f.factorId}(${f.displayName ?? "unnamed"})').join(', ')}',
    );
    return factors;
  }

  /// Check if user has MFA enabled
  Future<bool> hasMFAEnabled() async {
    final factors = await getEnrolledMFAFactors();
    return factors.isNotEmpty;
  }

  /// Verify MFA during sign-in when challenged
  /// Used when sign-in fails with multi-factor-auth-required error
  Future<UserCredential> verifyMFASignIn({
    required MultiFactorResolver resolver,
    required String smsCode,
  }) async {
    AppLogging.mfa('verifyMFASignIn - START');

    try {
      // Get the phone factor from available hints
      final phoneHint = resolver.hints.whereType<PhoneMultiFactorInfo>().first;

      // Send verification code to the phone using a completer pattern
      String? resolvedVerificationId;

      await _auth.verifyPhoneNumber(
        multiFactorSession: resolver.session,
        multiFactorInfo: phoneHint,
        verificationCompleted: (_) {},
        verificationFailed: (e) {
          AppLogging.mfa('verifyMFASignIn - Verification FAILED: ${e.code}');
        },
        codeSent: (String id, int? resendToken) {
          AppLogging.mfa('verifyMFASignIn - Code sent');
          resolvedVerificationId = id;
        },
        codeAutoRetrievalTimeout: (_) {},
      );

      final verificationId = resolvedVerificationId;
      if (verificationId == null) {
        throw FirebaseAuthException(
          code: 'verification-failed',
          message: safeL10n().authErrorVerificationCodeFailed,
        );
      }

      // Create credential with SMS code
      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      );

      final multiFactorAssertion = PhoneMultiFactorGenerator.getAssertion(
        credential,
      );

      // Complete sign-in with MFA
      final userCredential = await resolver.resolveSignIn(multiFactorAssertion);
      AppLogging.mfa('verifyMFASignIn - SUCCESS');

      return userCredential;
    } on FirebaseAuthException catch (e) {
      AppLogging.mfa('verifyMFASignIn - AUTH ERROR: code=${e.code}');
      rethrow;
    } catch (e) {
      AppLogging.mfa('verifyMFASignIn - ERROR: $e');
      rethrow;
    }
  }
}

/// Provider for the AuthService
final authServiceProvider = Provider<AuthService>((ref) {
  final auth = ref.watch(firebaseAuthProvider);
  return AuthService(auth);
});

/// Provider to get user's display name
final userDisplayNameProvider = Provider<String>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return 'Anonymous';
  return user.displayName ?? user.email?.split('@').first ?? 'Anonymous';
});

/// FutureProvider for enrolled MFA factors
final enrolledMFAFactorsProvider = FutureProvider<List<MultiFactorInfo>>((
  ref,
) async {
  AppLogging.mfa('[enrolledMFAFactorsProvider] Provider triggered');
  final authService = ref.watch(authServiceProvider);
  try {
    final factors = await authService.getEnrolledMFAFactors();
    AppLogging.mfa(
      '[enrolledMFAFactorsProvider] Resolved with ${factors.length} factor(s)',
    );
    return factors;
  } catch (e) {
    AppLogging.mfa('[enrolledMFAFactorsProvider] ERROR: $e');
    rethrow;
  }
});

/// The server could not delete all of the account's data, so the account,
/// the data on this phone and the sign-in were left in place.
class AccountDeletionIncompleteException implements Exception {
  const AccountDeletionIncompleteException(this.serverErrorCount);

  final int serverErrorCount;

  /// Throws when the `deleteUserData` result lists any server errors.
  static void throwIfServerErrors(Map<String, dynamic>? result) {
    final count = (result?['errors'] as List?)?.length ?? 0;
    if (count > 0) throw AccountDeletionIncompleteException(count);
  }

  @override
  String toString() =>
      'AccountDeletionIncompleteException($serverErrorCount server errors)';
}
