import 'package:nali/widgets/context_menu.dart';
import 'package:nali/screens/onboarding_screen.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/theme/nali_expressive.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/provider_service.dart' show ProviderService;
import 'package:nali/services/custom_provider_service.dart';
import 'package:nali/services/discord_connector_service.dart';
import 'package:nali/services/account_sessions_service.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/spotify_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/local_music_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/media_audio_handler.dart';
import 'package:app_links/app_links.dart';
import 'package:nali/screens/auth_screen.dart';
import 'package:nali/screens/password_recovery_screen.dart';
import 'package:nali/screens/welcome_screen.dart';
import 'package:nali/screens/wrapped_screen.dart';
import 'package:nali/services/wrapped_schedule_service.dart';
import 'package:nali/services/wrapped_notification.dart';
import 'package:nali/services/local_push_service.dart';
import 'package:nali/services/fcm_service.dart';
import 'package:nali/Bottom%20NavBar/bottom_nav.dart';
import 'package:nali/pages/list.dart';
import 'package:nali/pages/album_page.dart';
import 'package:nali/pages/artist_list.dart' show ArtistList;
import 'package:nali/pages/artist_page.dart' show ArtistPage;
import 'package:nali/pages/browse_page.dart';
import 'package:nali/pages/home_page.dart';
import 'package:nali/pages/music_list.dart';
import 'package:nali/pages/music_player.dart';
import 'package:nali/pages/radio.dart';
import 'package:nali/pages/dj_player_page.dart';
import 'package:nali/pages/search_page.dart';
import 'package:nali/pages/library_page.dart';
import 'package:nali/screens/profile_edit_screen.dart' show ProfileEditScreen;
import 'package:nali/screens/profile_layout_editor_screen.dart';
import 'package:nali/screens/profile_view_screen.dart' show ProfileViewScreen;
import 'package:nali/screens/admin_screen.dart';
import 'package:nali/screens/settings_screen.dart';
import 'package:nali/screens/mix_editor_screen.dart';
import 'package:nali/screens/playlists_screen.dart';
import 'package:nali/screens/playlist_defaults_screen.dart';
import 'package:nali/screens/wrap_screen.dart';
import 'package:nali/screens/local_import_screen.dart';
import 'package:nali/screens/notifications_screen.dart';
import 'package:nali/services/font_manager_service.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/screens/playlist_detail_screen.dart';
import 'package:nali/widgets/liquid_glass.dart';

final GlobalKey<NavigatorState> _naliNavigatorKey = GlobalKey<NavigatorState>();

late Future<void> _appBootstrap;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  trackMenuAnchor();
  LiquidGlassShader.load();

  _appBootstrap = _initializeAppServices();
  runApp(const NaliApp());
}

Future<void> _initializeAppServices() async {
  // Authentication is the only service required to decide the first screen.
  // Do not hold the first frame while providers, notifications, audio, or
  // local device integrations initialize (some of them show OS permission UI).
  try {
    await SupabaseService.init().timeout(const Duration(seconds: 20));
  } catch (error, stack) {
    debugPrint('Nali Supabase init error: $error\n$stack');
    try {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await SupabaseService.init().timeout(const Duration(seconds: 15));
    } catch (error2, stack2) {
      debugPrint('Nali Supabase init retry failed: $error2\n$stack2');
      if (!kIsWeb) {
        // Reject bootstrap so BootGate routes to the auth UI. The auth page
        // remains visible and can report backend availability on sign-in.
        Error.throwWithStackTrace(
          StateError('Supabase.initialize no pudo completarse: $error2'),
          stack2,
        );
      }
    }
  }

  // Start non-critical services after the app can render its auth screen.
  unawaited(Future<void>.delayed(Duration.zero, _initializeBackgroundServices));
}

Future<void> _initializeBackgroundServices() async {
  Future<void> optional(String name, Future<void> Function() task) async {
    try {
      await task().timeout(const Duration(seconds: 6));
    } catch (error, stack) {
      debugPrint('Nali startup [$name] skipped: $error\n$stack');
    }
  }

  await optional('settings', () => SettingsService.instance.load());

  if (NativePlayerBridge.instance.supported) {
    await optional('picture-in-picture', () async {
      await NativePlayerBridge.instance.invoke<bool>(
        'setPipEnabled',
        {'enabled': SettingsService.instance.pictureInPictureEnabled},
      );
    });
  }

  await Future.wait([
    optional('providers', () => ProviderService.instance.load()),
    optional('custom-providers', () => CustomProviderService.instance.load()),
    optional('discord', () => DiscordConnectorService.instance.load()),
    optional('font', () => FontManagerService.instance.applySavedFont()),
    optional('listening-history', () => ListeningHistory.instance.load()),
  ]);

  await optional('player-session', () => PlayerController.instance.restoreSession());

  await Future.wait([
    optional('local-music', () => LocalMusicService.instance.load()),
    optional('notifications', () => NotificationService.instance.load()),
    if (kIsWeb)
      Future<void>.value()
    else ...[
      // This may display Android's notification permission dialog. It must
      // never block the first auth frame or the boot navigation.
      optional('local-push', () => LocalPushService.instance.init()),
      optional('fcm', () => FcmService.instance.init()),
    ],
  ]);

  unawaited(Future<void>.microtask(() async {
    try {
      await NotificationService.instance.refreshFromFollows();
    } catch (error, stack) {
      debugPrint('Nali startup [followed releases]: $error\n$stack');
    }
  }));

  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS)) {
    await optional('media-audio-service', initMediaAudioService);
  }

  await optional('system-ui-style', () async {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );
  });
}

class NaliApp extends StatefulWidget {
  const NaliApp({super.key});

  @override
  State<NaliApp> createState() => _NaliAppState();
}

class _NaliAppState extends State<NaliApp> {
  StreamSubscription<Uri>? _linkSubscription;
  StreamSubscription<AuthState>? _authSubscription;
  bool _recoveryRouteOpened = false;
  final Set<String> _handledLinks = <String>{};

  @override
  void initState() {
    super.initState();
    FcmService.instance.attachNavigatorKey(_naliNavigatorKey);
    _listenIncomingLinks();

    _appBootstrap.then((_) {
      if (mounted) _listenAuthChanges();
    }).catchError((Object error) {
      debugPrint('Nali startup failed before auth listener: $error');
    });
  }


  void _listenAuthChanges() {
    _authSubscription =
        SupabaseService.kokoro.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn) {
        // Enlace abierto sin sesión: continuar después del login.
        Future<void>.delayed(const Duration(seconds: 1), _finishBoot);
      }

      if (data.event == AuthChangeEvent.signedIn ||
          data.event == AuthChangeEvent.tokenRefreshed) {
        unawaited(
          AccountSessionsService.instance.saveCurrent().catchError(
            (Object e) => debugPrint('Account session save: $e'),
          ),
        );
      }

      if (data.event == AuthChangeEvent.passwordRecovery &&
          !_recoveryRouteOpened) {
        _recoveryRouteOpened = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final nav = _naliNavigatorKey.currentState;
          if (nav != null) {
            nav
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PasswordRecoveryScreen(),
                  ),
                )
                .then((_) => _recoveryRouteOpened = false);
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }

  void _listenIncomingLinks() {
    if (!kIsWeb) {
      final appLinks = AppLinks();

      _linkSubscription = appLinks.uriLinkStream.listen(
        _handleIncomingUri,
        onError: (Object error) =>
            debugPrint('Nali incoming link: $error'),
      );

      unawaited(
        appLinks.getInitialLink().then((uri) {
          if (uri != null) _handleIncomingUri(uri);
        }).catchError((Object error) {
          debugPrint('Nali initial link: $error');
        }),
      );
    } else if (Uri.base.fragment.startsWith('/')) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _handleIncomingUri(Uri.base),
      );
    }
  }

  Future<void> _handleIncomingUri(Uri uri) async {
    try {
      await _appBootstrap;
    } catch (error) {
      debugPrint(
        'Nali incoming link ignored before startup completed: $error',
      );
      return;
    }

    if (uri.scheme == 'pokke' || uri.scheme == 'nali') {
      final handled = await SpotifyService.instance.handleIncomingLink(uri);
      if (handled) return;
    }

    final link = NaliSharedLink.parse(uri);
    if (link == null || !_handledLinks.add(uri.toString())) return;

    // Esperar a que _BootGate termine; si no, su pushReplacement
    // reemplaza la pantalla que abre el enlace.
    await _bootDone.future;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final navigator = _naliNavigatorKey.currentState;
      if (navigator == null) return;

      try {
        if (link.kind == 'song' || link.kind == 'lyrics') {
          var row = await SupabaseService.ukiyo
              .from('songs')
              .select()
              .eq('id', link.id)
              .maybeSingle();

          row ??= await SupabaseService.ukiyo
              .from('songs')
              .select()
              .eq('youtube_id', link.id)
              .maybeSingle();

          if (row == null) {
            throw StateError('La canción ya no está disponible.');
          }

          final song = Map<String, dynamic>.from(row);

          await PlayerController.instance.playSong(
            song,
            forceRestart: true,
          );

          if (link.kind == 'lyrics' && link.start != null) {
            await PlayerController.instance.seekTo(
              Duration(seconds: link.start!),
            );
          }

          navigator.pushNamed('/player', arguments: song);
          return;
        }

        if (link.kind == 'playlist') {
          final row = await SupabaseService.kokoro
              .from('playlists')
              .select()
              .eq('id', link.id)
              .maybeSingle();

          if (row == null) {
            throw StateError('La playlist ya no está disponible.');
          }

          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => PlaylistDetailScreen(
                playlist: Map<String, dynamic>.from(row),
              ),
            ),
          );
          return;
        }

        if (link.kind == 'profile') {
          navigator.push(MaterialPageRoute<void>(
            builder: (_) => ProfileViewScreen(userId: link.id),
          ));
          return;
        }

        final label = switch (link.kind) {
          'artist' =>
            'El identificador de artista todavía no tiene un repositorio público conectado.',
          'album' =>
            'El identificador de álbum todavía no tiene un repositorio público conectado.',
          _ => 'Este enlace de Nali no es compatible o está incompleto.',
        };

        ScaffoldMessenger.of(navigator.context).showSnackBar(
          SnackBar(content: Text(label)),
        );
      } catch (error) {
        final context = navigator.context;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.toString().replaceFirst('Bad state: ', ''),
            ),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsService.instance,
      builder: (context, _) => MaterialApp(
        navigatorKey: _naliNavigatorKey,
        title: 'Nali',
        theme: naliExpressive(ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xfffc3c44),
            brightness: Brightness.light,
          ),
          fontFamily: SettingsService.instance.fontFamily,
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
            TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          }),
          scaffoldBackgroundColor: const Color(0xfff5f5f7),
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
        )),
        darkTheme: naliExpressive(ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xfffc3c44),
            brightness: Brightness.dark,
          ),
          fontFamily: SettingsService.instance.fontFamily,
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
            TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          }),
          scaffoldBackgroundColor: const Color.fromARGB(255, 12, 12, 14),
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
        )),
        themeMode: switch (SettingsService.instance.themeModePreference) {
          'light' => ThemeMode.light,
          'system' => ThemeMode.system,
          _ => ThemeMode.dark,
        },
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          final media = MediaQuery.of(context);

          Widget content = MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(
                SettingsService.instance.textScale
                    .clamp(0.85, 1.35)
                    .toDouble(),
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          );

          final platform = defaultTargetPlatform;
          final desktopPlatform =
              platform == TargetPlatform.windows ||
              platform == TargetPlatform.linux ||
              platform == TargetPlatform.macOS;
          final desktopWeb = kIsWeb && media.size.width >= 900;

          if (desktopPlatform || desktopWeb) {
            content = CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.space): () {
                  unawaited(PlayerController.instance.toggle());
                },
                const SingleActivator(
                  LogicalKeyboardKey.arrowRight,
                  control: true,
                ): () {
                  unawaited(
                    PlayerController.instance.playNextInQueue(),
                  );
                },
                const SingleActivator(
                  LogicalKeyboardKey.arrowLeft,
                  control: true,
                ): () {
                  unawaited(
                    PlayerController.instance.playPreviousInQueue(),
                  );
                },
                const SingleActivator(
                  LogicalKeyboardKey.arrowRight,
                  shift: true,
                ): () {
                  final pc = PlayerController.instance;
                  final target =
                      pc.position + const Duration(seconds: 10);
                  final end = pc.duration;
                  unawaited(
                    pc.seekTo(
                      end > Duration.zero && target > end ? end : target,
                    ),
                  );
                },
                const SingleActivator(
                  LogicalKeyboardKey.arrowLeft,
                  shift: true,
                ): () {
                  final pc = PlayerController.instance;
                  final target =
                      pc.position - const Duration(seconds: 10);
                  unawaited(
                    pc.seekTo(
                      target < Duration.zero ? Duration.zero : target,
                    ),
                  );
                },
              },
              child: Focus(autofocus: true, child: content),
            );
          }

          return content;
        },
        initialRoute: '/boot',
        // Un enlace compartido (#/song/ID) llega como ruta inicial y no existe
        // en `routes`: sin esto la pantalla queda en negro. Siempre arrancamos
        // en /boot y _handleIncomingUri abre el contenido después.
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/boot'),
            builder: (_) => const _BootGate(),
          ),
        ],
        routes: {
          '/boot': (context) => const _BootGate(),
          '/welcome': (context) => const WelcomeScreen(),
          '/wrapped': (context) => const WrappedScreen(),
          '/auth': (context) => const AuthScreen(),
          '/list_test': (context) => ListTest(),
          '/firstpage': (context) {
            final user = SupabaseService.currentUser;
            final created = DateTime.tryParse(user?.createdAt ?? '');
            final isNew = created != null && DateTime.now().difference(created).inHours < 24;
            return isNew && user?.userMetadata?['onboarded'] != true ? const OnboardingScreen() : FirstPage();
          },
          '/browse': (context) => BrowsePage(),
          '/radio': (context) => RadioPage(),
          '/dj': (context) => const DjPlayerPage(),
          '/library': (context) => LibraryPage(),
          '/search': (context) => SearchPage(),
          '/home': (context) => HomePage(),
          '/album': (context) => AlbumPage(),
          '/artist': (context) => ArtistPage(),
          '/artistlist': (context) => ArtistList(),
          '/musiclist': (context) => MusicList(),
          '/profile': (context) => const ProfileViewScreen(),
          '/profile_edit': (context) => const ProfileEditScreen(),
          '/profile_layout': (context) => const ProfileLayoutEditorScreen(),
          '/admin': (context) => const AdminScreen(),
          '/settings': (context) => const SettingsScreen(),
          '/mix': (context) => const MixEditorScreen(),
          '/playlists': (context) => const PlaylistsScreen(),
          '/playlist_defaults': (context) =>
              const PlaylistDefaultsScreen(),
          '/wrap': (context) => const WrapScreen(),
          '/local_import': (context) => const LocalImportScreen(),
          '/notifications': (context) => const NotificationsScreen(),
        },
        onGenerateRoute: (settings) {
          if (settings.name == '/player') {
            final args = settings.arguments;
            final song = args is Map<String, dynamic>
                ? args
                : <String, dynamic>{};
            // Prefer native BitChord full player on Android when available.
            // Falls back to Flutter MusicPlayer if the activity cannot open.
            if (NativePlayerBridge.instance.supported) {
              // Solo el reproductor nativo; el de Flutter queda de respaldo.
              return PageRouteBuilder(
                opaque: false,
                pageBuilder: (_, __, ___) => _NativePlayerGate(song: song),
              );
            }
            return MusicPlayer.route(song);
          }
          return null;
        },
      ),
    );
  }
}


class _NativePlayerGate extends StatefulWidget {
  const _NativePlayerGate({required this.song});
  final Map<String, dynamic> song;
  @override
  State<_NativePlayerGate> createState() => _NativePlayerGateState();
}

class _NativePlayerGateState extends State<_NativePlayerGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var opened = false;
      try {
        opened = await NativePlayerBridge.instance.invoke<bool>('openNativePlayer') == true;
      } catch (_) {}
      if (!mounted) return;
      if (opened) {
        Navigator.pop(context);
      } else {
        Navigator.pushReplacement(context, MusicPlayer.route(widget.song));
      }
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class SlideUpPageRoute<T> extends PageRouteBuilder<T> {
  final Widget page;

  SlideUpPageRoute({required this.page})
      : super(
          pageBuilder: (_, __, ___) => page,
          transitionsBuilder: (_, anim, __, child) {
            final curved = CurvedAnimation(
              parent: anim,
              curve: Curves.easeOutCubic,
            );

            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(
                opacity: curved,
                child: child,
              ),
            );
          },
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 320),
        );
}

final Completer<void> _bootDone = Completer<void>();

void _finishBoot() {
  if (!_bootDone.isCompleted) _bootDone.complete();
}

class _BootGate extends StatefulWidget {
  const _BootGate();

  @override
  State<_BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<_BootGate> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  void _enter(BuildContext context, String route) {
    Navigator.pushReplacementNamed(context, route);
    if (route == '/firstpage') _finishBoot();
  }

  Future<void> _go() async {
    if (mounted && _error != null) {
      setState(() => _error = null);
    }

    try {
      await _appBootstrap.timeout(const Duration(seconds: 45));

      if (!mounted) return;

      final p = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));

      final seenValue = p.get('welcome_seen');
      final seen =
          seenValue == true || seenValue == 'true' || seenValue == 1;

      if (!mounted) return;

      // The first-run welcome must not intercept the required login flow.
      // Existing sessions still enter the app normally; new users go to auth.
      if (!seen) {
        await p.setBool('welcome_seen', true);
      }

      final pendingValue = p.get('nali_pending_route');
      final pending =
          pendingValue is String ? pendingValue : null;

      if (pending != null && pending.isNotEmpty) {
        await p.remove('nali_pending_route');

        if (!mounted) return;

        Navigator.pushReplacementNamed(
          context,
          SupabaseService.isLoggedIn ? '/firstpage' : '/auth',
        );

        WidgetsBinding.instance.addPostFrameCallback((_) {
          _naliNavigatorKey.currentState?.pushNamed(pending);
          if (SupabaseService.isLoggedIn) _finishBoot();
        });
        return;
      }

      _enter(
        context,
        SupabaseService.isLoggedIn ? '/firstpage' : '/auth',
      );
    } catch (e, stack) {
      debugPrint('BootGate error: $e\n$stack');
      if (!mounted) return;
      // Preferir entrar a welcome/auth antes que quedarse en error permanente.
      try {
        _enter(context, '/auth');
        return;
      } catch (_) {
        setState(() => _error = 'No se pudo iniciar Nali: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050507),
      body: Center(
        child: _error == null
            ? const CircularProgressIndicator(
                color: Color(0xfffc3c44),
              )
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Error al iniciar',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      _error!,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'El inicio se detuvo por un error interno. Recarga la página; si persiste, comparte el mensaje y la consola del navegador.',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _go,
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
