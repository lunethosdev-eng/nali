import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_sheet.dart';

/// Custom in-app image picker with Liquid Glass, album tabs and camera.
/// Sources: Recientes / albums from device, and Camera capture.
class NaliGalleryPicker {
  static Future<Uint8List?> pickImage(
    BuildContext context, {
    bool allowCamera = true,
  }) async {
    final t = (String es, String en) =>
        SettingsService.instance.locale == 'en' ? en : es;

    final perm = await PhotoManager.requestPermissionExtend();
    if (!perm.isAuth && !perm.hasAccess) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t(
            'Permiso de fotos requerido',
            'Photos permission required',
          )),
        ));
      }
      await PhotoManager.openSetting();
      return null;
    }

    if (!context.mounted) return null;

    return showLiquidSheet<Uint8List>(
      context: context,
      maxHeightFactor: 0.82,
      child: _GallerySheet(allowCamera: allowCamera),
    );
  }

  /// Temp [File] for callers that need a path (avatar / banner).
  static Future<File?> pickImageFile(
    BuildContext context, {
    bool allowCamera = true,
  }) async {
    final bytes = await pickImage(context, allowCamera: allowCamera);
    if (bytes == null) return null;
    final dir = await Directory.systemTemp.createTemp('nali_pick');
    final file = File(
      '${dir.path}/pick_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await file.writeAsBytes(bytes);
    return file;
  }
}

class _GallerySheet extends StatefulWidget {
  const _GallerySheet({this.allowCamera = true});
  final bool allowCamera;

  @override
  State<_GallerySheet> createState() => _GallerySheetState();
}

class _GallerySheetState extends State<_GallerySheet> {
  List<AssetPathEntity> _albums = [];
  int _albumIndex = 0;
  final List<AssetEntity> _assets = [];
  bool _loading = true;
  bool _loadingMore = false;
  int _page = 0;
  static const _pageSize = 80;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _initAlbums();
  }

  Future<void> _initAlbums() async {
    setState(() {
      _loading = true;
      _assets.clear();
      _page = 0;
    });
    try {
      final paths = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        onlyAll: false,
      );
      paths.sort((a, b) {
        final an = a.name.toLowerCase();
        final bn = b.name.toLowerCase();
        int score(String n) {
          if (n.contains('recent') ||
              n.contains('reciente') ||
              n == 'all' ||
              n.contains('todas')) {
            return 0;
          }
          if (n.contains('camera') ||
              n.contains('cámara') ||
              n.contains('camara')) {
            return 1;
          }
          return 2;
        }

        final c = score(an).compareTo(score(bn));
        if (c != 0) return c;
        return an.compareTo(bn);
      });
      if (!mounted) return;
      setState(() {
        _albums = paths;
        _albumIndex = 0;
      });
      await _loadPage(reset: true);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadPage({bool reset = false}) async {
    if (_albums.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (reset) {
      _page = 0;
      _assets.clear();
    }
    setState(() {
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final album = _albums[_albumIndex.clamp(0, _albums.length - 1)];
      final list =
          await album.getAssetListPaged(page: _page, size: _pageSize);
      if (!mounted) return;
      setState(() {
        _assets.addAll(list);
        _page++;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _openCamera() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 92,
      );
      if (x == null) return;
      final bytes = await x.readAsBytes();
      if (mounted) Navigator.pop(context, bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
  }

  Future<void> _select(AssetEntity asset) async {
    final file = await asset.file;
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (mounted) Navigator.pop(context, bytes);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.78;
    return SizedBox(
      height: h,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('Elegir imagen', 'Choose image'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (widget.allowCamera)
                  IconButton(
                    onPressed: _openCamera,
                    icon: const Icon(Icons.photo_camera_rounded,
                        color: Colors.white70),
                    tooltip: t('Cámara', 'Camera'),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: _albums.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final selected = i == _albumIndex;
                final name = _albums[i].name;
                return GestureDetector(
                  onTap: () async {
                    if (i == _albumIndex) return;
                    setState(() => _albumIndex = i);
                    await _loadPage(reset: true);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xfffc3c44)
                          : Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      name,
                      style: TextStyle(
                        color: selected
                            ? Colors.white
                            : Colors.white.withOpacity(0.75),
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                      color: Color(0xfffc3c44),
                      strokeWidth: 2.4,
                    ),
                  )
                : _assets.isEmpty
                    ? Center(
                        child: Text(
                          t('No hay fotos aquí', 'No photos here'),
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.5)),
                        ),
                      )
                    : NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (n.metrics.pixels >
                                  n.metrics.maxScrollExtent - 200 &&
                              !_loadingMore) {
                            _loadPage();
                          }
                          return false;
                        },
                        child: GridView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                          ),
                          itemCount: _assets.length + (_loadingMore ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (i >= _assets.length) {
                              return const Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xfffc3c44),
                                  ),
                                ),
                              );
                            }
                            final asset = _assets[i];
                            return FutureBuilder<Uint8List?>(
                              future: asset.thumbnailDataWithSize(
                                const ThumbnailSize(300, 300),
                              ),
                              builder: (context, snap) {
                                return GestureDetector(
                                  onTap: () => _select(asset),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: snap.data != null
                                        ? Image.memory(
                                            snap.data!,
                                            fit: BoxFit.cover,
                                            gaplessPlayback: true,
                                          )
                                        : Container(
                                            color:
                                                Colors.white.withOpacity(0.06),
                                          ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
