import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/services/local_push_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/social_e2ee_service.dart';
import 'package:nali/screens/private_call_screen.dart';

/// Handler de mensajes en background / terminated (top-level, obligatorio).
@pragma('vm:entry-point')
Future<void> naliFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  debugPrint('FCM background: ${message.messageId} ${message.notification?.title}');
  if (message.data['type']?.toString() == 'e2ee_sync_request') {
    try {
      try {
        Supabase.instance.client;
      } catch (_) {
        await Supabase.initialize(
          url: SupabaseService.kokoroUrl,
          publishableKey: SupabaseService.kokoroAnonKey,
        );
      }
      await SocialE2eeService.instance.syncKnownConversationKeys(requestPeers: false);
    } catch (e) {
      debugPrint('E2EE background key sync deferred: $e');
    }
    return;
  }
  try {
    await LocalPushService.instance.init();
    if (message.data['type']?.toString() == 'private_call') {
      if (defaultTargetPlatform == TargetPlatform.android) return; // Native FCM service owns Android full-screen call UI.
      final callId = message.data['call_id']?.toString() ?? '';
      if (callId.isNotEmpty) {
        await LocalPushService.instance.showIncomingCall(
          callId: callId,
          title: message.data['title']?.toString() ?? 'Llamada entrante',
          body: message.data['body']?.toString() ?? 'Toca para responder en Nali.',
          video: message.data['media_type'] == 'video',
        );
      }
    } else if (message.notification != null) {
      await LocalPushService.instance.showNow(
        title: message.notification!.title ?? 'Nali',
        body: message.notification!.body ?? '',
      );
    }
  } catch (e) { debugPrint('FCM background notification: $e'); }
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

  // Resolve FirebaseMessaging only after Firebase.initializeApp() in init().
  // Eager construction here crashes NaliApp.initState when the navigator
  // key is attached before Firebase is initialized (and is not needed on Web).
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;
  String? token;
  bool ready = false;
  GlobalKey<NavigatorState>? _navigatorKey;
  final Set<String> _openingCalls = <String>{};
  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<AuthState>? _authSub;

  void attachNavigatorKey(GlobalKey<NavigatorState> key) {
    _navigatorKey = key;
    const MethodChannel('nali/native_call_intent').setMethodCallHandler((call) async {
      if (call.method == 'incomingCallAction') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final id = args['call_id']?.toString() ?? '';
        if (id.isNotEmpty) _openIncomingCall(id, initialAction: args['action']?.toString());
      }
    });
    // Incoming-call intents are Android/iOS only. In particular, do not
    // touch Firebase Messaging while the Web app is bootstrapping.
    if (kIsWeb) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumePendingCall().catchError((Object error, StackTrace stack) {
        debugPrint('Nali pending call restore failed: $error\\n$stack');
      }));
    });
  }

  Future<void> _consumePendingCall() async {
    final prefs = await SharedPreferences.getInstance();
    String? callId = prefs.getString('nali_pending_call_id');
    String? action;
    try {
      final native = prefs;
      callId ??= native.getString('nali_native_call_id');
      action = native.getString('nali_native_call_action');
      await native.remove('nali_native_call_id');
      await native.remove('nali_native_call_action');
    } catch (_) {}
    if (callId == null || callId.isEmpty) return;
    await prefs.remove('nali_pending_call_id');
    _openIncomingCall(callId, initialAction: action);
  }

  void _openIncomingCall(String callId, {String? initialAction}) {
    if (callId.isEmpty || !_openingCalls.add(callId)) return;
    final navigator = _navigatorKey?.currentState;
    if (navigator == null) {
      SharedPreferences.getInstance().then((prefs) async { await prefs.setString('nali_pending_call_id', callId); if (initialAction != null) await prefs.setString('nali_native_call_action', initialAction); });
      _openingCalls.remove(callId);
      return;
    }
    navigator.push(MaterialPageRoute(
      settings: const RouteSettings(name: '/incoming-call'),
      builder: (_) => IncomingPrivateCallScreen(callId: callId, initialAction: initialAction),
    )).whenComplete(() => _openingCalls.remove(callId));
  }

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
      debugPrint('FCM token registered.');
    }
    _authSub?.cancel();
    _authSub = SupabaseService.kokoro.auth.onAuthStateChange.listen((_) {
      final currentToken = token;
      if (currentToken != null) unawaited(_persistToken(currentToken));
    });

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
        await SupabaseService.kokoro.from('user_push_tokens').upsert({
          'user_id': user.id,
          'fcm_token': t,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'platform': defaultTargetPlatform.name,
        }, onConflict: 'user_id');
        // Keep a private token per installation so background E2EE requests
        // can wake every registered device, not just the last account token.
        await SocialE2eeService.instance.updateCurrentDevicePushToken(t);
      }
    } catch (e) {
      debugPrint('FCM save token to user_push_tokens: $e');
    }
  }

  void _onForeground(RemoteMessage message) {
    if (message.data['type']?.toString() == 'e2ee_sync_request') {
      unawaited(SocialE2eeService.instance.syncKnownConversationKeys(requestPeers: false));
      return;
    }
    if (message.data['type']?.toString() == 'private_call') {
      final callId = message.data['call_id']?.toString() ?? '';
      if (callId.isNotEmpty) {
        unawaited(LocalPushService.instance.showIncomingCall(callId: callId, title: message.notification?.title ?? 'Llamada entrante', body: message.notification?.body ?? 'Toca para responder en Nali.', video: message.data['media_type'] == 'video'));
      }
      // Foreground call invitations are handled by the live Supabase channel
      // in SocialHub. The OS push is only used when the app is backgrounded.
      return;
    }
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
    if (message.data['type']?.toString() == 'private_call') {
      final callId = message.data['call_id']?.toString() ?? '';
      if (callId.isNotEmpty) _openIncomingCall(callId);
      return;
    }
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
    _authSub?.cancel();
  }
}
