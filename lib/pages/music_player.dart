import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/services.dart';
import 'package:nali/screens/mix_editor_screen.dart';
import 'package:nali/screens/playlist_detail_screen.dart';
import 'package:nali/services/ai_service.dart';
import 'package:nali/services/artist_image_service.dart';
import 'package:nali/services/cast_service.dart';
import 'package:nali/services/download_service.dart';
import 'package:nali/services/follow_service.dart';
import 'package:nali/services/headphone_service.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/soundcloud_download_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/widgets/canvas_backdrop.dart';
import 'package:nali/widgets/dual_lyrics.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/liquid_share_sheet.dart';
import 'package:nali/widgets/liquid_sheet.dart';

class MusicPlayer extends StatefulWidget {
  const MusicPlayer({super.key});

  static Route<void> route(Map<String, dynamic> song) {
    return PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 360),
      pageBuilder: (context, animation, secondary) => const MusicPlayer(),
      transitionsBuilder: (context, animation, secondary, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final radius = Tween<double>(begin: 28, end: 18).animate(curved);
        final scale = Tween<double>(begin: 0.94, end: 1.0).animate(curved);
        return AnimatedBuilder(
          animation: curved,
          builder: (context, _) {
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(
                opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: const Interval(0.0, 0.75),
                  ),
                ),
                child: Transform.scale(
                  scale: scale.value,
                  alignment: Alignment.bottomCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(radius.value),
                    ),
                    child: child,
                  ),
                ),
              ),
            );
          },
        );
      },
      settings: RouteSettings(name: '/player', arguments: song),
    );
  }

  @override
  State<MusicPlayer> createState() => _MusicPlayerState();
}

class _MusicPlayerState extends State<MusicPlayer> with TickerProviderStateMixin {
  bool _lyricsMode = false;
  bool _liked = false;
  bool _shuffleOn = false;
  int _repeatMode = 0;
  String? _artistImageUrl;
  bool _following = false;
  Map<String, dynamic>? _song;
  String? _lyrics;
  String? _translatedLyrics;
  bool _showTranslation = false;
  bool _translating = false;
  String? _boundSongKey;
  bool _loadingLyrics = false;
  double _dragDy = 0;
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0.0;
  final GlobalKey _moreButtonKey = GlobalKey();
  List<Map<String, dynamic>> _queue = [];
  late AnimationController _lyricsAnim;
  double _karaokeFillMult = 1.2;

  String t(String es, String en) => SettingsService.instance.locale == 'en' ? en : es;

  String _keyOf(Map<String, dynamic>? s) =>
      (s?['id'] ?? s?['title'] ?? '').toString();

  int _metadataDurationSeconds(Map<String, dynamic>? song) {
    if (song == null) return 0;
    for (final key in const ['duration_seconds', 'durationSeconds', 'duration']) {
      final value = song[key];
      if (value is num && value > 0) return value.round();
      if (value is String) {
        final parts = value.trim().split(':').map((part) => int.tryParse(part)).toList();
        if (parts.isNotEmpty && parts.every((part) => part != null)) {
          final numbers = parts.cast<int>();
          if (numbers.length == 2) return numbers[0] * 60 + numbers[1];
          if (numbers.length == 3) return numbers[0] * 3600 + numbers[1] * 60 + numbers[2];
        }
      }
    }
    return 0;
  }

  String _normalizeCanvasText(String value) {
    const replacements = {
      'á':'a','à':'a','ä':'a','â':'a','ã':'a','å':'a',
      'é':'e','è':'e','ë':'e','ê':'e',
      'í':'i','ì':'i','ï':'i','î':'i',
      'ó':'o','ò':'o','ö':'o','ô':'o','õ':'o',
      'ú':'u','ù':'u','ü':'u','û':'u',
      'ç':'c','ñ':'n','ý':'y','ÿ':'y',
    };
    var normalized = value.toLowerCase();
    replacements.forEach((from, to) => normalized = normalized.replaceAll(from, to));
    return normalized.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  List<String> _canvasArtists(String raw) => raw
      .split(RegExp(r'\s*,\s*|\s*&\s*|\s+×\s+|\s+x\s+|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b', caseSensitive: false))
      .map(_normalizeCanvasText)
      .where((value) => value.isNotEmpty)
      .toList();

  Map<String, dynamic>? _canvasArtwork(Map<String, dynamic>? song) {
    if (song == null) return null;
    final raw = song['canvas_artwork'] ?? song['canvasArtwork'] ?? song['canvas'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    final url = (song['canvas_video_url'] ?? song['canvas_url'] ??
        song['motion_artwork_url'] ?? song['animated_artwork_video_url'] ?? '').toString();
    if (!url.startsWith('https://')) return null;
    return {
      'url': url,
      'fallbackUrl': song['canvas_fallback_url'] ?? song['canvas_fallback'],
      'title': song['canvas_title'],
      'artist': song['canvas_artist'],
      'album': song['canvas_album'],
    };
  }

  bool _canvasMatches(Map<String, dynamic> canvas, Map<String, dynamic>? song) {
    if (song == null) return false;
    final rawCanvasTitle = canvas['title'];
    final title = (song['title'] ?? '').toString();
    if (rawCanvasTitle != null && title.isNotEmpty &&
        _normalizeCanvasText(rawCanvasTitle.toString()) != _normalizeCanvasText(title)) return false;

    final rawCanvasArtist = canvas['artist'];
    final artist = (song['artist'] ?? '').toString();
    if (rawCanvasArtist != null && artist.isNotEmpty) {
      final wanted = _canvasArtists(artist);
      final found = _canvasArtists(rawCanvasArtist.toString());
      if (wanted.isEmpty || found.isEmpty || !wanted.every(found.contains)) return false;
    }

    final canvasAlbum = (canvas['album'] ?? '').toString();
    final album = (song['album'] ?? '').toString();
    if (canvasAlbum.isNotEmpty && album.isNotEmpty &&
        _normalizeCanvasText(canvasAlbum) != _normalizeCanvasText(album)) return false;
    return true;
  }

  String? _canvasUrl(Map<String, dynamic>? canvas, Map<String, dynamic>? song,
      {bool portrait = false}) {
    if (canvas == null || !_canvasMatches(canvas, song)) return null;
    final raw = (portrait
        ? (canvas['portraitUrl'] ?? canvas['portrait_url'] ?? canvas['url'])
        : canvas['url'])?.toString() ?? '';
    return raw.startsWith('https://') ? raw : null;
  }

  String? _canvasFallbackUrl(Map<String, dynamic>? canvas, Map<String, dynamic>? song) {
    if (canvas == null || !_canvasMatches(canvas, song)) return null;
    final raw = (canvas['fallbackUrl'] ?? canvas['fallback_url'] ?? '').toString();
    return raw.startsWith('https://') ? raw : null;
  }

  void _syncFromController() {
    final pc = PlayerController.instance;
    final cur = pc.current;
    if (cur == null) return;
    final k = _keyOf(cur);
    if (k.isEmpty) return;
    if (k == _boundSongKey) {
      final updatedCover = cur['cover_url'] ?? cur['artwork_url'];
      if (updatedCover != null && updatedCover != _song?['cover_url']) {
        _song = Map<String, dynamic>.from(cur);
      }
      return;
    }
    _boundSongKey = k;
    _song = Map<String, dynamic>.from(cur);
    _translatedLyrics = null;
    _showTranslation = false;
    _loadLyrics();
    final artistName = cur['artist']?.toString() ?? '';
    FollowService.isFollowing(artistName).then((v) {
      if (mounted) setState(() => _following = v);
    });
    _loadArtistImage(artistName);
  }

  Future<void> _translateLyrics() async {
    if (_lyrics == null || _lyrics!.trim().isEmpty) return;
    if (!SettingsService.instance.flag('beta_ai', def: true)) return;
    setState(() => _translating = true);
    try {
      final tr = await AiService.instance.translateLyrics(
        _lyrics!,
        targetLang: SettingsService.instance.locale == 'en' ? 'en' : 'es',
      );
      if (mounted) {
        setState(() {
          _translatedLyrics = tr;
          _showTranslation = tr != null && tr.isNotEmpty;
          _translating = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _translating = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _lyricsAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
      reverseDuration: const Duration(milliseconds: 460),
    );
    _loadQueue();
    HeadphoneService.instance.start();
  }

  Future<void> _loadQueue() async {
    final recent = await ListeningHistory.instance.recent(limit: 30);
    if (recent.isEmpty) {
      try {
        _queue = await SupabaseService.getSongs(limit: 30);
      } catch (_) {}
    } else {
      _queue = recent;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lyricsAnim.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final raw = ModalRoute.of(context)?.settings.arguments;
    if (_song != null) return;
    final args = _asSongMap(raw);
    if (args == null) return;
    _song = args;
    final pc = PlayerController.instance;
    try {
      final same = pc.current != null &&
          (pc.current!['id'] ?? pc.current!['title']) ==
              (args['id'] ?? args['title']);
      if (same) {
        pc.attachSong(args);
      } else {
        pc.playSong(args);
      }
    } catch (e, st) {
      debugPrint('MusicPlayer playSong: $e\n$st');
    }
    _loadLyrics();
    final artistName = args['artist']?.toString() ?? '';
    FollowService.isFollowing(artistName).then((v) {
      if (mounted) setState(() => _following = v);
    }).catchError((_) {});
    _loadArtistImage(artistName);
  }

  Map<String, dynamic>? _asSongMap(Object? raw) {
    if (raw is Map<String, dynamic>) return Map<String, dynamic>.from(raw);
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  Future<void> _loadLyrics() async {
    if (_song == null) return;
    setState(() => _loadingLyrics = true);
    final text = await LyricsService.resolve(
      localText: _song!['lyrics_text']?.toString(),
      title: _song!['title']?.toString() ?? '',
      artist: _song!['artist']?.toString() ?? '',
      album: _song!['album']?.toString(),
      durationSeconds: _song!['duration_seconds'] is num
          ? (_song!['duration_seconds'] as num).round()
          : (_song!['duration'] is num ? (_song!['duration'] as num).round() : null),
      videoId: _song!['youtube_id']?.toString(),
    );
    if (SettingsService.instance.betaAiKaraokeSync &&
        SettingsService.instance.flag('beta_ai', def: true)) {
      final mult = await AiService.instance.karaokeSpeedHint(
        title: _song!['title']?.toString() ?? '',
        artist: _song!['artist']?.toString() ?? '',
        sampleLyrics: text,
        durationSeconds: _song!['duration_seconds'] is num
            ? (_song!['duration_seconds'] as num).round()
            : (_song!['duration'] is num ? (_song!['duration'] as num).round() : null),
      );
      if (mult != null) _karaokeFillMult = mult;
    }
    if (mounted) {
      setState(() {
        _lyrics = text;
        _loadingLyrics = false;
      });
    }
  }

  String _fmt(Duration d) {
    final abs = d.isNegative ? Duration.zero : d;
    final m = abs.inMinutes.remainder(60).toString();
    final s = abs.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _share() => _openLiquidShare();

  void _cast() async {
    final url = _song?['audio_url']?.toString() ?? '';
    final title = _song?['title']?.toString() ?? '';
    final artist = _song?['artist']?.toString() ?? '';
    final cover = _song?['cover_url']?.toString();
    final devices = await CastService.devices();
    if (!mounted) return;
    showLiquidSheet(
      context: context,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                t('Transmitir', 'Cast'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              if (devices.isEmpty)
                Text(
                  t(
                    'Busca Chromecast / Android TV en la red. Si no aparece, usa el selector del sistema.',
                    'Looking for Chromecast / Android TV. If none, use the system picker.',
                  ),
                  style: TextStyle(color: Colors.white.withOpacity(0.6), height: 1.4),
                  textAlign: TextAlign.center,
                )
              else
                ...devices.map((d) => ListTile(
                      leading: const Icon(Icons.tv, color: Colors.white70),
                      title: Text(d['name'] ?? 'Device',
                          style: const TextStyle(color: Colors.white)),
                      onTap: () async {
                        Navigator.pop(context);
                        final ok = await CastService.castUrl(
                          url: url,
                          title: title,
                          artist: artist,
                          imageUrl: cover,
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(ok
                              ? t('Transmitiendo…', 'Casting…')
                              : t('No se pudo conectar', 'Could not connect')),
                        ));
                      },
                    )),
              ListTile(
                leading: const Icon(Icons.cast_connected, color: Colors.white70),
                title: Text(t('Selector del sistema', 'System cast picker'),
                    style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(context);
                  CastService.openSystemCastPicker();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _canDownloadFromNaliServer {
    final song = _song ?? PlayerController.instance.current;
    final provider =
        (song?['provider'] ?? song?['source'] ?? '').toString().toLowerCase();

    if (provider == 'soundcloud') {
      final downloadUrl = (song?['download_url'] ?? '').toString().trim();
      return downloadUrl.isNotEmpty;
    }

    if (provider.isNotEmpty) {
      return provider == 'supabase' || provider == 'nali' || provider == 'primary';
    }

    final id = (song?['id'] ?? '').toString().toLowerCase();
    final hasAudio = (song?['audio_url'] ?? '').toString().trim().isNotEmpty;
    return hasAudio &&
        song?['youtube_id'] == null &&
        song?['soundcloud_id'] == null &&
        !id.startsWith('yt_') &&
        !id.startsWith('soundcloud:');
  }

  Future<void> _showDownloadSheet() async {
    final song = _song ?? PlayerController.instance.current;
    final provider =
        (song?['provider'] ?? song?['source'] ?? '').toString().toLowerCase();

    if (provider == 'soundcloud') {
      final downloadUrl = (song?['download_url'] ?? '').toString().trim();
      if (downloadUrl.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t(
            'Esta pista de SoundCloud solo está disponible para streaming (HLS). No se puede descargar como MP3.',
            'This SoundCloud track is stream-only (HLS). It cannot be downloaded as MP3.',
          )),
          duration: const Duration(seconds: 5),
        ));
        return;
      }

      final title = (song?['title'] ?? 'SoundCloud track').toString();

      showLiquidSheet(
        context: context,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Text(t('Descargar', 'Download'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              ListTile(
                leading: const Icon(Icons.phone_android, color: Colors.white70),
                title: Text(t('Dentro de la app (SoundCloud)', 'In-app (SoundCloud)'),
                    style: const TextStyle(color: Colors.white)),
                subtitle: Text(t('Se guarda como MP3', 'Saved as MP3'),
                    style: TextStyle(color: Colors.white.withOpacity(0.45))),
                onTap: () async {
                  Navigator.pop(context);
                  await _doSoundCloudDownload(downloadUrl, title);
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
      return;
    }

    if (!_canDownloadFromNaliServer) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t(
          'Las descargas MP3 solo están disponibles para canciones de Nali.',
          'MP3 downloads are only available for Nali catalog songs.',
        )),
      ));
      return;
    }
    final url = song?['audio_url']?.toString();
    if (url == null || url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('No hay audio para descargar', 'No audio to download'))),
      );
      return;
    }
    showLiquidSheet(
      context: context,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(t('Descargar', 'Download'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
            ListTile(
              leading: const Icon(Icons.phone_android, color: Colors.white70),
              title: Text(t('Dentro de la app (offline)', 'In-app (offline)'),
                  style: const TextStyle(color: Colors.white)),
              subtitle: Text(t('Solo en Nali', 'Only in Nali'),
                  style: TextStyle(color: Colors.white.withOpacity(0.45))),
              onTap: () async {
                Navigator.pop(context);
                await _doDownload(inApp: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder, color: Colors.white70),
              title: Text(
                  t('Almacenamiento (Music/Nali)', 'Device storage (Music/Nali)'),
                  style: const TextStyle(color: Colors.white)),
              subtitle: Text(t('Carpeta Music del teléfono', 'Phone Music folder'),
                  style: TextStyle(color: Colors.white.withOpacity(0.45))),
              onTap: () async {
                Navigator.pop(context);
                await _doDownload(inApp: false);
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _doSoundCloudDownload(String downloadUrl, String title) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1E),
        content: Row(
          children: [
            const CircularProgressIndicator(color: Color(0xfffc3c44)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(t('Descargando…', 'Downloading…'),
                  style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    File? saved;
    try {
      saved = await SoundCloudDownloadService.instance.download(
        url: downloadUrl,
        title: title,
      );
    } catch (e) {
      debugPrint('SoundCloud download error: $e');
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    if (!mounted) return;

    if (saved != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('Guardado en: ${saved.path}', 'Saved to: ${saved.path}')),
        duration: const Duration(seconds: 6),
      ));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t(
          'No se pudo descargar el MP3. Inténtalo de nuevo.',
          'Could not download the MP3. Try again.',
        )),
      ));
    }
  }

  Future<void> _doDownload({required bool inApp}) async {
    final url = _song!['audio_url'].toString();
    final id = (_song!['id'] ?? _song!['title']).toString();
    final title = _song!['title']?.toString() ?? 'track';
    final artist = _song!['artist']?.toString() ?? '';
    final downloadProgress = ValueNotifier<double?>(null);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1E),
        content: ValueListenableBuilder<double?>(
          valueListenable: downloadProgress,
          builder: (context, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('Descargando…', 'Downloading…'),
                  style: const TextStyle(color: Colors.white)),
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: value,
                minHeight: 5,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: Colors.white12,
                color: const Color(0xfffc3c44),
              ),
              const SizedBox(height: 8),
              Text(
                value == null
                    ? t('Preparando descarga…', 'Preparing download…')
                    : '${(value * 100).round()}%',
                style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      if (inApp) {
        await DownloadService.instance.downloadInApp(
          id: id,
          title: title,
          artist: artist,
          url: url,
          onProgress: (value) => downloadProgress.value = value,
        );
      } else {
        await DownloadService.instance.downloadToDeviceMusic(
          title: title,
          artist: artist,
          url: url,
          onProgress: (value) => downloadProgress.value = value,
        );
      }
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('Descarga lista', 'Download complete'))),
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('Error al descargar: $e', 'Download failed: $e'))),
        );
      }
    } finally {
      downloadProgress.dispose();
    }
  }

  Future<void> _loadArtistImage(String artist) async {
    final url = await ArtistImageService.imageFor(artist);
    if (mounted) setState(() => _artistImageUrl = url);
  }

  void _showMoreMenu() {
    final items = <LiquidMenuItem>[
      LiquidMenuItem(
        icon: _liked ? Icons.favorite : Icons.favorite_border,
        label: t('Agregar a favoritos', 'Add to favorites'),
        onTap: () => setState(() => _liked = !_liked),
      ),
      LiquidMenuItem(
        icon: Icons.playlist_add,
        label: t('Agregar a playlist', 'Add to playlist'),
        onTap: () {
          final song = _song ?? PlayerController.instance.current;
          if (song != null) {
            PlaylistActions.showAddToPlaylistSheet(context, song: song);
          }
        },
      ),
      if (_canDownloadFromNaliServer)
        LiquidMenuItem(
          icon: Icons.download_rounded,
          label: t('Descargar', 'Download'),
          onTap: _showDownloadSheet,
        ),
      LiquidMenuItem(
        icon: Icons.merge_type,
        label: t('Combinar con otra canción', 'Crossfade with another track'),
        onTap: _showCrossfade,
      ),
      LiquidMenuItem(
        icon: Icons.cast,
        label: t('Transmitir', 'Cast'),
        onTap: _cast,
      ),
      LiquidMenuItem(
        icon: Icons.share_rounded,
        label: t('Compartir', 'Share'),
        onTap: _share,
        dividerBefore: true,
      ),
      LiquidMenuItem(
        icon: Icons.timer_outlined,
        label: t('Temporizador de apagado', 'Sleep timer'),
        onTap: () {
          showLiquidSheet(
            context: context,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t('Temporizador', 'Sleep timer'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    for (final mins in [15, 30, 45, 60])
                      ListTile(
                        title: Text('$mins min',
                            style: const TextStyle(color: Colors.white)),
                        onTap: () {
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(t(
                              'Apagado en $mins minutos',
                              'Sleep in $mins minutes',
                            )),
                          ));
                        },
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      LiquidMenuItem(
        icon: Icons.info_outline,
        label: t('Información de la canción', 'Song info'),
        onTap: () {
          final s = _song ?? PlayerController.instance.current;
          if (s == null) return;
          showLiquidSheet(
            context: context,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s['title']?.toString() ?? '',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(s['artist']?.toString() ?? '',
                        style: TextStyle(color: Colors.white.withOpacity(0.6))),
                    if ((s['album'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(s['album'].toString(),
                          style: TextStyle(color: Colors.white.withOpacity(0.45))),
                    ],
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ];

    showLiquidDropMenu(
      context: context,
      anchorKey: _moreButtonKey,
      items: items,
    );
  }

  void _showCrossfade() {
    final s = _song;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MixEditorScreen(
          initialA: s == null ? null : Map<String, dynamic>.from(s),
        ),
      ),
    );
  }

  void _showQueue() {
    showLiquidSheet(
      context: context,
      maxHeightFactor: 0.65,
      child: SafeArea(
        child: SizedBox(
          height: 400,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    Text(
                      t('A continuación', 'Playing Next'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () {
                        PlayerController.instance.toggleShuffle();
                        setState(() => _shuffleOn = PlayerController.instance.shuffleMode);
                      },
                      icon: Icon(
                        Icons.shuffle_rounded,
                        size: 20,
                        color: _shuffleOn ? const Color(0xfffc3c44) : Colors.white54,
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          PlayerController.instance.cycleRepeatMode();
                          _repeatMode = PlayerController.instance.repeatMode;
                        });
                      },
                      icon: Icon(
                        _repeatMode == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                        size: 20,
                        color: _repeatMode == 0 ? Colors.white54 : const Color(0xfffc3c44),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: _queue.length,
                  itemBuilder: (_, i) {
                    final s = _queue[i];
                    final c = s['cover_url'];
                    return ListTile(
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: c != null
                            ? Image.network(c.toString(), width: 44, height: 44, fit: BoxFit.cover)
                            : Container(width: 44, height: 44, color: Colors.white12),
                      ),
                      title: Text(
                        s['title'] ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        s['artist'] ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withOpacity(0.5)),
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        PlayerController.instance.playSong(s, forceRestart: true);
                        setState(() => _song = s);
                        _loadLyrics();
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _prev() {
    if (_queue.isEmpty || _song == null) {
      PlayerController.instance.seek(Duration.zero);
      return;
    }
    final key = (_song!['id'] ?? _song!['title']).toString();
    final idx = _queue.indexWhere((s) => (s['id'] ?? s['title']).toString() == key);
    if (idx > 0) {
      final prev = _queue[idx - 1];
      PlayerController.instance.playSong(prev, forceRestart: true);
      setState(() => _song = prev);
      _loadLyrics();
    } else {
      PlayerController.instance.seek(Duration.zero);
    }
  }

  void _next() {
    if (_queue.isEmpty || _song == null) return;
    final key = (_song!['id'] ?? _song!['title']).toString();
    final idx = _queue.indexWhere((s) => (s['id'] ?? s['title']).toString() == key);
    if (idx >= 0 && idx < _queue.length - 1) {
      final next = _queue[idx + 1];
      PlayerController.instance.playSong(next, forceRestart: true);
      setState(() => _song = next);
      _loadLyrics();
      final artistName = next['artist']?.toString() ?? '';
      FollowService.isFollowing(artistName).then((v) {
        if (mounted) setState(() => _following = v);
      });
      _loadArtistImage(artistName);
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails d) {
    final dy = d.primaryDelta ?? 0;
    if (dy > 0 || _dragDy > 0) {
      final resistance = _dragDy < 40 ? 0.72 : 1.0;
      setState(() => _dragDy = (_dragDy + dy * resistance).clamp(0.0, 560.0));
    }
  }

  Future<void> _onVerticalDragEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final h = MediaQuery.of(context).size.height;
    final shouldClose = _dragDy > h * 0.16 || v > 850;
    if (shouldClose) {
      final start = _dragDy;
      final frames = SettingsService.instance.effectiveReduceAnimations ? 8 : 22;
      for (var i = 1; i <= frames; i++) {
        if (!mounted) return;
        final t = i / frames;
        final eased = Curves.easeInCubic.transform(t);
        setState(() => _dragDy = start + (h - start) * eased);
        await Future.delayed(Duration(
          milliseconds: SettingsService.instance.effectiveReduceAnimations ? 10 : 12,
        ));
      }
      if (mounted) Navigator.of(context).maybePop();
    } else {
      final start = _dragDy;
      final frames = SettingsService.instance.effectiveReduceAnimations ? 6 : 14;
      for (var i = 1; i <= frames; i++) {
        if (!mounted) return;
        final t = i / frames;
        final eased = Curves.easeOutBack.transform(t.clamp(0.0, 1.0));
        setState(() => _dragDy = start * (1 - eased.clamp(0.0, 1.0)));
        await Future.delayed(const Duration(milliseconds: 11));
      }
      if (mounted) setState(() => _dragDy = 0);
    }
  }

  void _openLyricsMode() {
    HapticFeedback.lightImpact();
    setState(() => _lyricsMode = true);
    _lyricsAnim.forward(from: 0);
  }

  void _closeLyricsMode() {
    HapticFeedback.lightImpact();
    _lyricsAnim.reverse().then((_) {
      if (mounted) setState(() => _lyricsMode = false);
    });
  }

  void _toggleLike() {
    HapticFeedback.lightImpact();
    setState(() => _liked = !_liked);
  }

  void _openLiquidShare() {
    final s = PlayerController.instance.currentSong;
    if (s == null) return;
    final title = (s['title'] ?? '').toString();
    final artist = (s['artist'] ?? '').toString();
    final id = (s['id'] ?? s['youtube_id'] ?? '').toString();
    if (id.isEmpty) return;
    LiquidShareSheet.show(
      context,
      title: '"$title" — $artist',
      link: NaliLinks.song(id).toString(),
      subtitle: artist,
      shareText: SettingsService.instance.locale == 'en'
          ? 'Listen on Nali'
          : 'Escucha en Nali',
    );
  }

  @override
  Widget build(BuildContext context) {
    final pc = PlayerController.instance;

    return AnimatedBuilder(
      animation: Listenable.merge([pc, SettingsService.instance, HeadphoneService.instance]),
      builder: (context, _) {
        _syncFromController();
        final song = _song ?? pc.current;
        final title = (song?['title'] ?? 'Unknown').toString();
        final artist = (song?['artist'] ?? 'Unknown').toString();
        final cover = song?['cover_url'] ?? song?['animated_cover_url'];
        final canvas = _canvasArtwork(song);
        final canvasUrl = _canvasUrl(canvas, song,
            portrait: MediaQuery.of(context).size.height > MediaQuery.of(context).size.width);
        final canvasFallbackUrl = _canvasFallbackUrl(canvas, song);
        final pos = pc.position;
        // Prefer decoder duration, then catalog metadata. Do not invent a
        // one-second duration while the media session is still preparing.
        final metadataSeconds = _metadataDurationSeconds(song);
        final dur = pc.duration.inMilliseconds > 0
            ? pc.duration
            : Duration(seconds: metadataSeconds);
        final rawProgress = dur.inMilliseconds > 0
            ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
            : 0.0;
        final progress = _isDraggingSlider ? _dragSliderValue : rawProgress;
        final displayPos = _isDraggingSlider && dur.inMilliseconds > 0
            ? Duration(milliseconds: (_dragSliderValue * dur.inMilliseconds).round())
            : pos;
        final remaining = dur - displayPos;
        _repeatMode = pc.repeatMode;
        _shuffleOn = pc.shuffleMode;

        // ── Vista de Letras estilo Apple Music ─────────────────────────────
        Widget? lyricsLayer;
        if (_lyricsMode) {
          lyricsLayer = AnimatedBuilder(
            animation: _lyricsAnim,
            builder: (context, _) {
              final tAnim = const Cubic(0.22, 1.0, 0.36, 1.0).transform(_lyricsAnim.value);
              return Opacity(
                opacity: (tAnim * 1.6).clamp(0.0, 1.0),
                child: Scaffold(
                backgroundColor: Colors.transparent,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Fondo blur dinámico
                    Positioned.fill(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (cover != null)
                            Image.network(
                              cover.toString(),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF121214)),
                            )
                          else
                            const ColoredBox(color: Color(0xFF121214)),
                          BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 70, sigmaY: 70),
                            child: Container(color: Colors.black.withOpacity(0.45)),
                          ),
                        ],
                      ),
                    ),
                    SafeArea(
                      child: Transform.translate(
                      offset: Offset(0, 28 * (1 - tAnim)),
                      child: Opacity(
                        opacity: (tAnim * 2.5).clamp(0.0, 1.0),
                        child: Column(
                          children: [
                            // Grabber
                            Padding(
                              padding: const EdgeInsets.only(top: 8, bottom: 10),
                              child: Container(
                                width: 38,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.32),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                            // Mini header con portada + título + botón cerrar
                            Padding(
                              padding: const EdgeInsets.fromLTRB(22, 4, 16, 12),
                              child: Row(
                                children: [
                                  // La portada grande viaja hasta la cabecera.
                                  Builder(builder: (context) {
                                    final w = MediaQuery.of(context).size.width;
                                    final big = w * 0.82;
                                    final k = 1 - tAnim;
                                    return Transform.translate(
                                      offset: Offset(((w - big) / 2 - 22) * k,
                                          72 * k),
                                      child: Transform.scale(
                                        alignment: Alignment.topLeft,
                                        scale: 1 + (big / 48 - 1) * k,
                                        child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: cover != null
                                        ? Image.network(cover.toString(),
                                            width: 48, height: 48, fit: BoxFit.cover)
                                        : Container(width: 48, height: 48, color: Colors.white12),
                                  ),
                                      ),
                                    );
                                  }),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white.withOpacity(0.62),
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (SettingsService.instance.betaAiLyricsTranslate)
                                    IconButton(
                                      onPressed: _translating ? null : _translateLyrics,
                                      icon: const Icon(Icons.translate_rounded, color: Colors.white70),
                                    ),
                                  IconButton(
                                    key: _moreButtonKey,
                                    onPressed: _showMoreMenu,
                                    icon: Container(
                                      width: 30,
                                      height: 30,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.16),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.more_horiz_rounded,
                                          color: Colors.white, size: 18),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Letras
                            Expanded(
                              child: _loadingLyrics
                                  ? const Center(
                                      child: CircularProgressIndicator(color: Colors.white54))
                                  : DualLyrics(
                                      original: _lyrics ??
                                          t('No se encontraron letras', 'No lyrics found'),
                                      translation: _translatedLyrics,
                                      position: displayPos,
                                      onSeek: pc.seekTo,
                                      showTranslation: _showTranslation &&
                                          (_translatedLyrics?.isNotEmpty ?? false),
                                    ),
                            ),
                            // Controles compactos abajo en modo letras
                            Padding(
                              padding: const EdgeInsets.fromLTRB(26, 8, 26, 12),
                              child: _buildAppleSlider(pc, dur, progress, displayPos, remaining),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 18),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const SizedBox(width: 56),
                                  Row(
                                    children: [
                                      IconButton(
                                        iconSize: 38,
                                        onPressed: _prev,
                                        icon: const Icon(Icons.fast_rewind_rounded,
                                            color: Colors.white),
                                      ),
                                      const SizedBox(width: 18),
                                      IconButton(
                                        iconSize: 46,
                                        onPressed: () {
                                          HapticFeedback.lightImpact();
                                          pc.toggle();
                                        },
                                        icon: AnimatedSwitcher(duration: const Duration(milliseconds: 220), transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child), child: Icon(
 key: ValueKey(pc.isPlaying),
                                          pc.isPlaying
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          color: Colors.white,
                                        )),
                                      ),
                                      const SizedBox(width: 18),
                                      IconButton(
                                        iconSize: 38,
                                        onPressed: _next,
                                        icon: const Icon(Icons.fast_forward_rounded,
                                            color: Colors.white),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(right: 16),
                                    child: GestureDetector(
                                      onTap: _closeLyricsMode,
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withOpacity(0.9),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: const Icon(Icons.chat_bubble_outline_rounded,
                                            color: Colors.black87, size: 18),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )),
                    ),
                  ],
                ),
              ));
            },
          );
        }

        // ── Vista Principal estilo Apple Music ─────────────────────────────
        final h = MediaQuery.of(context).size.height;
        final dragT = (_dragDy / (h * 0.55)).clamp(0.0, 1.0);
        final contentFade = (1.0 - dragT * 0.85).clamp(0.15, 1.0);
        final scrimOpacity = (0.94 * (1.0 - Curves.easeIn.transform(dragT))).clamp(0.0, 0.94);

        final Widget playerView = Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: Container(color: Colors.black.withOpacity(scrimOpacity)),
              ),
            ),
            Opacity(
              opacity: contentFade,
              child: Transform.translate(
                offset: Offset(0, _dragDy),
                child: GestureDetector(
                  onVerticalDragUpdate: _onVerticalDragUpdate,
                  onVerticalDragEnd: _onVerticalDragEnd,
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    body: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 1. Fondo unificado: Canvas/portada comparten el mismo
                        // blur y degradado. El video no queda dentro de una caja aparte.
                        Positioned.fill(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (canvasUrl != null)
                                Positioned.fill(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 520),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: _CanvasVideoBackground(
                                      key: ValueKey(canvasUrl),
                                      url: canvasUrl,
                                      fallbackUrl: canvasFallbackUrl,
                                      fallback: cover == null
                                          ? const ColoredBox(color: Color(0xFF141416))
                                          : Image.network(cover.toString(), fit: BoxFit.cover,
                                              gaplessPlayback: true,
                                              errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF141416))),
                                    ),
                                  ),
                                )
                              else if (cover != null)
                                Positioned.fill(
                                  child: Image.network(
                                    cover.toString(),
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, __, ___) =>
                                        const ColoredBox(color: Color(0xFF141416)),
                                  ),
                                )
                              else
                                const ColoredBox(color: Color(0xFF141416)),
                              Positioned.fill(
                                child: BackdropFilter(
                                  filter: ImageFilter.blur(sigmaX: 85, sigmaY: 85),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withOpacity(0.18),
                                          Colors.black.withOpacity(0.32),
                                          Colors.black.withOpacity(0.62),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // 2. Contenido del Player
                        SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Column(
                              children: [
                                // Grabber superior (cápsula)
                                GestureDetector(
                                  onTap: () => Navigator.maybePop(context),
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 10, bottom: 16),
                                    child: Container(
                                      width: 38,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.32),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                    ),
                                  ),
                                ),

                                // Portada con animación de escala (grande en Play, pequeña en Pause)
                                Expanded(
                                  child: Center(
                                    child: AnimatedScale(
                                      scale: pc.isPlaying ? 1.0 : 0.84,
                                      duration: const Duration(milliseconds: 380),
                                      curve: Curves.easeOutBack,
                                      child: AspectRatio(
                                        aspectRatio: 1,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(14),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withOpacity(
                                                  pc.isPlaying ? 0.52 : 0.30,
                                                ),
                                                blurRadius: pc.isPlaying ? 38 : 20,
                                                offset: Offset(0, pc.isPlaying ? 22 : 12),
                                              ),
                                            ],
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(14),
                                            child: AnimatedSwitcher(
                                              duration: const Duration(milliseconds: 550),
                                              switchInCurve: Curves.easeOutCubic,
                                              transitionBuilder: (child, a) => FadeTransition(
                                                  opacity: a,
                                                  child: ScaleTransition(scale: Tween(begin: 1.12, end: 1.0).animate(a), child: child)),
                                              child: SizedBox.expand(
                                                key: ValueKey(cover),
                                                child: cover != null
                                                ? Image.network(
                                                    cover.toString(),
                                                    fit: BoxFit.cover,
                                                    gaplessPlayback: true,
                                                    errorBuilder: (_, __, ___) => Container(
                                                      color: Colors.white10,
                                                      child: const Icon(
                                                        Icons.music_note_rounded,
                                                        color: Colors.white24,
                                                        size: 72,
                                                      ),
                                                    ),
                                                  )
                                                : Container(
                                                    color: Colors.white10,
                                                    child: const Icon(
                                                      Icons.music_note_rounded,
                                                      color: Colors.white24,
                                                      size: 72,
                                                    ),
                                                  )),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 18),

                                // Título, artista + Like + Menú circular (•••)
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 21,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: Colors.white.withOpacity(0.62),
                                              fontSize: 18,
                                              fontWeight: FontWeight.w400,
                                              letterSpacing: -0.2,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: _toggleLike,
                                      icon: Icon(
                                        _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        color: _liked ? const Color(0xfffc3c44) : Colors.white70,
                                        size: 22,
                                      ),
                                    ),
                                    GestureDetector(
                                      key: _lyricsMode ? null : _moreButtonKey,
                                      onTap: _showMoreMenu,
                                      child: Container(
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: Colors.white.withOpacity(0.16),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.more_horiz_rounded,
                                          color: Colors.white,
                                          size: 19,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),

                                const SizedBox(height: 16),

                                // Slider estilo Apple Music (tiempo actual / -tiempo restante)
                                _buildAppleSlider(pc, dur, progress, displayPos, remaining),

                                const SizedBox(height: 22),

                                // Controles principales (prev / play-pause / next)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: [
                                    IconButton(
                                      iconSize: 44,
                                      onPressed: () {
                                        HapticFeedback.lightImpact();
                                        _prev();
                                      },
                                      icon: const Icon(
                                        Icons.fast_rewind_rounded,
                                        color: Colors.white,
                                      ),
                                    ),
                                    IconButton(
                                      iconSize: 58,
                                      onPressed: () {
                                        HapticFeedback.mediumImpact();
                                        pc.toggle();
                                      },
                                      icon: AnimatedSwitcher(duration: const Duration(milliseconds: 220), transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child), child: Icon(
 key: ValueKey(pc.isPlaying),
                                        pc.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                      )),
                                    ),
                                    IconButton(
                                      iconSize: 44,
                                      onPressed: () {
                                        HapticFeedback.lightImpact();
                                        _next();
                                      },
                                      icon: const Icon(
                                        Icons.fast_forward_rounded,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),

                                const SizedBox(height: 28),

                                // Barra inferior (Letras · Audio/Cast · Cola)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                                    children: [
                                      IconButton(
                                        onPressed: _openLyricsMode,
                                        icon: Icon(
                                          Icons.chat_bubble_outline_rounded,
                                          color: Colors.white.withOpacity(0.68),
                                          size: 24,
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: _cast,
                                        icon: Icon(
                                          HeadphoneService.instance.isExternal
                                              ? Icons.headphones_rounded
                                              : Icons.airplay_rounded,
                                          color: HeadphoneService.instance.isExternal
                                              ? Colors.white
                                              : Colors.white.withOpacity(0.68),
                                          size: 24,
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: _showQueue,
                                        icon: Icon(
                                          Icons.format_list_bulleted_rounded,
                                          color: Colors.white.withOpacity(0.68),
                                          size: 26,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            playerView,
            if (lyricsLayer != null) lyricsLayer,
          ],
        );
      },
    );
  }

  /// Slider fino y minimalista estilo Apple Music con tiempo restante negativo.
  Widget _buildAppleSlider(
    PlayerController pc,
    Duration dur,
    double progress,
    Duration displayPos,
    Duration remaining,
  ) {
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: _isDraggingSlider ? 8 : 5,
            activeTrackColor: Colors.white.withOpacity(_isDraggingSlider ? 0.95 : 0.72),
            inactiveTrackColor: Colors.white.withOpacity(0.20),
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: _isDraggingSlider ? 6 : 0,
              elevation: 0,
            ),
            overlayShape: SliderComponentShape.noOverlay,
            trackShape: const RoundedRectSliderTrackShape(),
          ),
          child: Slider(
            value: progress.clamp(0.0, 1.0),
            onChangeStart: (v) {
              setState(() {
                _isDraggingSlider = true;
                _dragSliderValue = v;
              });
            },
            onChanged: (v) {
              setState(() => _dragSliderValue = v);
            },
            onChangeEnd: (v) {
              final d = Duration(milliseconds: (v * dur.inMilliseconds).round());
              pc.seek(d);
              setState(() => _isDraggingSlider = false);
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _fmt(displayPos),
              style: TextStyle(
                color: Colors.white.withOpacity(0.48),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            Text(
              '-${_fmt(remaining)}',
              style: TextStyle(
                color: Colors.white.withOpacity(0.48),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ],
    );
  }
}


/// Web-compatible Canvas host. video_player uses the browser's HTML video
/// element on Web and Media3/AVPlayer on native platforms. The player UI above
/// remains the existing animated Nali/BitChord-inspired layout.
class _CanvasVideoBackground extends StatefulWidget {
  const _CanvasVideoBackground({
    super.key,
    required this.url,
    required this.fallback,
    this.fallbackUrl,
  });

  final String url;
  final String? fallbackUrl;
  final Widget fallback;

  @override
  State<_CanvasVideoBackground> createState() => _CanvasVideoBackgroundState();
}

class _CanvasVideoBackgroundState extends State<_CanvasVideoBackground> {
  VideoPlayerController? _controller;
  int _loadToken = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load(widget.url);
  }

  @override
  void didUpdateWidget(covariant _CanvasVideoBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.fallbackUrl != widget.fallbackUrl) {
      _failed = false;
      _load(widget.url);
    }
  }

  Future<void> _load(String url, {bool fallbackAttempt = false}) async {
    final token = ++_loadToken;
    final next = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await next.initialize();
      await next.setLooping(true);
      await next.setVolume(0);
      await next.play();
      if (!mounted || token != _loadToken) {
        await next.dispose();
        return;
      }
      final previous = _controller;
      setState(() => _controller = next);
      await previous?.dispose();
    } catch (error) {
      await next.dispose();
      if (token != _loadToken) return;
      final fallback = widget.fallbackUrl;
      if (!fallbackAttempt && fallback != null && fallback.isNotEmpty && fallback != url) {
        await _load(fallback, fallbackAttempt: true);
      } else if (mounted) {
        setState(() => _failed = true);
        debugPrint('Canvas video unavailable: $error');
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_failed || controller == null || !controller.value.isInitialized) {
      return widget.fallback;
    }
    final size = controller.value.size;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.fallback,
        AnimatedOpacity(
          opacity: 1,
          duration: const Duration(milliseconds: 420),
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: VideoPlayer(controller),
            ),
          ),
        ),
      ],
    );
  }
}
