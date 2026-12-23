// End-to-end encryption for DMs and group chats: the server only ever has scrambled messages and pictures, and keys it
// can't open.
//
// - You have a key pair (X25519). The private half is kept on the server locked (AES-GCM) with a key made from your
//   password (PBKDF2-SHA256), so any device you sign in on can open it; the server never sees that key. On this device
//   it is kept after signing in, until you sign out.
// - Each conversation has a random key (AES-256-GCM), with a new version whenever its people change. A copy is locked
//   for each member with their public key (a one-time key pair, X25519 and HKDF), so only they can open it.
// - A message is scrambled with the conversation's key, bound to the conversation, so it can't be moved to another.
//
// A forgotten password means a new key pair (the server clears the old one on reset): what was sent before can't be
// opened anymore on that account. A conversation is only encrypted once everyone in it has a key (they have signed in
// on an app version with encryption); until then its messages are sent as before, and the chat says so.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartPbkdf2;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart' show ApiException;
import 'browser_bytes.dart';
import 'device_secrets.dart';
import 'attachment_aes_stub.dart' if (dart.library.ffi) 'attachment_aes_io.dart';

/// What the app shows for a message whose key this device doesn't have.
const unreadableText = '🔒 This message can’t be opened on this device.';

/// Whether a conversation's messages are end-to-end encrypted.
enum ChatSecurity {
  /// Not known yet (the key state hasn't been fetched).
  unknown,

  /// New messages are encrypted.
  encrypted,

  /// Someone in it can't use encryption yet, so messages go unencrypted.
  waitingForOthers,

  /// This device doesn't have your key: enter your password to unlock it.
  locked,
}

class E2ee extends ChangeNotifier {
  E2ee(this._prefs);

  final SharedPreferences? _prefs;

  /// Sends [method] [path] with a JSON body to the server, as the signed-in person (set by Api).
  late Future<Map<String, dynamic>> Function(String method, String path, [Map<String, dynamic>? body]) send;

  static const _iterations = 310000;
  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  SimpleKeyPair? _keyPair;
  String? _publicKey;

  // A response or key derivation can finish after a sign-out, password reset or another unlock.
  // Never publish that result (including to the iOS notification extension) into the next session.
  int _epoch = 0;

  int _beginKeys() {
    _again?.cancel();
    _making.clear();
    _checked.clear();
    _lookedUp.clear();
    return ++_epoch;
  }

  /// Whether this device has your key (you can read and send encrypted messages).
  bool get unlocked => _keyPair != null;

  /// Whether this device needs your password to use encryption (known after [start]): your key was made on another
  /// device, or you were signed in from before encryption and have none yet.
  bool needsPassword = false;

  /// Whether your account has a key pair (on this device or another). Without one nothing can be encrypted for you
  /// yet, so your conversations can still be sent unencrypted while [needsPassword].
  bool accountHasKey = false;

  /// Conversation keys opened so far: 'chatId:version' → key.
  final _chatKeys = <String, SecretKey>{};

  /// What each open channel is: channel id → its conversation's id (DMs and group chats only).
  final _chatOf = <String, String>{};

  /// How each conversation stands, by chat id.
  final security = <String, ChatSecurity>{};

  // ---------- Your key pair ----------

  /// After signing in with [password] (or opening the app signed in, without one): unlocks your key pair, making one
  /// first if your account has none.
  Future<void> start({String? password}) async {
    final epoch = _beginKeys();
    needsPassword = true;
    _asked = false;
    try {
      await _start(password, epoch);
    } catch (error) {
      if (password == null && !_refused(error)) _startAgain(epoch);
      rethrow;
    }
  }

  Timer? _again;
  bool _asked = true; // the server has said which key is yours since [start]

  static bool _refused(Object error) => error is ApiException && !error.temporary;

  /// The server couldn't be asked about your key as the app opened, though this device may well have it: asked again
  /// until it answers, or your messages would stay locked (asking for your password) until the app is opened again.
  void _startAgain(int epoch, [int seconds = 3]) {
    if (epoch != _epoch) return;
    _again = Timer(Duration(seconds: seconds), () async {
      try {
        await _start(null, epoch);
      } catch (error) {
        if (!_refused(error)) _startAgain(epoch, min(60, seconds * 2));
      }
    });
  }

  Future<void> _start(String? password, int epoch) async {
    final asking = send('GET', '/api/me/keys');
    // Opening the app, this device mostly has your key already: the conversations' keys are asked for at the same time.
    final chatKeys = password == null ? (send('GET', '/api/me/chat-keys')..ignore()) : null;
    final stored = (await asking)['key'] as Map<String, dynamic>?;
    if (epoch != _epoch) return;
    _asked = true;
    if (stored == null) {
      _forgetKeyPair();
      if (password != null) await _makeKeyPair(password, epoch);
    } else if (_keyPair == null || _publicKey != stored['publicKey']) {
      if (_keyPair != null) _forgetKeyPair();
      if (password != null) {
        await _unlock(stored, password, epoch);
      } else {
        await _loadSaved(stored['publicKey'] as String, epoch);
      }
    }
    if (epoch != _epoch) return;
    accountHasKey = stored != null || _keyPair != null;
    needsPassword = _keyPair == null;
    if (_keyPair != null) await loadChatKeys(chatKeys);
    if (epoch == _epoch) notifyListeners();
  }

  /// Opens your stored key pair with [password]. False when the password isn't right.
  Future<bool> unlockWith(String password) async {
    final epoch = _beginKeys();
    try {
      return await _unlockWith(password, epoch);
    } finally {
      // Offline still, or the wrong password: the key on this device is still to be tried.
      if (!_asked && _keyPair == null) _startAgain(epoch);
    }
  }

  Future<bool> _unlockWith(String password, int epoch) async {
    final stored = (await send('GET', '/api/me/keys'))['key'] as Map<String, dynamic>?;
    if (epoch != _epoch) return false;
    if (stored == null) {
      await _makeKeyPair(password, epoch);
    } else if (!await _unlock(stored, password, epoch)) {
      return false;
    }
    if (epoch != _epoch) return false;
    needsPassword = false;
    accountHasKey = true;
    security.clear();
    await loadChatKeys();
    if (epoch != _epoch) return false;
    notifyListeners();
    return true;
  }

  Future<void> _makeKeyPair(String password, int epoch) async {
    final pair = await _x25519.newKeyPair();
    final private = Uint8List.fromList(await pair.extractPrivateKeyBytes());
    final public = base64.encode((await pair.extractPublicKey()).bytes);
    final salt = SecretKeyData.random(length: 16).bytes;
    final lock = await _passwordKey(password, salt, _iterations);
    final locked = await _aes.encrypt(private, secretKey: lock);
    if (epoch != _epoch) return;
    await send('PUT', '/api/me/keys', {
      'publicKey': public,
      'privateKey': base64.encode(locked.concatenation()),
      'salt': base64.encode(salt),
      'iterations': _iterations,
    });
    await _keep(private, public, epoch);
  }

  Future<bool> _unlock(Map<String, dynamic> stored, String password, int epoch) async {
    try {
      final lock = await _passwordKey(
        password,
        base64.decode(stored['salt'] as String),
        (stored['iterations'] as num).toInt(),
      );
      final private = await _aes.decrypt(
        SecretBox.fromConcatenation(base64.decode(stored['privateKey'] as String), nonceLength: 12, macLength: 16),
        secretKey: lock,
      );
      return await _keep(Uint8List.fromList(private), stored['publicKey'] as String, epoch);
    } on SecretBoxAuthenticationError {
      return false;
    }
  }

  static Future<SecretKey> _passwordKey(String password, List<int> salt, int iterations) async {
    if (!kIsWeb) {
      final result = await compute(_derivePasswordKey, (password, salt, iterations));
      return SecretKey(result);
    }
    return Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256)
        .deriveKeyFromPassword(password: password, nonce: salt);
  }

  /// In the apps, keep PBKDF2 off the UI thread. The worker doesn't need pauses for rendering frames.
  static Future<List<int>> _derivePasswordKey((String, List<int>, int) input) async {
    final (password, salt, iterations) = input;
    final key = await DartPbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256, pauseFrequency: 0)
        .deriveKeyFromPassword(password: password, nonce: salt);
    return key.extractBytes();
  }

  Future<bool> _keep(Uint8List private, String public, int epoch, {bool persist = true}) async {
    if (private.length != 32 || epoch != _epoch) return false;
    final pair = await _x25519.newKeyPairFromSeed(private);
    final derived = base64.encode((await pair.extractPublicKey()).bytes);
    if (derived != public || epoch != _epoch) return false;
    _keyPair = pair;
    _publicKey = public;
    if (persist && _prefs != null) {
      await DeviceSecrets.save('e2ee.key', jsonEncode({'private': base64.encode(private), 'public': public}));
    }
    return epoch == _epoch;
  }

  Future<void> _loadSaved(String public, int epoch) async {
    if (_prefs == null) return;
    final saved = await DeviceSecrets.read('e2ee.key');
    if (saved == null || epoch != _epoch) return;
    try {
      final json = jsonDecode(saved) as Map<String, dynamic>;
      if (json['public'] == public &&
          await _keep(base64.decode(json['private'] as String), public, epoch, persist: false)) {
        return;
      }
    } catch (_) {
      // A damaged record must never unlock a different account.
    }
    if (epoch == _epoch) _forgetKeyPair();
  }

  void _forgetKeyPair() {
    _keyPair = null;
    _publicKey = null;
    _chatKeys.clear();
    _opened.clear();
    if (_prefs != null) unawaited(DeviceSecrets.save('e2ee.key', null));
  }

  /// Signing out: nothing of your keys stays on this device.
  void forget() {
    _beginKeys();
    _forgetKeyPair();
    _asked = true;
    needsPassword = false;
    accountHasKey = false;
    security.clear();
    _chatOf.clear();
    notifyListeners();
  }

  // ---------- Conversation keys ----------

  /// Opens the keys of all your conversations at once ([asked]: the server's answer, if it's already on its way).
  Future<void> loadChatKeys([Future<Map<String, dynamic>>? asked]) async {
    if (_keyPair == null) return;
    final epoch = _epoch;
    final json = await (asked ?? send('GET', '/api/me/chat-keys'));
    final keys = json['keys'] as List? ?? const [];
    if (epoch != _epoch || await _openInWorker(keys)) return;
    for (final k in keys) {
      if (epoch != _epoch) return;
      await _open(k['chatId'] as String, (k['version'] as num).toInt(), k['key'] as String);
    }
  }

  /// In the apps, opens many [keys] off the UI thread: each takes about a millisecond on a PC and more on a phone, and
  /// all of them together, just as the first screens draw, held up their frames. False when it's left to do here: on
  /// the website, for a few keys, or if there was no worker to be had.
  Future<bool> _openInWorker(List<dynamic> keys) async {
    final pair = _keyPair;
    final public = _publicKey;
    if (kIsWeb || pair == null || public == null) return false;
    final locked = {
      for (final k in keys) '${k['chatId']}:${(k['version'] as num).toInt()}': k['key'] as String,
    }..removeWhere((name, _) => _chatKeys.containsKey(name));
    // For a handful, starting the worker costs as much as opening them.
    if (locked.length < 5) return false;
    final epoch = _epoch;
    final List<List<int>?> opened;
    try {
      final private = Uint8List.fromList(await pair.extractPrivateKeyBytes());
      opened = await compute(_unwrapAll, (private, base64.decode(public), locked.values.toList()));
    } catch (_) {
      return false;
    }
    // Signed out, or unlocked again, meanwhile: these aren't this sign-in's keys.
    if (epoch != _epoch || !identical(pair, _keyPair)) return true;
    for (final (i, name) in locked.keys.indexed) {
      final key = opened[i];
      if (key != null) _chatKeys[name] ??= SecretKey(key);
    }
    return true;
  }

  static Future<List<List<int>?>> _unwrapAll((List<int>, List<int>, List<String>) job) async {
    final (private, public, locked) = job;
    final pair = SimpleKeyPairData(
      private,
      publicKey: SimplePublicKey(public, type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    final keys = <List<int>?>[];
    for (final key in locked) {
      try {
        keys.add(await _unwrap(pair, public, key));
      } catch (_) {
        keys.add(null); // as in [_open]
      }
    }
    return keys;
  }

  Future<void> _open(String chatId, int version, String locked) async {
    final pair = _keyPair;
    final public = _publicKey;
    if (pair == null || public == null || _chatKeys.containsKey('$chatId:$version')) return;
    try {
      final key = await _unwrap(pair, base64.decode(public), locked);
      if (pair == _keyPair) _chatKeys['$chatId:$version'] = SecretKey(key);
    } catch (_) {
      // Locked for an older key pair of yours (before a password reset): it can't be opened.
    }
  }

  static Future<List<int>> _unwrap(SimpleKeyPair pair, List<int> public, String locked) async {
    final bytes = base64.decode(locked);
    final oneTime = SimplePublicKey(bytes.sublist(0, 32), type: KeyPairType.x25519);
    final shared = await _x25519.sharedSecretKey(keyPair: pair, remotePublicKey: oneTime);
    final lock = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: [...oneTime.bytes, ...public],
      info: utf8.encode('destinova chat key'),
    );
    return _aes.decrypt(
      SecretBox.fromConcatenation(bytes.sublist(32), nonceLength: 12, macLength: 16),
      secretKey: lock,
    );
  }

  static Future<String> _lockFor(List<int> key, String publicKey) async {
    final oneTime = await _x25519.newKeyPair();
    final oneTimePublic = (await oneTime.extractPublicKey()).bytes;
    final recipient = base64.decode(publicKey);
    final shared = await _x25519.sharedSecretKey(
      keyPair: oneTime,
      remotePublicKey: SimplePublicKey(recipient, type: KeyPairType.x25519),
    );
    final lock = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: [...oneTimePublic, ...recipient],
      info: utf8.encode('destinova chat key'),
    );
    final box = await _aes.encrypt(key, secretKey: lock);
    return base64.encode([...oneTimePublic, ...box.concatenation()]);
  }

  final _making = <String, Future<(SecretKey, int)?>>{};

  /// The key to send with in a conversation, and its version: made (or made anew) when needed. Null when it can't be
  /// encrypted (someone in it has no key yet, or this device is locked).
  Future<(SecretKey, int)?> keyToSend(String chatId) {
    final epoch = _epoch;
    return _making[chatId] ??= _keyToSend(chatId, epoch).whenComplete(() {
      if (epoch == _epoch) _making.remove(chatId);
    });
  }

  Future<(SecretKey, int)?> _keyToSend(String chatId, int epoch) async {
    for (var attempt = 0; attempt < 3 && epoch == _epoch; attempt++) {
      var state = await send('GET', '/api/dms/$chatId/keys');
      final result = await _useState(chatId, state, epoch);
      if (epoch != _epoch) return null;
      if (result != null || security[chatId] != ChatSecurity.encrypted) return result;
      // The current key is stale (people changed), or not there yet: make a new version for everyone in it now.
      final members = [for (final m in state['members'] as List) m as Map<String, dynamic>];
      final key = SecretKeyData.random(length: 32);
      try {
        final body = {
          'version': (state['version'] as num).toInt() + 1,
          'keys': [
            for (final m in members)
              {
                'userId': m['id'],
                'publicKey': m['publicKey'],
                'key': await _lockFor(key.bytes, m['publicKey'] as String),
              },
          ],
        };
        if (epoch != _epoch) return null;
        state = await send('POST', '/api/dms/$chatId/keys', body);
      } catch (_) {
        continue; // someone else made one at the same moment, or the people changed: look again
      }
      final made = await _useState(chatId, state, epoch);
      if (made != null) return made;
    }
    return null;
  }

  /// Takes in a conversation's key state; gives the current key when it can be sent with as it is.
  Future<(SecretKey, int)?> _useState(String chatId, Map<String, dynamic> state, int epoch) async {
    for (final k in state['keys'] as List? ?? const []) {
      if (epoch != _epoch) return null;
      await _open(chatId, (k['version'] as num).toInt(), k['key'] as String);
    }
    if (epoch != _epoch) return null;
    final before = security[chatId];
    final everyone = (state['members'] as List).every((m) => m['publicKey'] != null);
    // A failed local key load must never turn an encrypted message into a plaintext one.
    if (_keyPair == null && everyone) {
      accountHasKey = true;
      needsPassword = true;
    }
    security[chatId] = _keyPair == null
        ? (needsPassword ? ChatSecurity.locked : ChatSecurity.waitingForOthers)
        : everyone
        ? ChatSecurity.encrypted
        : ChatSecurity.waitingForOthers;
    if (security[chatId] != before) notifyListeners();
    final version = (state['version'] as num).toInt();
    if (security[chatId] != ChatSecurity.encrypted || state['stale'] == true || version == 0) return null;
    final key = _chatKeys['$chatId:$version'];
    return key == null ? null : (key, version);
  }

  final _checked = <String, DateTime>{};

  /// Looks up how a conversation stands (for the lock in its header), at most every half a minute until it's
  /// encrypted (someone in it may have updated since).
  Future<void> check(String chatId) async {
    if (security[chatId] == ChatSecurity.encrypted) return;
    final last = _checked[chatId];
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 30)) return;
    _checked[chatId] = DateTime.now();
    final epoch = _epoch;
    try {
      await _useState(chatId, await send('GET', '/api/dms/$chatId/keys'), epoch);
    } catch (_) {}
  }

  // ---------- Messages and pictures ----------

  static List<int> _bound(String chatId) => utf8.encode('destinova:$chatId');

  Future<String> encryptText(String chatId, (SecretKey, int) key, String text) async {
    final box = await _aes.encrypt(utf8.encode(text), secretKey: key.$1, aad: _bound(chatId));
    return base64.encode(box.concatenation());
  }

  // APNs accepts 4096 bytes including sender details, the wrapped key and JSON.
  // Never truncate ciphertext. Seal a short, Unicode-safe preview separately.
  Future<Map<String, dynamic>> encryptMessage(String chatId, (SecretKey, int) key, String text) async {
    final cipher = await encryptText(chatId, key, text);
    return {
      'cipher': cipher,
      'enc': key.$2,
      if (cipher.length > 2400)
        'previewCipher': await encryptText(chatId, key, '${String.fromCharCodes(text.runes.take(300))}…'),
    };
  }

  Future<String?> decryptText(String chatId, int version, String cipher) async {
    // The same messages come back on every refresh (each DM's last one every few seconds): opened once and kept, as
    // opening them again each time (in Dart, on the screen's own thread) made phones stutter.
    final cacheKey = '$chatId:$version:$cipher';
    final known = _opened.remove(cacheKey);
    if (known != null) return _opened[cacheKey] = known;
    final epoch = _epoch;
    final text = await _decryptText(chatId, version, cipher);
    if (epoch != _epoch) return null;
    if (text != null) {
      _opened[cacheKey] = text;
      if (_opened.length > 2000) _opened.remove(_opened.keys.first);
    }
    return text;
  }

  // Opened words by chat, key version and the scrambled words, most recently used last.
  final _opened = <String, String>{};

  Future<String?> _decryptText(String chatId, int version, String cipher) async {
    final List<int> raw;
    try {
      raw = base64.decode(cipher);
    } on FormatException {
      return null; // not valid base64 (the server only checks its letters): unreadable, not a page that can't load
    }
    final bytes = await _decrypt(chatId, version, raw);
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  Future<Uint8List> encryptBytes(String chatId, (SecretKey, int) key, Uint8List bytes) async {
    if (_offThread(bytes.length)) {
      final secret = Uint8List.fromList(await key.$1.extractBytes());
      final aad = Uint8List.fromList(_bound(chatId));
      final native = await _native('seal', secret, aad, bytes);
      if (native != null) return native;
      return compute(_sealInBackground, (secret, aad, bytes));
    }
    if (kIsWeb && bytes.length > _bigBytes) {
      final packet = await sealInBrowser(await key.$1.extractBytes(), _bound(chatId), _aes.newNonce(), bytes);
      if (packet != null) return packet;
    }
    final box = await _aes.encrypt(bytes, secretKey: key.$1, aad: _bound(chatId));
    return box.concatenation();
  }

  /// What [encryptBytes] gives, from the file [from] into the file [to]: neither is held whole in the app's own memory.
  /// False when it can't be done here, with nothing left at [to].
  Future<bool> encryptFile(String chatId, (SecretKey, int) key, String from, String to) async {
    final secret = Uint8List.fromList(await key.$1.extractBytes());
    return await _file(secret, Uint8List.fromList(_bound(chatId)), from, to, seal: true) ?? false;
  }

  /// True when [to] was written, false when [from] can't be opened with this key; null when neither could be done.
  static Future<bool?> _file(Uint8List key, Uint8List aad, String from, String to, {required bool seal}) async {
    try {
      if (_nativeAes) {
        return await _aesChannel.invokeMethod<bool>(
          seal ? 'sealFile' : 'openFile',
          {'key': key, 'aad': aad, 'from': from, 'to': to},
        );
      }
      return await compute(attachmentAesFile, (key, aad, from, to, seal));
    } catch (_) {
      return null; // a full disk, or a phone without the memory for it
    }
  }

  /// Keep large attachments off the UI thread. iOS uses CryptoKit, Windows
  /// and Android ARM64 use RustCrypto on the worker, and Dart remains the
  /// fallback. Browsers already have Web Crypto.
  static bool _offThread(int length) => !kIsWeb && length > _bigBytes;
  static const _bigBytes = 64 * 1024;

  /// Opens [bytes] (nonce, scrambled bytes, tag) with [key] in the background (see [_offThread]); null if it can't.
  static Future<List<int>?> _openOffThread(SecretKey key, List<int> aad, List<int> bytes) async {
    final secret = Uint8List.fromList(await key.extractBytes());
    final box = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (_nativeAes) {
      try {
        return await _aesChannel.invokeMethod<Uint8List>('open', {
          'key': secret,
          'aad': Uint8List.fromList(aad),
          'data': box,
        }); // null: it can't be opened, as with Dart's
      } on MissingPluginException {
        _nativeAes = false;
      } on PlatformException {
        _nativeAes = false;
      }
    }
    return compute(_openInBackground, (secret, aad, box));
  }

  /// The iPhone's own AES (CryptoKit, in AppDelegate.swift): many times faster than Dart's, so a picture or video
  /// costs the phone almost nothing. If unavailable, use the background worker.
  static const _aesChannel = MethodChannel('destinova/aes');
  static bool _nativeAes = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// [bytes] sealed natively; null where that isn't there (then Dart does it).
  static Future<Uint8List?> _native(String method, Uint8List key, Uint8List aad, Uint8List bytes) async {
    if (!_nativeAes) return null;
    try {
      return await _aesChannel.invokeMethod<Uint8List>(method, {'key': key, 'aad': aad, 'data': bytes});
    } on MissingPluginException {
      _nativeAes = false;
    } on PlatformException {
      _nativeAes = false;
    }
    return null;
  }

  static Future<Uint8List> _sealInBackground((Uint8List, List<int>, Uint8List) job) async {
    final (secret, aad, bytes) = job;
    final aes = AesGcm.with256bits();
    final (handled, packet) = attachmentAes(secret, aad, bytes, nonce: aes.newNonce());
    if (handled) return packet!;
    final box = await aes.encrypt(bytes, secretKey: SecretKey(secret), aad: aad);
    return box.concatenation();
  }

  static Future<Uint8List?> _openInBackground((Uint8List, List<int>, Uint8List) job) async {
    final (secret, aad, box) = job;
    try {
      final (handled, result) = attachmentAes(secret, aad, box);
      if (handled) return result; // Authentication failure is final.
      // The worker owns this packet for the entire operation.
      final plain = await AesGcm.with256bits().decrypt(
        SecretBox.fromConcatenation(box, nonceLength: 12, macLength: 16, copy: false),
        secretKey: SecretKey(secret),
        aad: aad,
      );
      return plain is Uint8List ? plain : Uint8List.fromList(plain);
    } catch (_) {
      return null;
    }
  }

  final _lookedUp = <String, DateTime>{};

  /// The key of [version] of a conversation, when this device has it or can get it.
  Future<SecretKey?> _keyOf(String chatId, int version) async {
    var key = _chatKeys['$chatId:$version'];
    final last = _lookedUp['$chatId:$version'];
    // A version made since the keys were loaded. Looked up at most every half a minute: one that can't be opened
    // (locked for a key pair from before a password reset) would otherwise cost a request per message on every refresh.
    if (key == null && _keyPair != null && (last == null || DateTime.now().difference(last) > const Duration(seconds: 30))) {
      _lookedUp['$chatId:$version'] = DateTime.now();
      final epoch = _epoch;
      try {
        await _useState(chatId, await send('GET', '/api/dms/$chatId/keys'), epoch);
      } catch (_) {}
      if (epoch != _epoch) return null;
      key = _chatKeys['$chatId:$version'];
    }
    return key;
  }

  Future<List<int>?> _decrypt(String chatId, int version, List<int> bytes) async {
    final key = await _keyOf(chatId, version);
    if (key == null || bytes.length < 28) return null;
    if (_offThread(bytes.length)) return _openOffThread(key, _bound(chatId), bytes);
    if (kIsWeb && bytes is Uint8List && bytes.length > _bigBytes) {
      final opened = await openInBrowser(await key.extractBytes(), _bound(chatId), bytes);
      if (opened.done) return opened.bytes;
    }
    try {
      return await _aes.decrypt(
        SecretBox.fromConcatenation(bytes, nonceLength: 12, macLength: 16),
        secretKey: key,
        aad: _bound(chatId),
      );
    } catch (_) {
      return null;
    }
  }

  /// An encrypted picture's bytes as downloaded, opened (null when they can't be).
  Future<Uint8List?> openPicture(String chatId, int version, Uint8List bytes) async {
    final epoch = _epoch;
    final opened = await _decrypt(chatId, version, bytes);
    if (epoch != _epoch || opened == null) return null;
    return opened is Uint8List ? opened : Uint8List.fromList(opened);
  }

  /// What [openPicture] gives, from the file [from] into the file [to], which is only written once its check has passed.
  /// False when it can't be opened; null when it couldn't be done with files, with nothing left at [to]. [stop] ends the
  /// wait for a key that has to come from the server: signing out takes the files away only once this is done.
  Future<bool?> openFile(String chatId, int version, String from, String to, Future<void> stop) async {
    final epoch = _epoch;
    final key = await Future.any([_keyOf(chatId, version), stop.then((_) => null)]);
    if (key == null || epoch != _epoch) return false;
    final secret = Uint8List.fromList(await key.extractBytes());
    return _file(secret, Uint8List.fromList(_bound(chatId)), from, to, seal: false);
  }

  /// The conversation a channel belongs to, when it's a DM or group chat (learned from its pages and the DM list).
  String? chatOf(String channelId) => _chatOf[channelId];
  void remember(String channelId, String chatId) => _chatOf[channelId] = chatId;

  /// Opens the encrypted messages in a page (or one message, or a DM list entry's last message) as it came from the
  /// server, in place: their `text` becomes the words. Pictures are noted, to be opened when they're downloaded.
  Future<void> openMessages(String chatId, List<dynamic> messages) async {
    for (final m in messages) {
      if (m is Map<String, dynamic>) await openMessage(chatId, m);
    }
  }

  Future<void> openMessage(String chatId, Map<String, dynamic> m) async {
    final cipher = m.remove('cipher');
    final enc = (m['enc'] as num?)?.toInt();
    if (cipher is String && enc != null) {
      m['text'] = await decryptText(chatId, enc, cipher) ?? unreadableText;
      if (m['text'] == '' && m['hasPicture'] == true) m['text'] = '📷 Photo';
      if (m['text'] == '' && m['hasVideo'] == true) m['text'] = '🎬 Video';
      // A file or voice message sent without words: the words after the mark are for apps from before them.
      if ((m['text'] as String).startsWith(fallbackMark)) m['text'] = '';
      if (m['text'] == '' && m['hasFile'] == true) m['text'] = '📎 File';
      if (m['text'] == '' && m['hasVoice'] == true) m['text'] = '🎤 Voice message';
    }
    final reply = m['replyTo'];
    if (reply is Map<String, dynamic>) await openMessage(chatId, reply);
    final album = m['more'];
    for (final attached in [
      m['picture'],
      m['video'],
      m['file'],
      m['voice'],
      if (album is List)
        for (final part in album.whereType<Map<String, dynamic>>()) ...[part['picture'], part['video']],
    ]) {
      if (attached is Map<String, dynamic>) attached['chat'] = chatId;
    }
    // A file's name and a voice message's loudness bars are scrambled like the words.
    final file = m['file'];
    final fileEnc = file is Map<String, dynamic> ? (file['enc'] as num?)?.toInt() : null;
    if (file is Map<String, dynamic> && fileEnc != null && file['name'] is String) {
      file['name'] = await decryptText(chatId, fileEnc, file['name'] as String) ?? 'file';
    }
    final voice = m['voice'];
    final voiceEnc = voice is Map<String, dynamic> ? (voice['enc'] as num?)?.toInt() : null;
    if (voice is Map<String, dynamic> && voiceEnc != null && voice['wave'] is String) {
      voice['wave'] = await decryptText(chatId, voiceEnc, voice['wave'] as String) ?? '';
    }
  }

  /// Starts the words of an encrypted file or voice message sent without any: what follows is only for apps from
  /// before them, and newer apps leave it out (an invisible character, so older apps show the words as they are).
  static const fallbackMark = '\u2063';
}
