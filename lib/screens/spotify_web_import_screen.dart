import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/unified_search_service.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:nali/services/spotify_web_import_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/widgets/nali_gallery_picker.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Custom Spotify playlist importer.
///
/// Spotify blocks mobile WebViews ("Reproducción deshabilitada"). We:
/// 1) Use a **desktop Chrome UA** only for optional login / library scrape.
/// 2) Prefer **paste playlist URL** → oEmbed (cover + title) + DOM/extract.
/// 3) Show a native list of playlists / tracks (no reliance on Spotify player UI).
class SpotifyWebImportScreen extends StatefulWidget {
  const SpotifyWebImportScreen({super.key});

  @override
  State<SpotifyWebImportScreen> createState() => _SpotifyWebImportScreenState();
}

class _SpotifyWebImportScreenState extends State<SpotifyWebImportScreen> {
  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36';

  late final WebViewController _ctrl;
  bool _showWeb = false;
  bool _loading = false;
  bool _extracting = false;
  String _hint = '';
  String _url = 'https://open.spotify.com/collection/playlists';

  /// Preview from pasted link (oEmbed).
  Map<String, String>? _preview;
  String? _previewUrl;

  /// Tracks extracted for current playlist (title/artist).
  List<Map<String, dynamic>> _tracks = [];
  final Set<int> _selected = {};

  /// Library playlists scraped after login (name, url, cover?).
  List<Map<String, dynamic>> _library = [];

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _hint = t(
      'Pega un link de playlist o inicia sesión para listar las tuyas.',
      'Paste a playlist link or sign in to list yours.',
    );
    if (kIsWeb) return; // La web no permite WebView de Spotify.
    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF121212))
      ..setUserAgent(_desktopUa)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (req) {
          final raw = req.url;
          final uri = Uri.tryParse(raw);
          if (uri == null) return NavigationDecision.prevent;
          if (uri.scheme == 'spotify' || raw.startsWith('spotify:')) {
            final https = _spotifyUriToHttps(uri, raw);
            if (https != null) _ctrl.loadRequest(https);
            return NavigationDecision.prevent;
          }
          if (uri.scheme != 'http' && uri.scheme != 'https') {
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
        onPageStarted: (u) => setState(() {
          _loading = true;
          _url = u;
        }),
        onPageFinished: (u) async {
          setState(() {
            _loading = false;
            _url = u;
          });
          if (u.contains('open.spotify.com/collection') ||
              u.contains('open.spotify.com/user')) {
            await _scrapeLibrary();
          }
        },
        onWebResourceError: (err) {
          debugPrint('Spotify WebView: ${err.errorCode} ${err.description}');
        },
      ));
  }

  Uri? _spotifyUriToHttps(Uri uri, String raw) {
    try {
      if (raw.startsWith('spotify:') && !raw.startsWith('spotify://')) {
        final parts = raw.substring('spotify:'.length).split(':');
        if (parts.length >= 2) {
          return Uri.https('open.spotify.com', '/${parts[0]}/${parts[1].split('?').first}');
        }
      }
      final path = uri.path.isEmpty ? '/' : uri.path;
      if (path == '/' || path.isEmpty) {
        return Uri.https('open.spotify.com', '/collection/playlists');
      }
      return Uri.https('open.spotify.com', path, uri.queryParameters.isEmpty ? null : uri.queryParameters);
    } catch (_) {
      return Uri.https('open.spotify.com', '/collection/playlists');
    }
  }

  String _normalizePlaylistInput(String input) {
    var s = input.trim();
    if (s.startsWith('spotify:')) {
      final u = _spotifyUriToHttps(
        Uri.parse(s.contains('://') ? s : s.replaceFirst('spotify:', 'spotify://')),
        s,
      );
      return u?.toString() ?? 'https://open.spotify.com/collection/playlists';
    }
    // share links → open.spotify.com
    final m = RegExp(r'(playlist/[a-zA-Z0-9]+)').firstMatch(s);
    if (m != null && !s.contains('open.spotify.com')) {
      return 'https://open.spotify.com/${m.group(1)}';
    }
    if (s.contains('spotify.com') && !s.startsWith('http')) s = 'https://$s';
    return s;
  }

  Future<void> _pasteAndPreview() async {
    final c = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1E),
        title: Text(t('Link de playlist', 'Playlist link'),
            style: const TextStyle(color: Colors.white)),
        content: TextField(
          controller: c,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'https://open.spotify.com/playlist/...',
            hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('Cancelar', 'Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: Text(t('Continuar', 'Continue'))),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    final normalized = _normalizePlaylistInput(url);
    setState(() {
      _previewUrl = normalized;
      _preview = null;
      _tracks = [];
      _selected.clear();
      _hint = t('Cargando portada…', 'Loading cover…');
    });
    final o = await SpotifyWebImportService.instance.oEmbed(normalized);
    if (!mounted) return;
    setState(() {
      _preview = o;
      _hint = o == null
          ? t('No se pudo obtener la portada. Aún puedes extraer.',
              'Could not fetch cover. You can still extract.')
          : (o['title'] ?? 'Playlist');
    });
    // Load page in hidden webview for track scrape
    await _ctrl.loadRequest(Uri.parse(normalized));
  }

  Future<void> _scrapeLibrary() async {
    try {
      final raw = await _ctrl.runJavaScriptReturningResult(r'''
        (function(){
          const out = [];
          document.querySelectorAll('a[href*="/playlist/"]').forEach(a => {
            const href = a.href || '';
            if (!href.includes('/playlist/')) return;
            const name = (a.getAttribute('aria-label') || a.textContent || '').trim();
            if (!name || name.length < 2) return;
            let cover = '';
            const img = a.querySelector('img');
            if (img && img.src) cover = img.src;
            out.push({name: name.slice(0,80), url: href.split('?')[0], cover: cover});
          });
          // dedupe by url
          const seen = {};
          return JSON.stringify(out.filter(p => {
            if (seen[p.url]) return false; seen[p.url]=1; return true;
          }).slice(0, 40));
        })();
      ''');
      var s = raw.toString();
      if (s.startsWith('"') && s.endsWith('"')) {
        s = s.substring(1, s.length - 1).replaceAll(r'\"', '"');
      }
      final list = (jsonDecode(s) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (list.isNotEmpty && mounted) {
        setState(() {
          _library = list;
          _showWeb = false;
          _hint = t('${list.length} playlists encontradas',
              '${list.length} playlists found');
        });
      }
    } catch (e) {
      debugPrint('scrape library: $e');
    }
  }

  Future<void> _extractCurrent() async {
    setState(() {
      _extracting = true;
      _hint = t('Extrayendo canciones…', 'Extracting tracks…');
    });
    try {
      for (var pass = 0; pass < 5; pass++) {
        await _ctrl.runJavaScript('''
          (function(){
            var scroller = document.querySelector('[data-testid="playlist-tracklist"]') || document.scrollingElement;
            if (scroller) scroller.scrollTop = scroller.scrollHeight;
          })();
        ''');
        await Future.delayed(const Duration(milliseconds: 450));
      }
      final raw = await _ctrl.runJavaScriptReturningResult(r'''
        (function(){
          const rows = [];
          document.querySelectorAll('[data-testid="tracklist-row"], [role="row"]').forEach(row => {
            const t = row.querySelector('[data-testid="internal-track-link"], a[href*="/track/"]');
            const title = (t && (t.textContent||'').trim()) || '';
            let artist = '';
            row.querySelectorAll('a[href*="/artist/"]').forEach(a => {
              const n = (a.textContent||'').trim();
              if (n) artist = artist ? (artist + ', ' + n) : n;
            });
            if (title) rows.push({title: title, artist: artist});
          });
          return JSON.stringify(rows.slice(0, 200));
        })();
      ''');
      var s = raw.toString();
      if (s.startsWith('"') && s.endsWith('"')) {
        s = s.substring(1, s.length - 1).replaceAll(r'\"', '"');
      }
      var list = (jsonDecode(s) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      // Dedupe by title|artist (Spotify DOM often doubles rows)
      final seen = <String>{};
      list = list.where((e) {
        final k =
            '${(e['title'] ?? '').toString().toLowerCase().trim()}|${(e['artist'] ?? '').toString().toLowerCase().trim()}';
        if (k == '|' || seen.contains(k)) return false;
        seen.add(k);
        return true;
      }).toList();
      if (!mounted) return;
      setState(() {
        _tracks = list;
        _selected
          ..clear()
          ..addAll(List.generate(list.length, (i) => i));
        _extracting = false;
        _hint = list.isEmpty
            ? t(
                'Sin tracks visibles. Inicia sesión (escritorio) o pega otro link.',
                'No tracks visible. Sign in (desktop) or paste another link.')
            : t('${list.length} canciones · elige cuáles importar',
                '${list.length} tracks · pick which to import');
        _showWeb = false;
      });
      // Fetch covers (iTunes / Deezer) without blocking UI
      _enrichCovers(list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _extracting = false;
          _hint = e.toString();
        });
      }
    }
  }


  Future<void> _enrichCovers(List<Map<String, dynamic>> list) async {
    for (var i = 0; i < list.length; i++) {
      final tr = list[i];
      if ((tr['cover_url'] ?? '').toString().startsWith('http')) continue;
      final cover = await SpotifyWebImportService.instance.fetchCover(
        title: tr['title']?.toString() ?? '',
        artist: tr['artist']?.toString() ?? '',
      );
      if (cover != null && mounted && i < _tracks.length) {
        setState(() => _tracks[i]['cover_url'] = cover);
      }
    }
  }

  Future<void> _importSelected() async {
    if (_tracks.isEmpty) return;
    final chosen = _selected.map((i) => _tracks[i]).toList();
    final defaultName = _preview?['title'] ??
        t('Playlist de Spotify', 'Spotify playlist');
    final nameCtrl = TextEditingController(text: defaultName);
    final nameOk = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1E),
        title: Text(t('Nombre de la playlist', 'Playlist name'),
            style: const TextStyle(color: Colors.white)),
        content: TextField(
          controller: nameCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: defaultName,
            hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              nameCtrl.text = defaultName;
              Navigator.pop(ctx, true);
            },
            child: Text(t('Usar el de Spotify', 'Keep Spotify name')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Continuar', 'Continue')),
          ),
        ],
      ),
    );
    if (nameOk != true) return;
    final name = nameCtrl.text.trim().isEmpty ? defaultName : nameCtrl.text.trim();
    final spotifyCover = _preview?['thumbnail_url'] ?? _preview?['thumbnail'];

    // Ask cover: Spotify vs gallery
    String? cover = spotifyCover?.toString();
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t('Portada de la playlist', 'Playlist cover'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.image_outlined, color: Color(0xff1DB954)),
                title: Text(t('Usar portada de Spotify', 'Use Spotify cover'),
                    style: const TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(ctx, 'spotify'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined, color: Colors.white70),
                title: Text(t('Subir desde galería', 'Upload from gallery'),
                    style: const TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(ctx, 'gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == 'gallery') {
      final bytes = await NaliGalleryPicker.pickImage(context);
      if (bytes != null) {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/pl_cover_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await f.writeAsBytes(bytes);
        cover = f.path;
      }
    } else if (choice == null) {
      return; // cancelled
    }

    setState(() {
      _extracting = true;
      _hint = t('Importando ${chosen.length} canciones…',
          'Importing ${chosen.length} tracks…');
    });
    try {
      await SpotifyWebImportService.instance.importTracks(
        playlistName: name,
        coverUrl: cover,
        tracks: chosen,
        sourceUrl: _previewUrl,
      );
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _hint = t('Listo · guardado en Biblioteca', 'Done · saved to Library');
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('Playlist importada', 'Playlist imported')),
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          _extracting = false;
          _hint = e.toString();
        });
      }
    }
  }

  Future<void> _openLogin() async {
    setState(() {
      _showWeb = true;
      _hint = t(
        'Inicia sesión (UA escritorio). Luego vuelve y extrae.',
        'Sign in (desktop UA). Then come back and extract.',
      );
    });
    await _ctrl.loadRequest(Uri.parse('https://accounts.spotify.com/login'));
  }

  Future<void> _openLibrary() async {
    setState(() {
      _showWeb = true;
      _hint = t('Abriendo tus playlists…', 'Opening your playlists…');
    });
    await _ctrl.loadRequest(
        Uri.parse('https://open.spotify.com/collection/playlists'));
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const _TextPlaylistImport();
    return Scaffold(
      backgroundColor: const Color(0xFF0C0C0E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C0C0E),
        title: Text(t('Importar Spotify', 'Import Spotify'),
            style: const TextStyle(color: Colors.white, fontSize: 18)),
        iconTheme: const IconThemeData(color: Colors.white70),
        actions: [
          IconButton(
            tooltip: t('Pegar link', 'Paste link'),
            onPressed: _pasteAndPreview,
            icon: const Icon(Icons.link_rounded),
          ),
          IconButton(
            tooltip: t('Web', 'Web'),
            onPressed: () => setState(() => _showWeb = !_showWeb),
            icon: Icon(_showWeb ? Icons.grid_view_rounded : Icons.public_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading || _extracting)
            const LinearProgressIndicator(
              minHeight: 2,
              color: Color(0xff1DB954),
              backgroundColor: Colors.white10,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(_hint,
                style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 13)),
          ),
          // Actions
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pasteAndPreview,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: Text(t('Pegar link', 'Paste link')),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openLogin,
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: const Text('Login'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: _openLibrary,
                    icon: const Icon(Icons.library_music_rounded, size: 18),
                    label: Text(t('Mis playlists', 'My playlists')),
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xff1DB954),
                      foregroundColor: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _extracting ? null : _extractCurrent,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(t('Extraer', 'Extract')),
                    style: TextButton.styleFrom(
                      backgroundColor: Colors.white12,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Preview card
          if (_preview != null || _previewUrl != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Material(
                color: const Color(0xFF1A1A1E),
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: (_preview?['thumbnail_url'] ?? _preview?['thumbnail']) != null
                          ? Image.network(
                              (_preview!['thumbnail_url'] ?? _preview!['thumbnail'])!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const ColoredBox(color: Color(0xFF2A2A2E)),
                            )
                          : const ColoredBox(color: Color(0xFF2A2A2E)),
                    ),
                  ),
                  title: Text(
                    _preview?['title'] ?? 'Playlist',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    _previewUrl ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.45), fontSize: 11),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.download_rounded, color: Color(0xff1DB954)),
                    onPressed: _extractCurrent,
                  ),
                ),
              ),
            ),
          // Library grid
          if (_library.isNotEmpty && _tracks.isEmpty && !_showWeb)
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.85,
                ),
                itemCount: _library.length,
                itemBuilder: (_, i) {
                  final p = _library[i];
                  final cover = (p['cover'] ?? '').toString();
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      final url = p['url']?.toString() ?? '';
                      if (url.isEmpty) return;
                      setState(() {
                        _previewUrl = url;
                        _preview = {
                          'title': p['name']?.toString() ?? 'Playlist',
                          if (cover.isNotEmpty) 'thumbnail_url': cover,
                        };
                        _tracks = [];
                      });
                      await _ctrl.loadRequest(Uri.parse(url));
                      await _extractCurrent();
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1A1A1E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: cover.startsWith('http')
                                  ? Image.network(cover,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          const ColoredBox(color: Color(0xFF2A2A2E)))
                                  : const ColoredBox(
                                      color: Color(0xFF2A2A2E),
                                      child: Center(
                                          child: Icon(Icons.queue_music,
                                              color: Colors.white24)),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            p['name']?.toString() ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          // Track list with multi-select
          if (_tracks.isNotEmpty && !_showWeb)
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () => setState(() {
                            if (_selected.length == _tracks.length) {
                              _selected.clear();
                            } else {
                              _selected
                                ..clear()
                                ..addAll(List.generate(_tracks.length, (i) => i));
                            }
                          }),
                          child: Text(
                            _selected.length == _tracks.length
                                ? t('Ninguna', 'None')
                                : t('Todas', 'All'),
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed:
                              _selected.isEmpty || _extracting ? null : _importSelected,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xff1DB954),
                            foregroundColor: Colors.black,
                          ),
                          child: Text(t(
                              'Importar (${_selected.length})',
                              'Import (${_selected.length})')),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _tracks.length,
                      itemBuilder: (_, i) {
                        final tr = _tracks[i];
                        final on = _selected.contains(i);
                        final cover = (tr['cover_url'] ?? '').toString();
                        return ListTile(
                          leading: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                value: on,
                                activeColor: const Color(0xff1DB954),
                                onChanged: (v) => setState(() {
                                  if (v == true) {
                                    _selected.add(i);
                                  } else {
                                    _selected.remove(i);
                                  }
                                }),
                              ),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: cover.startsWith('http')
                                      ? Image.network(cover, fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const ColoredBox(color: Color(0xFF2A2A2E)))
                                      : const ColoredBox(
                                          color: Color(0xFF2A2A2E),
                                          child: Icon(Icons.music_note,
                                              color: Colors.white24, size: 20),
                                        ),
                                ),
                              ),
                            ],
                          ),
                          title: Text(tr['title']?.toString() ?? '',
                              style: const TextStyle(color: Colors.white)),
                          subtitle: Text(tr['artist']?.toString() ?? '',
                              style: TextStyle(
                                  color: Colors.white.withOpacity(0.5),
                                  fontSize: 12)),
                          trailing: IconButton(
                            icon: const Icon(Icons.play_arrow_rounded,
                                color: Colors.white70),
                            tooltip: t('Probar', 'Preview'),
                            onPressed: () async {
                              // Resolve against Nali catalog then play.
                              final song = await SpotifyWebImportService.instance
                                  .resolveTrack(
                                title: tr['title']?.toString() ?? '',
                                artist: tr['artist']?.toString() ?? '',
                              );
                              if (song == null) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(t(
                                        'No encontrada en proveedores activos. Activa YouTube Music u otros en Ajustes.',
                                        'Not found on enabled providers. Turn on YouTube Music or others in Settings.',
                                      )),
                                    ),
                                  );
                                }
                                return;
                              }
                              final stream = (song['audio_url'] ??
                                      song['stream_url'] ??
                                      song['preview_url'] ??
                                      '')
                                  .toString();
                              if (stream.isEmpty) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(t(
                                        'Coincide el título pero no hay URL de audio todavía.',
                                        'Title matched but no audio URL yet.',
                                      )),
                                    ),
                                  );
                                }
                                return;
                              }
                              if (song['cover_url'] != null) {
                                setState(() => tr['cover_url'] = song['cover_url']);
                              }
                              await PlayerController.instance.playSong(song);
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          if (_showWeb)
            Expanded(
              child: Stack(
                children: [
                  WebViewWidget(controller: _ctrl),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () => setState(() => _showWeb = false),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.black87,
                            ),
                            child: Text(t('Cerrar web', 'Close web')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: _extractCurrent,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xff1DB954),
                              foregroundColor: Colors.black,
                            ),
                            child: Text(t('Extraer esta', 'Extract this')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (!_showWeb && _tracks.isEmpty && _library.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    t(
                      'Spotify bloquea el reproductor dentro de apps.\n'
                      'Usa «Pegar link» (recomendado) o Login + Mis playlists\n'
                      'con el navegador en modo escritorio.',
                      'Spotify blocks in-app playback.\n'
                      'Use Paste link (recommended) or Login + My playlists\n'
                      'with the desktop browser mode.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.45), height: 1.4),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TextPlaylistImport extends StatefulWidget {
  const _TextPlaylistImport();
  @override
  State<_TextPlaylistImport> createState() => _TextPlaylistImportState();
}

class _TextPlaylistImportState extends State<_TextPlaylistImport> {
  final _name = TextEditingController(text: 'Mi playlist de Spotify');
  final _list = TextEditingController();
  String _status = '';
  double? _progress;

  @override
  void dispose() {
    _name.dispose();
    _list.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final lines = _list.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).take(200).toList();
    if (lines.isEmpty) return;
    final found = <Map<String, dynamic>>[];
    final missing = <String>[];
    for (var i = 0; i < lines.length; i++) {
      if (!mounted) return;
      setState(() {
        _progress = i / lines.length;
        _status = 'Buscando ${i + 1} de ${lines.length}…';
      });
      try {
        final r = await UnifiedSearchService.instance.search(lines[i], limitPerProvider: 3);
        if (r.all.isEmpty) {
          missing.add(lines[i]);
        } else {
          found.add(Map<String, dynamic>.from(r.all.first));
        }
      } catch (_) {
        missing.add(lines[i]);
      }
    }
    var message = 'No se encontró ninguna canción.';
    if (found.isNotEmpty) {
      try {
        await SpotifyWebImportService.instance.importTracks(
          playlistName: _name.text.trim().isEmpty ? 'Mi playlist' : _name.text.trim(),
          tracks: found,
        );
        message = 'Importadas ${found.length}. Sin resultado: ${missing.length}.';
      } catch (e) {
        message = 'No se pudo importar: $e';
      }
    }
    if (mounted) {
      setState(() {
        _progress = null;
        _status = message;
        _list.text = missing.join('\n');
      });
    }
  }

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white38),
        filled: true,
        fillColor: Colors.white10,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xff0a0a0c),
        appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: const Text('Importar playlist')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Trae tu música', style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const Text('Pega una canción por línea, con el artista. Ejemplo: Bad Bunny - DtMF',
              style: TextStyle(color: Colors.white60)),
          const SizedBox(height: 20),
          TextField(controller: _name, style: const TextStyle(color: Colors.white), decoration: _field('Nombre')),
          const SizedBox(height: 12),
          TextField(controller: _list, minLines: 8, maxLines: 14, style: const TextStyle(color: Colors.white), decoration: _field('Tus canciones')),
          const SizedBox(height: 16),
          if (_progress != null) LinearProgressIndicator(value: _progress),
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_status, style: const TextStyle(color: Colors.white60))),
          FilledButton(onPressed: _progress == null ? _import : null, child: const Text('Importar')),
        ]),
      );
}
