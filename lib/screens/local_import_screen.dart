import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/local_music_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/context_menu.dart';

class LocalImportScreen extends StatefulWidget {
  const LocalImportScreen({super.key});

  @override
  State<LocalImportScreen> createState() => _LocalImportScreenState();
}

class _LocalImportScreenState extends State<LocalImportScreen> {
  final _selected = <String>{};
  bool _selectMode = false;
  bool _busy = false;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    LocalMusicService.instance.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _pickFiles() async {
    setState(() => _busy = true);
    final n = await LocalMusicService.instance.pickFiles();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(t('Importadas: $n', 'Imported: $n')),
        backgroundColor: const Color(0xFF1A1A1E),
      ),
    );
  }

  Future<void> _pickFolder() async {
    setState(() => _busy = true);
    final n = await LocalMusicService.instance.pickFolder();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(t('Desde carpeta: $n', 'From folder: $n')),
        backgroundColor: const Color(0xFF1A1A1E),
      ),
    );
  }

  void _toggleSelect(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    await LocalMusicService.instance.removeByIds(_selected);
    setState(() {
      _selected.clear();
      _selectMode = false;
    });
  }

  Future<void> _playSelected() async {
    final tracks = LocalMusicService.instance.tracks
        .where((t) => _selected.contains(t['id']?.toString()))
        .toList();
    if (tracks.isEmpty) return;
    await PlayerController.instance.playPlaylist(tracks);
  }

  void _showItemMenu(Map<String, dynamic> track) {
    final id = (track['id'] ?? '').toString();
    showPokkeContextMenu(
      context: context,
      items: [
        ContextMenuItem(
          icon: Icons.play_arrow_rounded,
          label: t('Reproducir', 'Play'),
          onTap: () => PlayerController.instance.playSong(track),
        ),
        ContextMenuItem(
          icon: Icons.playlist_add,
          label: t('Reproducir siguientes', 'Play next in queue'),
          onTap: () {
            final all = LocalMusicService.instance.tracks;
            final idx = all.indexWhere((e) => e['id'] == id);
            PlayerController.instance.playPlaylist(
              all,
              startIndex: idx >= 0 ? idx : 0,
            );
          },
        ),
        ContextMenuItem(
          icon: Icons.check_circle_outline,
          label: t('Seleccionar', 'Select'),
          onTap: () {
            setState(() {
              _selectMode = true;
              _selected.add(id);
            });
          },
        ),
        ContextMenuItem(
          icon: Icons.delete_outline,
          label: t('Quitar de biblioteca local', 'Remove from local library'),
          destructive: true,
          onTap: () async {
            await LocalMusicService.instance.removeByIds([id]);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LocalMusicService.instance,
      builder: (context, _) {
        final tracks = LocalMusicService.instance.tracks;
        return Scaffold(
          backgroundColor: Colors.black,
          body: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverAppBar.large(
                backgroundColor: Colors.black,
                surfaceTintColor: Colors.transparent,
                foregroundColor: Colors.white,
                title: Text(t('Música local', 'Local music'),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                actions: [
              if (_selectMode) ...[
                IconButton(
                  tooltip: t('Reproducir', 'Play'),
                  onPressed: _selected.isEmpty ? null : _playSelected,
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
                IconButton(
                  tooltip: t('Eliminar', 'Delete'),
                  onPressed: _selected.isEmpty ? null : _deleteSelected,
                  icon: const Icon(Icons.delete_outline, color: Color(0xfffc3c44)),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _selectMode = false;
                    _selected.clear();
                  }),
                  child: Text(t('Listo', 'Done'),
                      style: const TextStyle(color: Colors.white70)),
                ),
              ] else
                IconButton(
                  tooltip: t('Seleccionar', 'Select'),
                  onPressed: () => setState(() => _selectMode = true),
                  icon: const Icon(Icons.checklist_rtl),
                ),
            ],
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                sliver: SliverList.list(children: [
                  Row(children: [
                    Expanded(
                        child: _actionChip(Icons.add_rounded,
                            t('Canciones', 'Songs'), _busy ? null : _pickFiles)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: _actionChip(Icons.folder_rounded,
                            t('Carpeta', 'Folder'), _busy ? null : _pickFolder)),
                  ]),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(color: Color(0xfffc3c44)),
                    ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                      child: Text(
                          t('${tracks.length} canciones', '${tracks.length} tracks'),
                          style: const TextStyle(color: Colors.white54)),
                    ),
                    if (tracks.isNotEmpty) ...[
                      TextButton(
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: const Color(0xFF1A1A1E),
                              title: Text(t('Vaciar local', 'Clear local'),
                                  style: const TextStyle(color: Colors.white)),
                              content: Text(
                                t('¿Quitar todas las canciones importadas?',
                                    'Remove all imported tracks?'),
                                style: const TextStyle(color: Colors.white70),
                              ),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: Text(t('Cancelar', 'Cancel'))),
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: Text(t('Vaciar', 'Clear'),
                                        style: const TextStyle(
                                            color: Color(0xfffc3c44)))),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await LocalMusicService.instance.clearAll();
                          }
                        },
                        child: Text(t('Vaciar', 'Clear'),
                            style: const TextStyle(color: Colors.white38)),
                      ),
                      IconButton(
                        tooltip: t('Aleatorio', 'Shuffle'),
                        color: Colors.white,
                        icon: const Icon(Icons.shuffle_rounded),
                        onPressed: () => PlayerController.instance.playPlaylist(
                            List<Map<String, dynamic>>.from(tracks)..shuffle()),
                      ),
                      IconButton.filled(
                        style: IconButton.styleFrom(
                            backgroundColor: const Color(0xfffc3c44)),
                        icon: const Icon(Icons.play_arrow_rounded,
                            color: Colors.white),
                        onPressed: () =>
                            PlayerController.instance.playPlaylist(tracks),
                      ),
                    ],
                  ]),
                ]),
              ),
              if (tracks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.library_music_rounded,
                          size: 72, color: Colors.white24),
                      const SizedBox(height: 16),
                      Text(t('Tu música, aquí', 'Your music, here'),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w700)),
                    ],
                  ),
                )
              else
                SliverList.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, i) {
                    final track = tracks[i];
                    final id = '${track['id'] ?? ''}';
                    final selected = _selected.contains(id);
                    return TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 420),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, child) => Opacity(
                          opacity: v,
                          child: Transform.translate(
                              offset: Offset(0, 18 * (1 - v)), child: child)),
                      child: ListTile(
                        contentPadding:
                            const EdgeInsets.only(left: 20, right: 8),
                        selected: selected,
                        leading: AnimatedContainer(
                          duration: const Duration(milliseconds: 260),
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xfffc3c44)
                                : const Color(0xFF1C1C1E),
                            borderRadius:
                                BorderRadius.circular(selected ? 24 : 10),
                          ),
                          child: Icon(
                              selected
                                  ? Icons.check_rounded
                                  : Icons.music_note_rounded,
                              color: Colors.white70),
                        ),
                        title: Text('${track['title'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white)),
                        subtitle: Text('${track['artist'] ?? ''}',
                            maxLines: 1,
                            style: const TextStyle(color: Colors.white54)),
                        trailing: _selectMode
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.more_horiz_rounded,
                                    color: Colors.white38),
                                onPressed: () => _showItemMenu(track),
                              ),
                        onTap: () => _selectMode
                            ? _toggleSelect(id)
                            : PlayerController.instance
                                .playPlaylist(tracks, startIndex: i),
                        onLongPress: () {
                          HapticFeedback.mediumImpact();
                          _selectMode ? _toggleSelect(id) : _showItemMenu(track);
                        },
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          ),
        );
      },
    );
  }

  Widget _actionChip(IconData icon, String label, VoidCallback? onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: LiquidGlass(
          blur: 18,
          opacity: 0.1,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: const Color(0xfffc3c44), size: 22),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
