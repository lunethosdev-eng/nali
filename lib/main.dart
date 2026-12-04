import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/supabase_service.dart';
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
import 'package:nali/screens/admin_screen.dart';
import 'package:nali/screens/settings_screen.dart';
import 'package:nali/screens/mix_editor_screen.dart';
import 'package:nali/screens/player_layout_editor_screen.dart'
    show PlayerLayoutEditorScreen;
import 'package:nali/screens/playlists_screen.dart';
import 'package:nali/screens/playlist_defaults_screen.dart';
import 'package:nali/screens/wrap_screen.dart';
import 'package:nali/screens/local_import_screen.dart';
import 'package:nali/screens/notifications_screen.dart';
import 'package:nali/services/font_manager_service.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/screens/playlist_detail_screen.dart';

final GlobalKey<NavigatorState> _naliNavigatorKey = GlobalKey<NavigatorState>();

late Future<void> _appBootstrap;

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  _appBootstrap = _initializeAppServices();
  runApp(const NaliApp());
}

Future<void> _initializeAppServices() async {
  try {
    await SupabaseService.init().timeout(const Duration(seconds: 20));
  } catch (error, stack) {
    // En web, un TypeError de interop no debe dejar la app en pantalla negra:
    // reintentamos una vez y si falla, dejamos continuar (auth no estará listo).
    debugPrint('Nali Supabase init error: $error\n$stack');
    try {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await SupabaseService.init().timeout(const Duration(seconds: 15));
    } catch (error2, stack2) {
      debugPrint('Nali Supabase init retry failed: $error2\n$stack2');
      if (!kIsWeb) {
        Error.throwWithStackTrace(
          StateError('Supabase.initialize no pudo completarse: $error2'),
          stack2,
        );
      }
    }
  }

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

  // Resolve the singleton inside the guarded callback. Evaluating the method
  // tear-off before calling optional() allowed a synchronous plugin/type error
  // in AudioPlayer's constructor to escape the guard and abort Web startup.
  await optional('player-session', () => PlayerController.instance.restoreSession());

  await Future.wait([
    optional('local-music', () => LocalMusicService.instance.load()),
    optional('notifications', () => NotificationService.instance.load()),
    if (kIsWeb)
      Future<void>.value()
    else ...[
      optional('local-push', () => LocalPushService.instance.init()),
      optional('fcm', () => FcmService.instance.init()),
    ],
  ]);

  // refreshFromFollows devuelve Future<int>.
  // El manejador de errores también debe devolver un int.
  // Defer singleton construction too: a synchronous plugin initialization
  // failure must not escape from an unawaited expression during app startup.
  unawaited(Future<void>.microtask(() async {
    try {
      await NotificationService.instance.refreshFromFollows();
    } catch (error, stack) {
      debugPrint('Nali startup [followed releases]: $error\n$stack');
    }
  }));

  // Android Media3 mantiene la única MediaSession nativa.
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS)) {
    await optional('media-audio-service', initMediaAudioService);
  }

  // setSystemUIOverlayStyle devuelve void: no debe llevar await.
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

          if (NativePlayerBridge.instance.supported) {
            await NativePlayerBridge.instance.invoke('openNativePlayer');
          } else {
            navigator.pushNamed('/player', arguments: song);
          }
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

        final label = switch (link.kind) {
          'profile' =>
            'El perfil compartido todavía no tiene una pantalla pública Flutter conectada.',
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
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xfffc3c44),
            brightness: Brightness.light,
          ),
          fontFamily: SettingsService.instance.fontFamily,
          scaffoldBackgroundColor: const Color(0xfff5f5f7),
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xfffc3c44),
            brightness: Brightness.dark,
          ),
          fontFamily: SettingsService.instance.fontFamily,
          scaffoldBackgroundColor: const Color.fromARGB(255, 12, 12, 14),
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
        ),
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
        routes: {
          '/boot': (context) => const _BootGate(),
          '/welcome': (context) => const WelcomeScreen(),
          '/wrapped': (context) => const WrappedScreen(),
          '/auth': (context) => const AuthScreen(),
          '/list_test': (context) => ListTest(),
          '/firstpage': (context) => FirstPage(),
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
          '/profile_edit': (context) => const ProfileEditScreen(),
          '/admin': (context) => const AdminScreen(),
          '/settings': (context) => const SettingsScreen(),
          '/mix': (context) => const MixEditorScreen(),
          '/player_editor': (context) =>
              const PlayerLayoutEditorScreen(),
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

            if (NativePlayerBridge.instance.supported) {
              return SlideUpPageRoute<void>(
                page: _NativePlayerHandoff(song: song),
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

class _NativePlayerHandoff extends StatefulWidget {
  final Map<String, dynamic> song;

  const _NativePlayerHandoff({required this.song});

  @override
  State<_NativePlayerHandoff> createState() =>
      _NativePlayerHandoffState();
}

class _NativePlayerHandoffState extends State<_NativePlayerHandoff> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    try {
      if (widget.song.isNotEmpty) {
        await PlayerController.instance.playSong(
          widget.song,
          forceRestart: true,
        );
      }

      await NativePlayerBridge.instance.invoke<bool>('openNativePlayer');

      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _retryNative() async {
    try {
      setState(() => _error = null);
      await NativePlayerBridge.instance.invoke<bool>('openNativePlayer');
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0C0C0E),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.music_note_rounded,
                  color: Color(0xfffc3c44),
                  size: 38,
                ),
                const SizedBox(height: 12),
                Text(
                  _error == null
                      ? 'Abriendo BitChord Now Playing…'
                      : 'No se pudo abrir BitChord',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _retryNative,
                    child: const Text(
                      'Intentar abrir BitChord de nuevo',
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 16),
                  const CircularProgressIndicator(
                    color: Color(0xfffc3c44),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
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

      try {
        await WrappedNotification.maybeNotifyCountdown();

        if (await WrappedScheduleService.instance
            .shouldForceShowOnLaunch()) {
          if (!mounted) return;
          Navigator.pushReplacementNamed(context, '/wrapped');
          return;
        }
      } catch (_) {}

      if (!seen) {
        Navigator.pushReplacementNamed(context, '/welcome');
        return;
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
        });
        return;
      }

      Navigator.pushReplacementNamed(
        context,
        SupabaseService.isLoggedIn ? '/firstpage' : '/auth',
      );
    } catch (e, stack) {
      debugPrint('BootGate error: $e\n$stack');
      if (!mounted) return;
      // Preferir entrar a welcome/auth antes que quedarse en error permanente.
      try {
        Navigator.pushReplacementNamed(context, '/welcome');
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
