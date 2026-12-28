import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Device-bound E2EE for Nali conversations.
/// X25519 + HKDF-SHA256 wraps per-conversation epoch keys; AES-256-GCM
/// encrypts message payloads. Private device keys never leave secure storage.
class SocialE2eeService {
  SocialE2eeService._();
  static final instance = SocialE2eeService._();

  final _db = Supabase.instance.client;
  final _secure = const FlutterSecureStorage();
  final _x25519 = X25519();
  final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final _aead = AesGcm.with256bits();
  static const _deviceIdKey = 'nali_e2ee_device_id_v1';
  static const _privateKeyKey = 'nali_e2ee_x25519_private_v1';
  static const _signingPrivateKeyKey = 'nali_e2ee_ed25519_private_v1';

  String? get _uid => _db.auth.currentUser?.id;

  Future<void> registerCurrentDevice() async {
    await _registerDevice();
    // Run from the Social Hub bootstrap, not from an individual conversation.
    // A transient failure must never block the inbox or prevent normal chat use.
    try { await syncKnownConversationKeys(); } catch (_) {}
  }

  /// Re-wraps already-known conversation epochs for this account's other devices.
  /// This is deliberately best-effort: a device can only distribute epochs it
  /// already possesses in secure storage, and never asks the server for plaintext.
  Future<void> syncKnownConversationKeys({bool requestPeers = true}) async {
    final uid = _uid;
    if (uid == null) return;
    final local = await _registerDevice();
    final localDeviceId = local['device_id'].toString();
    final memberships = await _db
        .from('conversation_members')
        .select('conversation_id')
        .eq('user_id', uid);
    final conversationIds = memberships
        .map((row) => row['conversation_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (conversationIds.isEmpty) return;

    final devices = await _db
        .from('user_devices')
        .select('device_id,public_key')
        .eq('user_id', uid)
        .isFilter('revoked_at', null);
    final recipients = devices.where((device) =>
        device['device_id']?.toString() != localDeviceId &&
        (device['public_key']?.toString().isNotEmpty ?? false)).toList();
    if (recipients.isEmpty) return;

    final senderPair = local['key_pair'] as SimpleKeyPair;
    final senderPublic = local['public_key'] as String;
    final signingPair = local['signing_pair'] as SimpleKeyPair;
    for (final conversationId in conversationIds) {
      try {
        final conversation = await _db
            .from('conversations')
            .select('e2ee_key_version,e2ee_enabled,e2ee_rotation_pending')
            .eq('id', conversationId)
            .maybeSingle();
        if (conversation == null || conversation['e2ee_enabled'] != true ||
            conversation['e2ee_rotation_pending'] == true) continue;
        final epoch = (conversation['e2ee_key_version'] as num?)?.toInt() ?? 0;
        if (epoch <= 0) continue;
        final cached = await _secure.read(
          key: 'nali_e2ee_ck_${uid}_${conversationId}_$epoch',
        );
        if (cached == null) continue;
        final rawKey = base64Decode(cached);
        for (final recipient in recipients) {
          final recipientDevice = recipient['device_id'].toString();
          final existing = await _db
              .from('conversation_key_envelopes')
              .select('id')
              .eq('conversation_id', conversationId)
              .eq('epoch', epoch)
              .eq('recipient_user_id', uid)
              .eq('recipient_device_id', recipientDevice)
              .maybeSingle();
          if (existing != null) continue;
          final salt = _randomBytes(32);
          final wrappingKey = await _deriveWrappingKey(
            localPair: senderPair,
            remotePublicKey: recipient['public_key'].toString(),
            salt: salt,
          );
          final nonce = _randomBytes(12);
          final box = await _aead.encrypt(
            rawKey,
            secretKey: wrappingKey,
            nonce: nonce,
            aad: utf8.encode('$conversationId:$epoch:$uid:$recipientDevice'),
          );
          final row = <String, dynamic>{
            'conversation_id': conversationId,
            'epoch': epoch,
            'recipient_user_id': uid,
            'recipient_device_id': recipientDevice,
            'sender_user_id': uid,
            'sender_device_id': localDeviceId,
            'sender_public_key': senderPublic,
            'salt': base64Encode(salt),
            'nonce': base64Encode(nonce),
            'ciphertext': base64Encode(box.cipherText),
            'mac': base64Encode(box.mac.bytes),
          };
          final signature = await Ed25519().sign(
            utf8.encode(_envelopeSigningText(row)),
            keyPair: signingPair,
          );
          row['signature'] = base64Encode(signature.bytes);
          await _db.from('conversation_key_envelopes').upsert(
            row,
            onConflict: 'conversation_id,epoch,recipient_user_id,recipient_device_id',
          );
        }
      } catch (_) {
        // A single legacy or temporarily unavailable conversation must not
        // prevent the remaining cached epochs from synchronizing.
        continue;
      }
    }

    // If this device is missing an epoch, ask another registered device of the
    // same account to wrap it for this device. The push contains no key material.
    if (requestPeers) {
      var missingEnvelope = false;
      for (final conversationId in conversationIds) {
        try {
          final conversation = await _db
              .from('conversations')
              .select('e2ee_key_version,e2ee_enabled')
              .eq('id', conversationId)
              .maybeSingle();
          if (conversation == null || conversation['e2ee_enabled'] != true) continue;
          final epoch = (conversation['e2ee_key_version'] as num?)?.toInt() ?? 0;
          if (epoch <= 0) continue;
          final cached = await _secure.read(
            key: 'nali_e2ee_ck_${uid}_${conversationId}_$epoch',
          );
          if (cached != null) continue;
          final envelope = await _db
              .from('conversation_key_envelopes')
              .select('id')
              .eq('conversation_id', conversationId)
              .eq('epoch', epoch)
              .eq('recipient_user_id', uid)
              .eq('recipient_device_id', localDeviceId)
              .maybeSingle();
          if (envelope == null) {
            missingEnvelope = true;
            break;
          }
        } catch (_) {
          // A temporary read failure should not stop other conversations.
        }
      }
      if (missingEnvelope) {
        try {
          await _db.functions.invoke(
            'nali-e2ee-sync-request',
            body: {'requester_device_id': localDeviceId},
          );
        } catch (_) {
          // Retry on the next app resume / auth refresh / conversation attempt.
        }
      }
    }
  }

  /// Stores this installation's FCM token separately from public device keys.
  /// Push tokens are private routing data and must never be exposed by the
  /// user_devices public-key SELECT policy.
  Future<void> updateCurrentDevicePushToken(String token) async {
    if (token.trim().isEmpty || _uid == null) return;
    final local = await _registerDevice();
    await _db.from('user_device_push_tokens').upsert({
      'user_id': _uid,
      'device_id': local['device_id'].toString(),
      'fcm_token': token.trim(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,device_id');
  }

  List<int> _randomBytes(int count) => List<int>.generate(count, (_) => Random.secure().nextInt(256));

  Future<String> _deviceId() async {
    final uid = _uid;
    if (uid == null) throw StateError('Inicia sesión para registrar este dispositivo.');
    final storageKey = '${_deviceIdKey}_$uid';
    var id = await _secure.read(key: storageKey);
    if (id == null || id.isEmpty) {
      id = base64Url.encode(_randomBytes(18)).replaceAll('=', '');
      await _secure.write(key: storageKey, value: id);
    }
    return id;
  }

  Future<SimpleKeyPair> _keyPair() async {
    final storageKey = '${_privateKeyKey}_${_uid}';
    final raw = await _secure.read(key: storageKey);
    if (raw != null) {
      return _x25519.newKeyPairFromSeed(base64Decode(raw));
    }
    final pair = await _x25519.newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    await _secure.write(key: storageKey, value: base64Encode(privateBytes));
    return pair;
  }

  Future<SimpleKeyPair> _signingKeyPair() async {
    final storageKey = '${_signingPrivateKeyKey}_${_uid}';
    final raw = await _secure.read(key: storageKey);
    if (raw != null) return Ed25519().newKeyPairFromSeed(base64Decode(raw));
    final pair = await Ed25519().newKeyPair();
    await _secure.write(key: storageKey, value: base64Encode(await pair.extractPrivateKeyBytes()));
    return pair;
  }

  String _envelopeSigningText(Map<String, dynamic> row) => [
    row['conversation_id'], row['epoch'], row['recipient_user_id'], row['recipient_device_id'],
    row['sender_user_id'], row['sender_device_id'], row['sender_public_key'], row['salt'],
    row['nonce'], row['ciphertext'], row['mac'],
  ].join('|');

  String _messageSigningText(String conversationId, int epoch, String senderId, String deviceId, Map<String, dynamic> payload) => [
    conversationId, epoch, senderId, deviceId, payload['nonce'], payload['ciphertext'], payload['mac'],
  ].join('|');

  Future<Map<String, dynamic>> _registerDevice() async {
    final uid = _uid;
    if (uid == null) throw StateError('Inicia sesión para usar el chat.');
    final id = await _deviceId();
    final pair = await _keyPair();
    final publicKey = await pair.extractPublicKey();
    final encoded = base64Encode(publicKey.bytes);
    final signingPair = await _signingKeyPair();
    final signingPublic = await signingPair.extractPublicKey();
    await _db.from('user_devices').upsert({
      'user_id': uid,
      'device_id': id,
      'public_key': encoded,
      'signing_public_key': base64Encode(signingPublic.bytes),
      'key_type': 'x25519+ed25519',
      'revoked_at': null,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,device_id');
    return {'device_id': id, 'key_pair': pair, 'public_key': encoded, 'signing_pair': signingPair};
  }

  Future<SecretKey> _deriveWrappingKey({
    required SimpleKeyPair localPair,
    required String remotePublicKey,
    required List<int> salt,
  }) async {
    final remote = SimplePublicKey(base64Decode(remotePublicKey), type: KeyPairType.x25519);
    final shared = await _x25519.sharedSecretKey(keyPair: localPair, remotePublicKey: remote);
    return _hkdf.deriveKey(secretKey: shared, nonce: salt, info: utf8.encode('nali-conversation-key-v1'));
  }

  Future<void> _publishEpochKey({required String conversationId, required int epoch, required List<int> rawKey, required Map<String, dynamic> local}) async {
    final uid = _uid!;
    final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', conversationId);
    final memberIds = members.map((e) => e['user_id'].toString()).toSet();
    if (memberIds.isEmpty) memberIds.add(uid);
    final devices = await _db.from('user_devices').select('user_id,device_id,public_key').inFilter('user_id', memberIds.toList()).isFilter('revoked_at', null);
    final senderPair = local['key_pair'] as SimpleKeyPair;
    final senderPublic = local['public_key'] as String;
    final rows = <Map<String, dynamic>>[];
    for (final device in devices) {
      final recipientId = device['user_id'].toString();
      final recipientDevice = device['device_id'].toString();
      final salt = _randomBytes(32);
      final wrappingKey = await _deriveWrappingKey(localPair: senderPair, remotePublicKey: device['public_key'].toString(), salt: salt);
      final nonce = _randomBytes(12);
      final box = await _aead.encrypt(rawKey, secretKey: wrappingKey, nonce: nonce, aad: utf8.encode('$conversationId:$epoch:$recipientId:$recipientDevice'));
      final row = <String, dynamic>{
        'conversation_id': conversationId,
        'epoch': epoch,
        'recipient_user_id': recipientId,
        'recipient_device_id': recipientDevice,
        'sender_user_id': uid,
        'sender_device_id': local['device_id'],
        'sender_public_key': senderPublic,
        'salt': base64Encode(salt),
        'nonce': base64Encode(nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      };
      final signature = await Ed25519().sign(utf8.encode(_envelopeSigningText(row)), keyPair: local['signing_pair'] as SimpleKeyPair);
      row['signature'] = base64Encode(signature.bytes);
      rows.add(row);
    }
    if (rows.isEmpty) throw StateError('No hay dispositivos registrados para distribuir la clave. Abre Nali en el dispositivo de cada integrante y vuelve a sincronizar el grupo.');
    await _db.from('conversation_key_envelopes').upsert(rows, onConflict: 'conversation_id,epoch,recipient_user_id,recipient_device_id');
    await _db.rpc('nali_publish_e2ee_epoch', params: {'p_conversation_id': conversationId, 'p_epoch': epoch});
  }

  Future<void> initializeConversation(String conversationId) async {
    final local = await _registerDevice();
    final conv = await _db.from('conversations').select('created_by,e2ee_key_version,e2ee_rotation_pending').eq('id', conversationId).single();
    final epoch = (conv['e2ee_key_version'] as num?)?.toInt() ?? 0;
    if (conv['e2ee_rotation_pending'] == true) {
      if (conv['created_by']?.toString() != _uid) {
        throw StateError('Las claves se están renovando automáticamente por el administrador del chat. Inténtalo de nuevo en unos segundos.');
      }
      await rotateConversationKey(conversationId);
      return;
    }
    if (epoch > 0) {
      final found = await _db.from('conversation_key_envelopes').select('id').eq('conversation_id', conversationId).eq('epoch', epoch).eq('recipient_user_id', _uid!).eq('recipient_device_id', local['device_id']).maybeSingle();
      if (found != null) return;
    }
    if (conv['created_by']?.toString() != _uid) {
      // A new device may arrive before another signed-in device has completed
      // its background envelope pass. Retry once after registering this device;
      // the existing device will publish the recipient-bound envelope as soon
      // as it next runs the Social Hub bootstrap.
      await syncKnownConversationKeys();
      // The peer may be woken by FCM and need a few seconds to unwrap and
      // publish the recipient-bound envelope. Wait briefly instead of showing
      // the old manual instruction immediately.
      for (var attempt = 0; attempt < 12; attempt++) {
        final synced = await _db
            .from('conversation_key_envelopes')
            .select('id')
            .eq('conversation_id', conversationId)
            .eq('epoch', epoch)
            .eq('recipient_user_id', _uid!)
            .eq('recipient_device_id', local['device_id'])
            .maybeSingle();
        if (synced != null) return;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      throw StateError('La clave está pendiente de sincronización segura. Nali ya solicitó el envío en segundo plano; vuelve a intentarlo en unos momentos si el otro dispositivo no tiene conexión.');
    }
    await rotateConversationKey(conversationId);
  }

  Future<void> rotateConversationKey(String conversationId) async {
    final local = await _registerDevice();
    final conv = await _db.from('conversations').select('created_by,e2ee_key_version').eq('id', conversationId).single();
    if (conv['created_by']?.toString() != _uid) throw StateError('Solo quien administra el grupo puede cambiar sus integrantes y renovar sus claves.');
    final epoch = ((conv['e2ee_key_version'] as num?)?.toInt() ?? 0) + 1;
    final rawKey = _randomBytes(32);
    await _publishEpochKey(conversationId: conversationId, epoch: epoch, rawKey: rawKey, local: local);
    await _secure.write(key: 'nali_e2ee_ck_${_uid}_${conversationId}_$epoch', value: base64Encode(rawKey));
  }

  Future<SecretKey> _conversationKey(String conversationId, int epoch) async {
    final local = await _registerDevice();
    final cacheKey = 'nali_e2ee_ck_${_uid}_${conversationId}_$epoch';
    final cached = await _secure.read(key: cacheKey);
    if (cached != null) return SecretKey(base64Decode(cached));
    final envelope = await _db.from('conversation_key_envelopes').select().eq('conversation_id', conversationId).eq('epoch', epoch).eq('recipient_user_id', _uid!).eq('recipient_device_id', local['device_id']).maybeSingle();
    if (envelope == null) throw StateError('No hay una clave de cifrado para este dispositivo. Solicita una nueva sincronización al administrador del chat.');
    final senderDevice = await _db.from('user_devices').select('signing_public_key').eq('user_id', envelope['sender_user_id'].toString()).eq('device_id', envelope['sender_device_id'].toString()).maybeSingle();
    final signingPublicEncoded = senderDevice?['signing_public_key']?.toString();
    if (signingPublicEncoded == null || signingPublicEncoded.isEmpty) throw StateError('No se pudo verificar la identidad criptográfica del remitente.');
    final signedRow = Map<String, dynamic>.from(envelope);
    final signingPublic = SimplePublicKey(base64Decode(signingPublicEncoded), type: KeyPairType.ed25519);
    final validSignature = await Ed25519().verify(
      utf8.encode(_envelopeSigningText(signedRow)),
      signature: Signature(base64Decode(envelope['signature'].toString()), publicKey: signingPublic),
    );
    if (!validSignature) throw StateError('La firma de la clave del chat no es válida.');
    final wrappingKey = await _deriveWrappingKey(
      localPair: local['key_pair'] as SimpleKeyPair,
      remotePublicKey: envelope['sender_public_key'].toString(),
      salt: base64Decode(envelope['salt'].toString()),
    );
    final box = SecretBox(
      base64Decode(envelope['ciphertext'].toString()),
      nonce: base64Decode(envelope['nonce'].toString()),
      mac: Mac(base64Decode(envelope['mac'].toString())),
    );
    final raw = await _aead.decrypt(box, secretKey: wrappingKey, aad: utf8.encode('$conversationId:$epoch:${_uid!}:${local['device_id']}'));
    await _secure.write(key: cacheKey, value: base64Encode(raw));
    return SecretKey(raw);
  }

  Future<Map<String, dynamic>> encryptPayload(String conversationId, Map<String, dynamic> payload) async {
    final conv = await _db.from('conversations').select('e2ee_key_version,e2ee_enabled,e2ee_rotation_pending').eq('id', conversationId).single();
    if (conv['e2ee_rotation_pending'] == true) throw StateError('El administrador debe sincronizar las claves del grupo antes de enviar mensajes.');
    if (conv['e2ee_enabled'] != true) await initializeConversation(conversationId);
    final fresh = await _db.from('conversations').select('e2ee_key_version').eq('id', conversationId).single();
    final epoch = (fresh['e2ee_key_version'] as num).toInt();
    final key = await _conversationKey(conversationId, epoch);
    final nonce = _randomBytes(12);
    final box = await _aead.encrypt(utf8.encode(jsonEncode(payload)), secretKey: key, nonce: nonce, aad: utf8.encode('$conversationId:$epoch'));
    final device = await _registerDevice();
    final deviceId = device['device_id'].toString();
    final envelope = {'nonce': base64Encode(nonce), 'ciphertext': base64Encode(box.cipherText), 'mac': base64Encode(box.mac.bytes)};
    final signed = _messageSigningText(conversationId, epoch, _uid!, deviceId, envelope);
    final signature = await Ed25519().sign(utf8.encode(signed), keyPair: device['signing_pair'] as SimpleKeyPair);
    // The database's E2EE guard validates these indexed envelope fields too.
    // Keep them in sync with the signed JSON envelope to avoid P0001 on insert.
    return {
      'encryption_version': 1,
      'encryption_key_version': epoch,
      'encryption_nonce': envelope['nonce'],
      'encryption_mac': envelope['mac'],
      'sender_device_id': deviceId,
      'encryption_signature': base64Encode(signature.bytes),
      'encrypted_payload': jsonEncode(envelope),
    };
  }

  Future<Map<String, dynamic>> decryptPayload(String conversationId, Map<String, dynamic> row) async {
    final raw = row['encrypted_payload'];
    if (raw == null || row['encryption_version'] == null) return row;
    final epoch = (row['encryption_key_version'] as num).toInt();
    final payload = Map<String, dynamic>.from(jsonDecode(raw.toString()) as Map);
    final senderId = row['sender_id'].toString();
    final deviceId = row['sender_device_id'].toString();
    final senderDevice = await _db.from('user_devices').select('signing_public_key').eq('user_id', senderId).eq('device_id', deviceId).maybeSingle();
    final signingEncoded = senderDevice?['signing_public_key']?.toString();
    if (signingEncoded == null || signingEncoded.isEmpty || row['encryption_signature'] == null) throw StateError('No se pudo verificar la firma de este mensaje.');
    final signingPublic = SimplePublicKey(base64Decode(signingEncoded), type: KeyPairType.ed25519);
    final valid = await Ed25519().verify(
      utf8.encode(_messageSigningText(conversationId, epoch, senderId, deviceId, payload)),
      signature: Signature(base64Decode(row['encryption_signature'].toString()), publicKey: signingPublic),
    );
    if (!valid) throw StateError('La firma del mensaje no es válida.');
    final box = SecretBox(base64Decode(payload['ciphertext'].toString()), nonce: base64Decode(payload['nonce'].toString()), mac: Mac(base64Decode(payload['mac'].toString())));
    final clear = await _aead.decrypt(box, secretKey: await _conversationKey(conversationId, epoch), aad: utf8.encode('$conversationId:$epoch'));
    final decoded = Map<String, dynamic>.from(jsonDecode(utf8.decode(clear)) as Map);
    return {...row, ...decoded, 'is_encrypted': true};
  }


  /// Signs WebRTC signaling with this device's Ed25519 identity key.
  /// The signed context binds call, sender, recipient and message kind.
  Future<Map<String, dynamic>> signCallSignal({
    required String callId,
    required String recipientId,
    required String kind,
    required Map<String, dynamic> payload,
  }) async {
    final local = await _registerDevice();
    final uid = _uid!;
    final deviceId = local['device_id'].toString();
    final canonicalPayload = Map<String, dynamic>.fromEntries(
      payload.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    final signedText = jsonEncode({
      'callId': callId, 'senderId': uid, 'recipientId': recipientId,
      'deviceId': deviceId, 'kind': kind, 'payload': canonicalPayload,
    });
    final signature = await Ed25519().sign(
      utf8.encode(signedText), keyPair: local['signing_pair'] as SimpleKeyPair,
    );
    return {
      ...canonicalPayload,
      'sender_device_id': deviceId,
      'signal_signature': base64Encode(signature.bytes),
    };
  }

  /// Verifies a peer's signed signaling envelope and pins its first-seen
  /// device signing key locally (TOFU). A changed key is rejected.
  Future<bool> verifyCallSignal({
    required String callId,
    required String senderId,
    required String recipientId,
    required String kind,
    required Map<String, dynamic> payload,
  }) async {
    final deviceId = payload['sender_device_id']?.toString();
    final signatureText = payload['signal_signature']?.toString();
    if (deviceId == null || signatureText == null) return false;
    final device = await _db.from('user_devices')
      .select('signing_public_key,revoked_at')
      .eq('user_id', senderId).eq('device_id', deviceId).maybeSingle();
    final encodedKey = device?['signing_public_key']?.toString();
    if (encodedKey == null || encodedKey.isEmpty || device?['revoked_at'] != null) return false;
    final trustKey = 'nali_call_trusted_signing_${_uid}_${senderId}_$deviceId';
    final previouslyTrusted = await _secure.read(key: trustKey);
    if (previouslyTrusted != null && previouslyTrusted != encodedKey) return false;

    final cleanPayload = Map<String, dynamic>.from(payload)
      ..remove('sender_device_id')..remove('signal_signature');
    final canonicalPayload = Map<String, dynamic>.fromEntries(
      cleanPayload.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    final signedText = jsonEncode({
      'callId': callId, 'senderId': senderId, 'recipientId': recipientId,
      'deviceId': deviceId, 'kind': kind, 'payload': canonicalPayload,
    });
    final publicKey = SimplePublicKey(base64Decode(encodedKey), type: KeyPairType.ed25519);
    final valid = await Ed25519().verify(
      utf8.encode(signedText),
      signature: Signature(base64Decode(signatureText), publicKey: publicKey),
    );
    if (valid && previouslyTrusted == null) await _secure.write(key: trustKey, value: encodedKey);
    return valid;
  }

  Future<int> currentEpoch(String conversationId) async {
    final row = await _db.from('conversations').select('e2ee_key_version,e2ee_enabled,e2ee_rotation_pending').eq('id', conversationId).single();
    if (row['e2ee_rotation_pending'] == true || row['e2ee_enabled'] != true) {
      await initializeConversation(conversationId);
    }
    final fresh = await _db.from('conversations').select('e2ee_key_version').eq('id', conversationId).single();
    return (fresh['e2ee_key_version'] as num).toInt();
  }

  Future<Uint8List> encryptFile(String conversationId, Uint8List bytes) async {
    final conv = await _db.from('conversations').select('e2ee_key_version,e2ee_enabled,e2ee_rotation_pending').eq('id', conversationId).single();
    if (conv['e2ee_rotation_pending'] == true) throw StateError('El administrador debe sincronizar las claves del grupo.');
    if (conv['e2ee_enabled'] != true) await initializeConversation(conversationId);
    final fresh = await _db.from('conversations').select('e2ee_key_version').eq('id', conversationId).single();
    final epoch = (fresh['e2ee_key_version'] as num).toInt();
    final key = await _conversationKey(conversationId, epoch);
    final nonce = _randomBytes(12);
    final box = await _aead.encrypt(bytes, secretKey: key, nonce: nonce, aad: utf8.encode('$conversationId:$epoch:file'));
    return Uint8List.fromList([...nonce, ...box.mac.bytes, ...box.cipherText]);
  }

  Future<Uint8List> decryptFile(String conversationId, int epoch, Uint8List bytes) async {
    if (bytes.length < 28) throw const FormatException('Archivo cifrado incompleto');
    final nonce = bytes.sublist(0, 12);
    final mac = bytes.sublist(12, 28);
    final cipher = bytes.sublist(28);
    return Uint8List.fromList(await _aead.decrypt(SecretBox(cipher, nonce: nonce, mac: Mac(mac)), secretKey: await _conversationKey(conversationId, epoch), aad: utf8.encode('$conversationId:$epoch:file')));
  }
}
