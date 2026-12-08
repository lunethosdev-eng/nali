import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:nali/services/settings_service.dart';

/// In-app gallery (PhotoManager) — no system picker UI.
class NaliGalleryPicker {
  static Future<Uint8List?> pickImage(BuildContext context) async {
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
    return showModalBottomSheet<Uint8List>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => const _GallerySheet(),
    );
  }
}

class _GallerySheet extends StatefulWidget {
  const _GallerySheet();
  @override
  State<_GallerySheet> createState() => _GallerySheetState();
}

class _GallerySheetState extends State<_GallerySheet> {
  final List<AssetEntity> _assets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.image,
      onlyAll: true,
    );
    if (paths.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    final album = paths.first;
    final list = await album.getAssetListPaged(page: 0, size: 120);
    if (mounted) {
      setState(() {
        _assets.addAll(list);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.72;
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
                const Text('Galería',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white54),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Color(0xfffc3c44)))
                : _assets.isEmpty
                    ? const Center(
                        child: Text('Sin fotos',
                            style: TextStyle(color: Colors.white54)))
                    : GridView.builder(
                        padding: const EdgeInsets.all(8),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                        ),
                        itemCount: _assets.length,
                        itemBuilder: (_, i) {
                          final a = _assets[i];
                          return FutureBuilder<Uint8List?>(
                            future: a.thumbnailDataWithSize(
                                const ThumbnailSize(300, 300)),
                            builder: (context, snap) {
                              final bytes = snap.data;
                              return GestureDetector(
                                onTap: () async {
                                  final full = await a.originBytes;
                                  if (context.mounted) {
                                    Navigator.pop(context, full);
                                  }
                                },
                                child: bytes == null
                                    ? const ColoredBox(color: Color(0xFF1A1A1E))
                                    : Image.memory(bytes, fit: BoxFit.cover),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
