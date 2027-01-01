import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';
import 'dart:async';

class SupabaseService {
  // Nali Supabase (auth + profiles + social + announcements)
  static const String kokoroUrl = 'https://bxeaxqswfgqrsqrjaoym.supabase.co';
  static const String kokoroAnonKey = 'sb_publishable_2oYIOSRUyPIt506UVLRgTQ_iVUVXvLN';

  // Ukiyo server (real music tracks)
  static const String ukiyoUrl = 'https://esjoifsjljvymttinyhj.supabase.co';
  static const String ukiyoAnonKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImVzam9pZnNqbGp2eW10dGlueWhqIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTEwMzYyMTAsImV4cCI6MjEwNjYxMjIxMH0.GKA3KyoMElVwLUQlL2ad82IPjRmwKmMJEGPTUNwbuVQ';

  /// Secondary music catalog (pokke server 2).
  static const String pokkeUrl = 'https://zcsbmighlvwefvafpecm.supabase.co';
  static const String pokkeAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inpjc2JtaWdobHZ3ZWZ2YWZwZWNtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTM1NDY1ODYsImV4cCI6MjEwOTEyMjU4Nn0.iICAbnk1CDUy7J-h8luMSjwtWr32BkmH4w2Ucl9yq3o';

  static late final SupabaseClient kokoro;
  static late final SupabaseClient ukiyo;
  static late final SupabaseClient pokke;
  static const MethodChannel _nativeAuth = MethodChannel('nali/auth_bridge');
  static StreamSubscription<AuthState>? _authSubscription;

  static const String reservedEmail = 'lunethos.dev@gmail.com';
  static const String ownerPin = '4049959'; // 4 0 4 9 9 5 9

  static Future<void> init() async {
    await Supabase.initialize(
      url: kokoroUrl,
      publishableKey: kokoroAnonKey,
    );
    kokoro = Supabase.instance.client;
    ukiyo = SupabaseClient(ukiyoUrl, ukiyoAnonKey);
    pokke = SupabaseClient(pokkeUrl, pokkeAnonKey);
    await _syncNativeSession(kokoro.auth.currentSession);
    await _authSubscription?.cancel();
    _authSubscription = kokoro.auth.onAuthStateChange.listen((event) {
      unawaited(_syncNativeSession(event.session));
    });
  }

  static Future<void> _syncNativeSession(Session? session) async {
    try {
      if (session == null) {
        await _nativeAuth.invokeMethod<void>('clearSession');
        return;
      }
      await _nativeAuth.invokeMethod<void>('syncSession', {
        'accessToken': session.accessToken,
        'refreshToken': session.refreshToken,
        'userId': session.user.id,
        'email': session.user.email,
        'expiresAt': session.expiresAt ?? 0,
      });
    } on MissingPluginException {
      // Native player bridge is unavailable on web/desktop builds.
    } catch (error) {
      // Auth remains valid in Flutter; a later auth event retries the bridge.
      // Do not block app startup or sign-in on native player synchronization.
    }
  }

  static User? get currentUser => kokoro.auth.currentUser;
  static bool get isLoggedIn => currentUser != null;
  static bool get isOwner => currentUser?.email?.toLowerCase() == reservedEmail;

  // Check if username is available (3-4 chars)
  static Future<bool> isUsernameAvailable(String username) async {
    final res = await kokoro
        .from('profiles')
        .select('username')
        .eq('username', username.toLowerCase())
        .maybeSingle();
    return res == null;
  }

  static Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String username,
    required String nickname,
  }) async {
    // Validation
    if (username.length < 3 || username.length > 20) {
      throw Exception('Username must be 3-20 characters');
    }
    if (nickname.isEmpty || nickname.length > 30) {
      throw Exception('Nickname must be 1-30 characters');
    }
    if (password.length < 8) {
      throw Exception('Password must be at least 8 characters');
    }
    if (!await isUsernameAvailable(username)) {
      throw Exception('Username already taken');
    }

    final res = await kokoro.auth.signUp(
      email: email,
      password: password,
      data: {
        'username': username.toLowerCase(),
        'nickname': nickname,
      },
    );

    if (res.user != null) {
      try {
        await kokoro.from('profiles').upsert({
          'id': res.user!.id,
          'username': username.toLowerCase(),
          'display_name': nickname,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        // RLS may block until email confirmed - profile can be created on first login
        print('Profile create deferred: $e');
      }
    }
    return res;
  }

  static Future<AuthResponse> signIn({
    required String email,
    required String password,
    String? pin,
  }) async {
    // Special owner protection
    if (email.toLowerCase() == reservedEmail) {
      if (pin != ownerPin) {
        throw Exception('PIN required for this account');
      }
    }

    return await kokoro.auth.signInWithPassword(
      email: email,
      password: password,
    );
  }

  /// OAuth: Google / Apple / Azure (Microsoft) / Discord.
  /// Requires providers enabled in Supabase Auth dashboard + redirect URL.
  static Future<bool> signInWithOAuthProvider(String provider) async {
    final map = <String, OAuthProvider>{
      'google': OAuthProvider.google,
      'apple': OAuthProvider.apple,
      'microsoft': OAuthProvider.azure,
      'azure': OAuthProvider.azure,
      'discord': OAuthProvider.discord,
    };
    final p = map[provider.toLowerCase()];
    if (p == null) {
      throw Exception('Unsupported OAuth provider: $provider');
    }
    // Mobile deep link must match AndroidManifest / iOS URL scheme when configured.
    const redirect = 'nali://login-callback/';
    return await kokoro.auth.signInWithOAuth(
      p,
      redirectTo: redirect,
    );
  }

    static Future<void> signOut() async {
    await kokoro.auth.signOut();
  }

  /// Invokes the server-side account deletion function; no admin key is held client-side.
  static Future<void> deleteCurrentAccount() async {
    final session = kokoro.auth.currentSession;
    if (session == null) throw StateError('No hay una sesión activa.');
    await kokoro.functions.invoke('delete-account', headers: {'Authorization': 'Bearer ${session.accessToken}'});
  }

  /// Sends Supabase's password-reset email. The current password is never read
  /// or transmitted by the client.
  static Future<void> sendPasswordRecovery(String email, {String? redirectTo}) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw ArgumentError('Introduce un correo electrónico válido.');
    }
    await kokoro.auth.resetPasswordForEmail(
      cleanEmail,
      redirectTo: redirectTo,
    );
  }

  /// Persists profile visibility in the account row used by native and public
  /// profile implementations. This is distinct from a local UI preference.
  static Future<void> updateProfileVisibility(bool isPublic) async {
    final user = currentUser;
    if (user == null) throw StateError('Debes iniciar sesión.');
    await kokoro.from('profiles').update({
      'is_public': isPublic,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', user.id);
  }

  static Future<void> updateListeningVisibility(bool visible) async {
    final user = currentUser;
    if (user == null) throw StateError('Debes iniciar sesión.');
    await kokoro.from('profiles').update({
      'show_listening': visible,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', user.id);
  }

  /// Ensures auth metadata is reflected in the user's Nali profile.
  /// Existing profile edits always win; metadata only fills missing fields.
  static Future<Map<String, dynamic>?> ensureProfile() async {
    final user = currentUser;
    if (user == null) return null;
    final metadata = user.userMetadata ?? <String, dynamic>{};
    final authUsername = (metadata['username'] ?? '').toString().trim().toLowerCase();
    final authNickname = (metadata['nickname'] ?? metadata['display_name'] ?? '').toString().trim();
    final existing = await kokoro.from('profiles').select().eq('id', user.id).maybeSingle();
    final row = Map<String, dynamic>.from(existing ?? <String, dynamic>{});
    final username = (row['username'] ?? '').toString().trim().isNotEmpty
        ? row['username'].toString().trim().toLowerCase() : authUsername;
    final displayName = (row['display_name'] ?? '').toString().trim().isNotEmpty
        ? row['display_name'].toString().trim() : authNickname;
    if (existing == null || ((row['username'] ?? '').toString().trim().isEmpty && username.isNotEmpty) ||
        ((row['display_name'] ?? '').toString().trim().isEmpty && displayName.isNotEmpty)) {
      final payload = <String, dynamic>{'id': user.id};
      if (username.isNotEmpty) payload['username'] = username;
      if (displayName.isNotEmpty) payload['display_name'] = displayName;
      if (existing == null) payload['created_at'] = DateTime.now().toIso8601String();
      payload['updated_at'] = DateTime.now().toIso8601String();
      await kokoro.from('profiles').upsert(payload, onConflict: 'id');
      return await kokoro.from('profiles').select().eq('id', user.id).maybeSingle();
    }
    return row;
  }

  static Future<Map<String, dynamic>?> getProfile() async {
    return await ensureProfile();
  }

  static Future<void> updateProfile({
    String? displayName,
    String? bio,
    String? avatarUrl,
    String? bannerUrl,
    String? username,
    String? pronouns,
    String? statusText,
    String? badges,
    bool? isPublic,
    String? linkLabel,
    String? linkUrl,
    bool? showListening,
    String? favoriteMangas,
    String? theme,
    String? effect,
    String? frame,
    String? profileBackgroundUrl,
    String? profileStyleId,
    String? nameplateStyle,
    String? nameColor,
    String? nameFont,
    String? nameplatePrimaryColor,
    String? nameplateSecondaryColor,
    String? nameplateImageUrl,
    String? profileCardOrder,
  }) async {
    if (currentUser == null) return;
    final data = <String, dynamic>{
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (displayName != null) data['display_name'] = displayName;
    if (bio != null) data['bio'] = bio;
    if (avatarUrl != null) data['avatar_url'] = avatarUrl;
    if (bannerUrl != null) data['banner_url'] = bannerUrl;
    if (username != null) {
      final clean = username.trim().toLowerCase();
      if (!RegExp(r'^[a-zA-Z0-9_.]{3,24}$').hasMatch(clean)) {
        throw ArgumentError('El usuario debe tener 3–24 caracteres: letras, números, _ o .');
      }
      data['username'] = clean;
    }
    if (pronouns != null) data['pronouns'] = pronouns.trim();
    if (statusText != null) data['status_text'] = statusText.trim();
    if (badges != null) data['badges'] = badges.trim();
    if (isPublic != null) data['is_public'] = isPublic;
    if (linkLabel != null) data['link_label'] = linkLabel.trim();
    if (linkUrl != null) data['link_url'] = linkUrl.trim();
    if (showListening != null) data['show_listening'] = showListening;
    if (favoriteMangas != null) data['favorite_mangas'] = favoriteMangas;
    if (theme != null) data['theme'] = theme;
    if (effect != null) data['effect'] = effect;
    if (frame != null) data['frame'] = frame;
    if (profileBackgroundUrl != null) data['profile_background_url'] = profileBackgroundUrl;
    if (profileStyleId != null) data['profile_style_id'] = profileStyleId;
    if (nameplateStyle != null) data['nameplate_style'] = nameplateStyle;
    if (nameColor != null) data['name_color'] = nameColor;
    if (nameFont != null) data['name_font'] = nameFont;
    if (nameplatePrimaryColor != null) data['nameplate_primary_color'] = nameplatePrimaryColor;
    if (nameplateSecondaryColor != null) data['nameplate_secondary_color'] = nameplateSecondaryColor;
    if (nameplateImageUrl != null) data['nameplate_image_url'] = nameplateImageUrl;
    if (profileCardOrder != null) data['profile_card_order'] = profileCardOrder;

    // Request the updated row so an RLS/no-row failure cannot look like success.
    final updated = await kokoro
        .from('profiles')
        .update(data)
        .eq('id', currentUser!.id)
        .select('id, avatar_url, banner_url')
        .maybeSingle();
    if (updated == null) {
      throw StateError(
        'No se guardó el perfil. Comprueba que exista tu fila en profiles y que RLS permita actualizarla.',
      );
    }
    if (avatarUrl != null && updated['avatar_url'] != avatarUrl) {
      throw StateError('Supabase no confirmó el guardado de la foto de perfil.');
    }
    if (bannerUrl != null && updated['banner_url'] != bannerUrl) {
      throw StateError('Supabase no confirmó el guardado del banner.');
    }
  }

  // Real music from Ukiyo
  
  static Future<List<Map<String, dynamic>>> searchSongs(String query, {int limit = 40}) async {
    if (query.trim().isEmpty) return [];
    final q = query.trim();
    try {
      final res = await ukiyo
          .from('songs')
          .select()
          .or('title.ilike.%$q%,artist.ilike.%$q%,album.ilike.%$q%')
          .order('created_at', ascending: false)
          .limit(limit);
      final list = List<Map<String, dynamic>>.from(res).map((row) => { ...row, 'provider': 'supabase', 'source': 'supabase' }).toList();
      if (list.isNotEmpty) return list;
    } catch (_) {}

    // Fallback local filter for accents / multi-word
    final all = await ukiyo
        .from('songs')
        .select()
        .order('created_at', ascending: false)
        .limit(400);
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    return List<Map<String, dynamic>>.from(all).where((s) {
      final hay = '${s['title'] ?? ''} ${s['artist'] ?? ''} ${s['album'] ?? ''}'.toLowerCase();
      return words.every((w) => hay.contains(w));
    }).take(limit).map((row) => { ...row, 'provider': 'supabase', 'source': 'supabase' }).toList();
  }

  static Future<List<Map<String, dynamic>>> getArtists({int limit = 30}) async {
    final res = await ukiyo.from('artists').select().order('name').limit(limit);
    return List<Map<String, dynamic>>.from(res);
  }

  /// Artist matches for the search screen. Results are derived from the
  /// existing songs catalog so no additional table or migration is required.
  static Future<List<Map<String, dynamic>>> searchArtists(String query, {int limit = 12}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final rows = await ukiyo
        .from('songs')
        .select('artist, cover_url')
        .ilike('artist', '%$q%')
        .limit(limit * 4);
    final unique = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final name = (row['artist'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      unique.putIfAbsent(key, () => {
        'name': name,
        'image_url': row['cover_url'],
        'type': 'artist',
      });
    }
    final result = unique.values.toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    return result.take(limit).toList();
  }

  static Future<Map<String, dynamic>?> getSongById(String id) async {
    final row = await ukiyo.from('songs').select().eq('id', id).maybeSingle();
    return row == null ? null : {...row, 'provider': 'supabase', 'source': 'supabase'};
  }

  static Future<List<Map<String, dynamic>>> getSongs({int limit = 50}) async {
    final half = (limit / 2).ceil();
    final results = <Map<String, dynamic>>[];
    try {
      final res = await ukiyo
          .from('songs')
          .select()
          .order('created_at', ascending: false)
          .limit(half);
      results.addAll(List<Map<String, dynamic>>.from(res).map((row) => {
            ...row,
            'provider': 'supabase',
            'source': 'ukiyo',
          }));
    } catch (_) {}
    try {
      final res = await pokke
          .from('songs')
          .select()
          .order('created_at', ascending: false)
          .limit(half);
      results.addAll(List<Map<String, dynamic>>.from(res).map((row) => {
            ...row,
            'provider': 'pokke',
            'source': 'pokke',
          }));
    } catch (_) {}
    // Dedupe by id/title+artist
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final r in results) {
      final k = (r['id'] ?? '${r['title']}|${r['artist']}').toString();
      if (seen.add(k)) out.add(r);
    }
    out.shuffle();
    if (out.length > limit) return out.sublist(0, limit);
    return out;
  }

  static Future<List<Map<String, dynamic>>> getAnnouncements() async {
    final res = await kokoro
        .from('announcements')
        .select()
        .eq('active', true)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> createAnnouncement({
    required String title,
    String? body,
    String? imageUrl,
  }) async {
    if (!isOwner) throw Exception('Only owner can create announcements');
    await kokoro.from('announcements').insert({
      'title': title,
      'body': body,
      'image_url': imageUrl,
      'active': true,
    });
  }
}
