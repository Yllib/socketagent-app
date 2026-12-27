import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart'
    show
        AuthorizationRequestDetails,
        ClientAuthorizationTokensForScopesParameters,
        GoogleSignInPlatform;

import '../config/google_auth_config.dart';
import 'google_auth_browser_stub.dart'
    if (dart.library.js_interop) 'google_auth_browser.dart';
export 'google_auth_browser_stub.dart'
    if (dart.library.js_interop) 'google_auth_browser.dart'
    show BrowserGoogleAuth;
import 'google_auth_desktop.dart';
import 'secure_storage_service.dart';
import 'package:app/platform/app_platform.dart';

/// A signed-in Google user. [accessToken] returns a bearer token for the
/// Drive app data scope, refreshing behind the scenes when it has expired.
class GoogleSession {
  const GoogleSession({required this.email, required this.accessToken});

  final String email;
  final Future<String> Function() accessToken;
}

/// The build has no OAuth client IDs for this platform.
class GoogleAuthNotConfigured implements Exception {
  const GoogleAuthNotConfigured();

  @override
  String toString() => 'Google sign-in isn\'t set up in this build';
}

/// The user closed the sign-in without finishing it.
class GoogleAuthCanceled implements Exception {
  const GoogleAuthCanceled();

  @override
  String toString() => 'Sign-in was cancelled';
}

/// Google sign-in, one implementation per platform. Android goes through
/// the google_sign_in plugin, Windows through [DesktopGoogleAuth] and the
/// web through [BrowserGoogleAuth].
abstract class GoogleAuth {
  bool get isConfigured;

  /// The session of [email] from an earlier sign-in, without showing
  /// anything. Null when the user has to sign in again.
  Future<GoogleSession?> restore(String email);

  /// Shows the Google sign-in and asks for the Drive app data scope.
  Future<GoogleSession> signIn();

  Future<void> signOut();

  static GoogleAuth forPlatform(SecureStorageService storage) =>
      AppPlatform.isWeb
      ? BrowserGoogleAuth()
      : AppPlatform.isAndroid
      ? GoogleSignInAuth()
      // iOS has no OAuth client yet. An empty ID makes the Account screen
      // say sign-in isn't set up, and restore and sign-in never start.
      : AppPlatform.isIOS
      ? DesktopGoogleAuth(storage: storage, clientId: '')
      : DesktopGoogleAuth(storage: storage);
}

/// Android: Credential Manager sign-in and the plugin's authorization
/// client for the Drive scope. The plugin keeps the tokens.
class GoogleSignInAuth implements GoogleAuth {
  static const _scopes = [GoogleAuthConfig.driveScope];

  Future<void>? _initialized;

  @override
  bool get isConfigured => GoogleAuthConfig.androidServerClientId.isNotEmpty;

  Future<void> _init() => _initialized ??= GoogleSignIn.instance.initialize(
    serverClientId: GoogleAuthConfig.androidServerClientId,
  );

  @override
  Future<GoogleSession?> restore(String email) async {
    if (!isConfigured) return null;
    await _init();
    try {
      if (await _silentToken(email) == null) return null;
    } on GoogleSignInException catch (error) {
      // No connection, for one. The sign-in itself still stands, and each use
      // asks for the token again.
      debugPrint('[Google] No token yet: ${error.code.name}');
    }
    return _session(email);
  }

  /// Asks Google for a token for [email] and never shows anything. Null when
  /// that account no longer allows it. The plugin's own
  /// `attemptLightweightAuthentication` puts a sign-in sheet over the app.
  Future<String?> _silentToken(String email) async {
    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: _scopes,
              userId: null,
              email: email,
              promptIfUnauthorized: false,
            ),
          ),
        );
    return tokens?.accessToken;
  }

  @override
  Future<GoogleSession> signIn() async {
    if (!isConfigured) throw const GoogleAuthNotConfigured();
    await _init();
    final GoogleSignInAccount user;
    try {
      user = await GoogleSignIn.instance.authenticate(scopeHint: _scopes);
      await user.authorizationClient.authorizeScopes(_scopes);
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        throw const GoogleAuthCanceled();
      }
      throw StateError(
        'Google sign-in failed: ${error.description ?? error.code.name}',
      );
    }
    return _session(user.email);
  }

  GoogleSession _session(String email) => GoogleSession(
    email: email,
    accessToken: () async =>
        await _silentToken(email) ??
        (throw StateError('Google sign-in expired. Sign in again.')),
  );

  @override
  Future<void> signOut() => GoogleSignIn.instance.signOut();
}
