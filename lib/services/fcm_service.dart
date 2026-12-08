import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/local_push_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/supabase_service.dart';

/// Handler de mensajes en background / terminated (top-level, obligatorio).
@pragma('vm:entry-point')
Future<void> naliFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  debugPrint('FCM background: ${message.messageId} ${message.notification?.title}');
}

/// Firebase Cloud Messaging para Nali.
///
/// Requiere:
/// 1. Proyecto en Firebase Console (Android package `com.pokke.app`)
/// 2. Archivo `android/app/google-services.json`
/// 3. (iOS) `ios/Runner/GoogleService-Info.plist` + APNs
///
/// Si Firebase no está configurado, `init()` falla en silencio y
/// el countdown sigue funcionando con notificaciones locales.
class FcmService {
  FcmService._();
  static final instance = FcmService._();

  static const _kToken = 'nali_fcm_token';
  static const topicWrapped = 'nali_wrapped';

  final _messaging = FirebaseMessaging.instance;
  String? token;
  bool ready = false;
  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<String>? _tokenSub;

  Future<void> init() async {
    if (kIsWeb) return;
    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint(
          'FcmService: Firebase.initializeApp falló (¿falta google-services.json?): $e');
      return;
    }

    FirebaseMessaging.onBackgroundMessage(naliFirebaseMessagingBackgroundHandler);

    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    debugPrint('FCM permission: ${settings.authorizationStatus}');

    // Android 13+ / iOS: sin permiso no hay push
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return;
    }

    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    token = await _messaging.getToken();
    if (token != null) {
      await _persistToken(token!);
      debugPrint('FCM token: ${token!.substring(0, 12)}…');
    }

    _tokenSub?.cancel();
    _tokenSub = _messaging.onTokenRefresh.listen((t) async {
      token = t;
      await _persistToken(t);
    });

    _fgSub?.cancel();
    _fgSub = FirebaseMessaging.onMessage.listen(_onForeground);

    FirebaseMessaging.onMessageOpenedApp.listen(_onOpened);

    // Cold start: app abierta desde notificación
    final initial = await _messaging.getInitialMessage();
    if (initial != null) {
      _onOpened(initial);
    }

    // Topic del Wrapped anual (broadcast a todos los suscritos)
    try {
      await _messaging.subscribeToTopic(topicWrapped);
    } catch (e) {
      debugPrint('FCM subscribe wrapped: $e');
    }

    ready = true;
  }

  Future<void> _persistToken(String t) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kToken, t);
    try {
      final user = SupabaseService.currentUser;
      if (user != null) {
        await SupabaseService.kokoro.from('profiles').update({
          'fcm_token': t,
          'fcm_updated_at': DateTime.now().toIso8601String(),
        }).eq('id', user.id);
      }
    } catch (e) {
      debugPrint('FCM save token to profiles: $e');
    }
  }

  void _onForeground(RemoteMessage message) {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'Nali';
    final body = message.notification?.body ??
        message.data['body']?.toString() ??
        '';
    NotificationService.instance.pushLocal(
      title: title,
      body: body,
      type: message.data['type']?.toString() ?? 'fcm',
      extra: Map<String, dynamic>.from(message.data),
    );
    // También mostrar banner OS en foreground
    LocalPushService.instance.showNow(title: title, body: body);
  }

  void _onOpened(RemoteMessage message) {
    debugPrint('FCM opened: ${message.data}');
    // Deep link opcional: data['route'] = '/wrapped'
    final route = message.data['route']?.toString();
    if (route != null && route.isNotEmpty) {
      // Guardar para que el boot / home lo consuma
      SharedPreferences.getInstance().then((p) {
        p.setString('nali_pending_route', route);
      });
    }
  }

  /// Suscribir / desuscribir topic de Wrapped.
  Future<void> setWrappedTopic(bool enabled) async {
    if (!ready) return;
    try {
      if (enabled) {
        await _messaging.subscribeToTopic(topicWrapped);
      } else {
        await _messaging.unsubscribeFromTopic(topicWrapped);
      }
    } catch (e) {
      debugPrint('FCM wrapped topic: $e');
    }
  }

  Future<String?> getSavedToken() async {
    if (token != null) return token;
    final p = await SharedPreferences.getInstance();
    return p.getString(_kToken);
  }

  /// Payload de ejemplo para enviar desde Firebase Console o tu backend:
  /// ```json
  /// {
  ///   "notification": { "title": "Nali Wrapped", "body": "Tu Wrapped 2026 ya está listo" },
  ///   "data": { "type": "wrapped", "route": "/wrapped" },
  ///   "topic": "nali_wrapped"
  /// }
  /// ```
  Map<String, dynamic> exampleWrappedPayload(int year) => {
        'notification': {
          'title': 'Nali Wrapped',
          'body': 'Tu Wrapped $year ya está listo. Ábrelo.',
        },
        'data': {
          'type': 'wrapped',
          'route': '/wrapped',
          'year': '$year',
        },
        'topic': topicWrapped,
      };

  void dispose() {
    _fgSub?.cancel();
    _tokenSub?.cancel();
  }
}
