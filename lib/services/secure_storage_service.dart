import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../platform/browser_session.dart';

/// Wrapper around flutter_secure_storage for managing sensitive credentials.
/// Uses Android Keystore (hardware-backed when available) for encryption.
class SecureStorageService {
  static final _storage = FlutterSecureStorage(
    aOptions: const AndroidOptions(
      // Use Android Keystore for key storage
      resetOnError: true,
    ),
    // Ad-hoc signing lacks the entitlement for the data protection keychain (-34018).
    mOptions: const MacOsOptions(usesDataProtectionKeychain: false),
    // A browser told not to remember keeps keys for this tab session only.
    webOptions: WebOptions(useSessionStorage: !BrowserSession.remember),
  );

  /// Whether a plugin upgrade left stored data unreadable (Android only).
  /// v11 can't read data from apps before v1.0.98 (plugin v9 and earlier),
  /// and resetOnError then deletes it. Call before the first read; it never
  /// changes storage itself.
  Future<bool> lostDataInUpgrade() async {
    try {
      return (await _storage.checkUpgradeStatus()).hasDataLoss;
    } catch (_) {
      return false;
    }
  }

  // ────────── Queued secrets ──────────

  /// A secret value waiting in the outbox for its computer. Kept here, never
  /// in the outbox files, and deleted once the computer has saved it.
  Future<String?> getOutgoingSecret(String key) =>
      _storage.read(key: 'outgoing_secret:$key');
  Future<void> setOutgoingSecret(String key, String value) =>
      _storage.write(key: 'outgoing_secret:$key', value: value);
  Future<void> deleteOutgoingSecret(String key) =>
      _storage.delete(key: 'outgoing_secret:$key');

  /// The transfer secret of a session transfer job, kept for the job's life
  /// so a retry after an app restart sends both computers the same one.
  Future<String?> getTransferSecret(String jobId) =>
      _storage.read(key: 'transfer_secret:$jobId');
  Future<void> setTransferSecret(String jobId, String value) =>
      _storage.write(key: 'transfer_secret:$jobId', value: value);
  Future<void> deleteTransferSecret(String jobId) =>
      _storage.delete(key: 'transfer_secret:$jobId');

  // ────────── Credentials ──────────

  /// Auth token for direct server connections
  Future<String?> getAuthToken() => _storage.read(key: 'auth_token');
  Future<void> setAuthToken(String value) =>
      _storage.write(key: 'auth_token', value: value);
  Future<void> deleteAuthToken() => _storage.delete(key: 'auth_token');

  /// Subscriber token for relay access
  Future<String?> getSubscriberToken() =>
      _storage.read(key: 'subscriber_token');
  Future<void> setSubscriberToken(String value) =>
      _storage.write(key: 'subscriber_token', value: value);
  Future<void> deleteSubscriberToken() =>
      _storage.delete(key: 'subscriber_token');

  /// Subscriber email
  Future<String?> getSubscriberEmail() =>
      _storage.read(key: 'subscriber_email');
  Future<void> setSubscriberEmail(String value) =>
      _storage.write(key: 'subscriber_email', value: value);
  Future<void> deleteSubscriberEmail() =>
      _storage.delete(key: 'subscriber_email');

  /// Server configurations (JSON string containing all server configs with their tokens)
  Future<String?> getServerConfigs() => _storage.read(key: 'server_configs');
  Future<void> setServerConfigs(String json) =>
      _storage.write(key: 'server_configs', value: json);

  /// Project board secrets: a JSON object of project ID to secret.
  Future<String?> getBoardSecrets() => _storage.read(key: 'board_secrets');
  Future<void> setBoardSecrets(String json) =>
      _storage.write(key: 'board_secrets', value: json);

  /// User-provided ElevenLabs key for on-device BYOK TTS requests.
  Future<String?> getElevenLabsApiKey() =>
      _storage.read(key: 'elevenlabs_api_key');
  Future<void> setElevenLabsApiKey(String value) =>
      _storage.write(key: 'elevenlabs_api_key', value: value);
  Future<void> deleteElevenLabsApiKey() =>
      _storage.delete(key: 'elevenlabs_api_key');

  // ────────── Account ──────────

  /// The account's master key, last vault and version as one JSON record.
  Future<String?> getAccountRecord() => _storage.read(key: 'account_record');
  Future<void> setAccountRecord(String json) =>
      _storage.write(key: 'account_record', value: json);
  Future<void> deleteAccountRecord() => _storage.delete(key: 'account_record');

  /// The desktop Google session: refresh token and email as one JSON record.
  /// Android keeps its session inside the google_sign_in plugin instead.
  Future<String?> getGoogleSession() => _storage.read(key: 'google_session');
  Future<void> setGoogleSession(String json) =>
      _storage.write(key: 'google_session', value: json);
  Future<void> deleteGoogleSession() => _storage.delete(key: 'google_session');

  // ────────── NaCl Keys (E2E Encryption) ──────────

  /// NaCl secret key (base64) for relay E2E encryption
  /// Web only: this browser's id in the account's browser list.
  Future<String?> getBrowserId() => _storage.read(key: 'browser_id');
  Future<void> setBrowserId(String value) =>
      _storage.write(key: 'browser_id', value: value);

  Future<String?> getRelaySecretKey() => _storage.read(key: 'relay_secret_key');
  Future<void> setRelaySecretKey(String value) =>
      _storage.write(key: 'relay_secret_key', value: value);
  Future<void> deleteRelaySecretKey() =>
      _storage.delete(key: 'relay_secret_key');

  /// NaCl public key (base64)
  Future<String?> getRelayPublicKey() => _storage.read(key: 'relay_public_key');
  Future<void> setRelayPublicKey(String value) =>
      _storage.write(key: 'relay_public_key', value: value);
  Future<void> deleteRelayPublicKey() =>
      _storage.delete(key: 'relay_public_key');

  // ────────── Migration Helpers ──────────

  /// Check if we've migrated from SharedPreferences to SecureStorage
  Future<bool> isMigrated() async {
    final flag = await _storage.read(key: '_migration_complete');
    return flag == 'true';
  }

  /// Mark migration as complete
  Future<void> markMigrationComplete() =>
      _storage.write(key: '_migration_complete', value: 'true');

  /// Clear all secure storage (for testing or signout)
  Future<void> clearAll() => _storage.deleteAll();
}
