import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/youtube_catalog_service.dart';
import 'package:nali/services/extra_catalog_service.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/soundcloud_catalog_service.dart';
import 'package:nali/services/custom_provider_service.dart';
import 'package:nali/services/internet_archive_catalog_service.dart';
import 'package:nali/services/native_player_bridge.dart';

/// Flutter facade for Lyra Dynamic. The floating surface and recording device
/// are native Android; this class owns consent, recognition and source handoff.
class LyraDynamicService {
  LyraDynamicService._();
  static final instance = LyraDynamicService._();
  static const _channel = MethodChannel('nali/lyra_dynamic');

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  void setAssistantRequestHandler(Future<void> Function()? handler) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openAssistant') await handler?.call();
    });
    _channel.invokeMethod<bool>('consumePendingAssistantRequest').then((pending) {
      if (pending == true) handler?.call();
    }).catchError((_) {});
  }

  Future<void> cacheNativeSession() async {
    if (!supported || !SupabaseService.isLoggedIn) return;
    final token = SupabaseService.kokoro.auth.currentSession?.accessToken;
    if (token == null || token.isEmpty) return;
    await _channel.invokeMethod<bool>('cacheAssistantSession', {'accessToken': token});
  }

  Future<bool> hasOverlayPermission() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('hasOverlayPermission') ?? false;
  }

  Future<void> requestOverlayPermission() async {
    if (supported) await _channel.invokeMethod<void>('requestOverlayPermission');
  }

  /// Opens Nali's independent draggable player window (not Android system PiP).
  Future<bool> showFloatingPlayer() async {
    if (!supported) return false;
    if (!await hasOverlayPermission()) {
      await requestOverlayPermission();
      return false;
    }
    return await _channel.invokeMethod<bool>('showFloatingPlayer') ?? false;
  }

  Future<void> hideFloatingPlayer() async {
    if (supported) await _channel.invokeMethod<void>('hideFloatingPlayer');
  }

  Future<bool> enable({required bool alwaysVisible, required bool showRemaining, bool showLiveLyrics = false, bool visualizerEnabled = false, bool hapticsEnabled = true, bool glassEnabled = true, bool chromaticEnabled = true, int widthDp = 260, int heightDp = 64, String cornerStyle = 'pill', String springProfile = 'expressive', int offsetXDp = 0, int offsetYDp = 0, String gestureSingle = 'expand', String gestureDouble = 'assistant', String gestureHold = 'collapse', String personality = 'default', String backgroundPreset = 'midnight', String animationStyle = 'spectrum', String customPersonality = '', String voiceId = 'd4efcc49bf3b4e4da060b23f6d9e5a83', bool voiceOutputEnabled = true, bool assistantPowerButton = false, bool assistantNavGesture = false, bool reduceMotion = false, String accentColor = '', double glassIntensity = 1.0, bool hideInLandscape = false}) async {
    if (!supported) return false;
    await cacheNativeSession();
    if (!await hasOverlayPermission()) {
      await requestOverlayPermission();
      return false; // Android Settings must be completed by the user first.
    }
    await _channel.invokeMethod<bool>('startOverlay', {
      'alwaysVisible': alwaysVisible,
      'showRemaining': showRemaining,
      'showLiveLyrics': showLiveLyrics,
      'visualizerEnabled': visualizerEnabled,
      'hapticsEnabled': hapticsEnabled,
      'glassEnabled': glassEnabled,
      'chromaticEnabled': chromaticEnabled,
      'heightDp': heightDp,
      'cornerStyle': cornerStyle,
      'springProfile': springProfile,
      'widthDp': widthDp,
      'offsetXDp': offsetXDp,
      'offsetYDp': offsetYDp,
      'gestureSingle': gestureSingle,
      'gestureDouble': gestureDouble,
      'gestureHold': gestureHold,
      'personality': personality,
      'backgroundPreset': backgroundPreset,
      'animationStyle': animationStyle,
      'customPersonality': customPersonality,
      'voiceId': voiceId,
      'voiceOutputEnabled': voiceOutputEnabled,
      'assistantPowerButton': assistantPowerButton,
      'assistantNavGesture': assistantNavGesture,
      'reduceMotion': reduceMotion,
      'accentColor': accentColor,
      'glassIntensity': glassIntensity,
      'hideInLandscape': hideInLandscape,
    });
    return true;
  }

  Future<void> setCustomBackground(String path) async {
    if (supported) await _channel.invokeMethod<void>('setCustomLyraBackground', {'path': path});
  }

  Future<void> setCustomAnimationPreset(String path) async {
    if (supported) await _channel.invokeMethod<void>('setCustomLyraAnimation', {'path': path});
  }

  Future<void> openNotificationAccessSettings() async {
    if (supported) await _channel.invokeMethod<void>('openNotificationAccessSettings');
  }

  /// True when Nali already holds the system assistant role, which is what lets
  /// Android route its assistant gestures (power long-press on supporting OEMs and
  /// the long-press-home navigation gesture) to Lyra.
  Future<bool> hasAssistantRole() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('hasAssistantRole') ?? false;
  }

  /// Asks the system to make Nali the default assistant. The OS shows its own
  /// confirmation dialog; this cannot be granted silently.
  Future<void> requestAssistantRole() async {
    if (supported) await _channel.invokeMethod<void>('requestAssistantRole');
  }

  /// True when the optional power-button accessibility hook is connected.
  Future<bool> isAccessibilityEnabled() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('isAccessibilityEnabled') ?? false;
  }

  Future<void> openAccessibilitySettings() async {
    if (supported) await _channel.invokeMethod<void>('openAccessibilitySettings');
  }

  /// Opens the in-island assistant without a gesture. Used by in-app shortcuts.
  Future<void> openAssistant() async {
    if (supported) await _channel.invokeMethod<void>('openAssistant');
  }

  Future<void> closeAssistant() async {
    if (supported) await _channel.invokeMethod<void>('closeAssistant');
  }

  Future<void> refresh() async {
    if (supported) await _channel.invokeMethod<void>('refreshOverlay');
  }

  Future<void> disable() async {
    if (supported) await _channel.invokeMethod<void>('stopOverlay');
  }

  /// Starts one explicit speech-to-text turn. No background listening is performed.
  Future<String> listenForSpeech({String locale = 'auto'}) async {
    if (!supported) throw UnsupportedError('El asistente por voz requiere Android.');
    final permission = await Permission.microphone.request();
    if (!permission.isGranted) {
      throw StateError('Necesitas permitir el micrófono para hablar con Lyra.');
    }
    final transcript = await _channel.invokeMethod<String>(
      'recognizeSpeech',
      {'locale': locale == 'auto' ? '' : locale},
    ).timeout(const Duration(seconds: 35));
    final value = (transcript ?? '').trim();
    if (value.isEmpty) throw StateError('No alcancé a escuchar lo que dijiste.');
    return value;
  }

  /// Voice-only conversational assistant. Provider keys stay server-side.
  Future<String> askAssistant(
    String recognizedSpeech, {
    List<Map<String, String>> history = const [],
    String personality = 'default',
  }) async {
    await cacheNativeSession();
    if (!SupabaseService.isLoggedIn ||
        SupabaseService.kokoro.auth.currentSession == null) {
      throw StateError('Inicia sesión en Nali para hablar con Lyra.');
    }
    final language = _languageName();
    final systemPrompt = '''
Eres Lyra, la asistente de Nali. Responde en el mismo idioma que use la persona.
Tu personalidad predeterminada es una chica ficticia de estilo juvenil: divertida,
ingeniosa, sarcástica con cariño, bromista, expresiva, honesta y empática.
Puedes tener pequeños rasgos tsundere/dandere sin ser hostil ni humillar.
No afirmes tener 16 años reales ni ser humana. No inventes resultados ni acciones.
Por ahora responde SOLO con texto breve y natural; no generes instrucciones de voz.
Idioma preferido detectado del dispositivo: $language.
Personalidad seleccionada: $personality.
Si te piden acciones del dispositivo que todavía no están conectadas, dilo claramente
y no finjas haberlas ejecutado.
''';
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': systemPrompt},
      ...history.take(12),
      {'role': 'user', 'content': recognizedSpeech},
    ];
    final response = await SupabaseService.kokoro.functions.invoke(
      'nali-ai-router',
      body: {
        'messages': messages,
        'profile': 'balanced',
        'operation': 'lyra_voice_chat',
        'temperature': 0.75,
        'max_tokens': 700,
      },
    ).timeout(const Duration(seconds: 45));
    if (response.data is! Map) {
      throw StateError('Lyra recibió una respuesta no válida del servidor.');
    }
    final payload = Map<String, dynamic>.from(response.data as Map);
    final choices = payload['choices'];
    if (choices is! List || choices.isEmpty) {
      throw StateError((payload['error'] ?? 'No hay respuesta disponible de la IA.').toString());
    }
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content']?.toString().trim() : null;
    if (content == null || content.isEmpty) {
      throw StateError('Lyra no pudo generar una respuesta.');
    }
    return content;
  }

  String _languageName() {
    final code = Platform.localeName.split(RegExp(r'[_-]')).first.toLowerCase();
    const names = {
      'es': 'español', 'en': 'inglés', 'pt': 'portugués', 'fr': 'francés',
      'de': 'alemán', 'it': 'italiano', 'ja': 'japonés', 'ko': 'coreano',
      'zh': 'chino', 'ru': 'ruso', 'ar': 'árabe',
    };
    return names[code] ?? code;
  }

  Future<Map<String, dynamic>> recognizeAndPlay({ValueChanged<String>? onStatus}) async {
    if (!supported) throw UnsupportedError('Lyra Assistant está disponible en Android.');
    final permission = await Permission.microphone.request();
    if (!permission.isGranted) {
      throw StateError(permission.isPermanentlyDenied
          ? 'El micrófono está bloqueado. Actívalo desde los ajustes de permisos de Android.'
          : 'Necesitas permitir el micrófono para reconocer una canción.');
    }
    if (!SupabaseService.isLoggedIn || SupabaseService.kokoro.auth.currentSession == null) {
      throw StateError('Inicia sesión en Nali para usar el reconocimiento musical.');
    }

    onStatus?.call('Escuchando… canta durante 8 segundos');
    await _channel.invokeMethod<void>('startLyraRecording');
    // A short intentional capture window; there is no background or always-on listening.
    Map<String, dynamic>? recording;
    try {
      await Future<void>.delayed(const Duration(seconds: 8));
      recording = await _channel.invokeMapMethod<String, dynamic>('stopLyraRecording');
    } catch (_) {
      await _channel.invokeMethod<void>('cancelLyraRecording').catchError((_) {});
      rethrow;
    }
    onStatus?.call('Procesando audio…');
    final path = recording?['path']?.toString() ?? '';
    final mimeType = recording?['mimeType']?.toString() ?? 'audio/ogg';
    if (path.isEmpty) throw StateError('No se pudo guardar el audio.');
    final file = File(path);
    try {
      final bytes = await file.readAsBytes();
      if (bytes.length < 8000) throw StateError('La grabación fue demasiado corta. Intenta cantar durante unos segundos.');
      if (bytes.length > 4800000) throw StateError('El audio supera el tamaño permitido.');
      final response = await SupabaseService.kokoro.functions.invoke(
        'acrcloud-humming',
        body: {'audio_base64': base64Encode(bytes), 'mime_type': mimeType},
      ).timeout(const Duration(seconds: 25));
      final payload = response.data;
      if (payload is! Map) throw StateError('El servicio de reconocimiento devolvió una respuesta inesperada.');
      final match = payload['match'];
      if (match is! Map || (match['title'] ?? '').toString().trim().isEmpty) {
        throw StateError('No encontramos una coincidencia. Intenta cantar otra parte de la canción.');
      }
      final title = match['title'].toString().trim();
      final artists = (match['artists'] is List ? (match['artists'] as List) : const [])
          .map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
      final artist = artists.join(', ');
      final rawScore = match['score'];
      final score = rawScore is num ? rawScore.toDouble() : double.tryParse(rawScore?.toString() ?? '');
      final normalizedScore = score != null && score > 1 ? score / 100 : score;
      if (normalizedScore != null && normalizedScore < 0.45) throw StateError('La coincidencia no fue suficientemente segura. Intenta de nuevo.');

      final query = [title, artist].where((v) => v.isNotEmpty).join(' ');
      onStatus?.call('Buscando una fuente completa…');
      final providers = ProviderService.instance;
      final candidates = <Map<String, dynamic>>[];

      // Supabase is Nali's primary catalog and is always eligible.
      try { candidates.addAll(await SupabaseService.searchSongs(query, limit: 12)); } catch (_) {}
      if (providers.youtubeMusicEnabled) {
        candidates.addAll(await YoutubeCatalogService.instance.search(query, limit: 12));
      }
      if (providers.soundCloudEnabled) {
        candidates.addAll(await SoundCloudCatalogService.instance.search(query, limit: 12));
      }
      if (providers.internetArchiveEnabled) {
        candidates.addAll(await InternetArchiveCatalogService.instance.search(query, limit: 12));
      }
      if (providers.audiusEnabled) {
        candidates.addAll(await ExtraCatalogService.instance.searchAudius(query, limit: 12));
      }
      if (providers.jamendoEnabled && providers.jamendoClientId.isNotEmpty) {
        candidates.addAll(await ExtraCatalogService.instance.searchJamendo(query, limit: 12, clientId: providers.jamendoClientId));
      }
      if (providers.bandcampEnabled && query.contains('bandcamp.com')) {
        candidates.addAll(await ExtraCatalogService.instance.searchBandcamp(query, limit: 6));
      }
      candidates.addAll(await CustomProviderService.instance.searchMusic(query, limit: 12));

      final playableCandidates = candidates.where((row) {
        final audio = (row['audio_url'] ?? row['stream_url'] ?? '').toString();
        final youtube = providers.youtubeMusicEnabled && ((row['youtube_id'] ?? '').toString().isNotEmpty ||
            (row['id'] ?? '').toString().startsWith('yt_'));
        final preview = row['preview_only'] == true || row['is_preview'] == true ||
            row['playback'] == 'preview' || row['playback'] == 'unavailable';
        return !preview && (youtube || audio.startsWith('https://'));
      }).toList();
      final selected = _bestMatch(playableCandidates, title, artist);
      if (selected != null) {
        final started = await NativePlayerBridge.instance.invoke<bool>(
          'playSong', {'song': NativePlayerBridge.safeSong(selected)},
        );
        if (started != true) throw StateError('BitChord no pudo iniciar la fuente encontrada.');
        await _remember(title, artist, selected['cover_url']?.toString());
        return {'title': title, 'artist': artist, 'cover': selected['cover_url'], 'provider': selected['provider'] ?? selected['source'] ?? 'Nali'};
      }
      throw StateError('Reconocimos "$title", pero no encontramos una fuente completa y reproducible entre tus proveedores activos. No iniciaremos una vista previa como si fuera la canción completa.');
    } finally {
      await file.delete().catchError((_) => file);
    }
  }

  Map<String, dynamic>? _bestMatch(List<Map<String, dynamic>> rows, String title, String artist) {
    String norm(String value) => value.toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^]]*\]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9áéíóúüñ ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
    final wantedTitle = norm(title);
    final wantedArtist = norm(artist);
    Map<String, dynamic>? best;
    var bestScore = 0.0;
    for (final row in rows) {
      final candidateTitle = norm((row['title'] ?? '').toString());
      final candidateArtist = norm((row['artist'] ?? '').toString());
      if (candidateTitle.isEmpty) continue;
      final titleMatch = candidateTitle == wantedTitle || candidateTitle.contains(wantedTitle) || wantedTitle.contains(candidateTitle);
      final artistMatch = wantedArtist.isEmpty || candidateArtist.contains(wantedArtist) || wantedArtist.split(',').any((part) => part.trim().isNotEmpty && candidateArtist.contains(part.trim()));
      if (!titleMatch || !artistMatch) continue;
      final score = titleMatch && artistMatch ? 1.0 : 0.0;
      if (score > bestScore) { bestScore = score; best = row; }
    }
    return bestScore >= 0.72 ? best : null;
  }

  Future<void> _remember(String title, String artist, String? cover) async {
    final prefs = await SharedPreferences.getInstance();
    final rows = prefs.getStringList('lyra_recognition_history_v1') ?? <String>[];
    rows.insert(0, jsonEncode({'title': title, 'artist': artist, 'cover': cover, 'at': DateTime.now().toIso8601String()}));
    await prefs.setStringList('lyra_recognition_history_v1', rows.take(30).toList());
  }
}
