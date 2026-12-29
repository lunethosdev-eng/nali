import 'package:flutter/foundation.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/widgets/nali_gallery_picker.dart';
import 'dart:typed_data';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/mangadex_service.dart';
import 'package:nali/services/nali_share_cards.dart';
// profile theme via SettingsService
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/liquid_share_sheet.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/screens/profile_style_marketplace_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  final _displayNameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _pronounsCtrl = TextEditingController();
  final _statusCtrl = TextEditingController();
  final _badgesCtrl = TextEditingController();
  final List<Map<String, String?>> _favoriteMangas = [];
  final _linkLabelCtrl = TextEditingController();
  final _linkUrlCtrl = TextEditingController();
  bool _isPublic = true;
  bool _showListening = true;
  String? _avatarUrl;
  String? _bannerUrl;
  File? _newAvatar;
  Uint8List? _newAvatarBytes;
  Uint8List? _newBannerBytes;
  File? _newBanner;
  bool _loading = true;
  bool _saving = false;
  String _theme = 'default';
  final _profileBackgroundCtrl = TextEditingController();
  String _profileStyleId = 'classic';
  String _nameplateStyle = 'aurora';
  String _nameColor = '#F3F2FA';
  String _nameFont = 'default';
  String _nameplatePrimaryColor = '#355C9A';
  String _nameplateSecondaryColor = '#7C4C9D';
  final _picker = ImagePicker();

  final _themes = <String, List<Color>>{
    'default': [const Color(0xFF0C0C0E), const Color(0xFF1A1A1E)],
    'sunset': [const Color(0xFF2D1B0E), const Color(0xFFfc3c44)],
    'ocean': [const Color(0xFF0A1628), const Color(0xFF1B6CA8)],
    'violet': [const Color(0xFF1A0A2E), const Color(0xFF9B59B6)],
    'mint': [const Color(0xFF0A1F1A), const Color(0xFF2ECC71)],
    'gold': [const Color(0xFF1A1508), const Color(0xFFD4AF37)],
    'rose': [const Color(0xFF1A0A12), const Color(0xFFE91E63)],
    'cyber': [const Color(0xFF050510), const Color(0xFF00E5FF)],
    'ember': [const Color(0xFF1A0C05), const Color(0xFFFF6D00)],
    'retro': [const Color(0xFF241A16), const Color(0xFFC58B55)],
    'retro_anime': [const Color(0xFF171A2D), const Color(0xFFED9DB7)],
  };
  String _effect = 'glass';
  final _effects = const ['none', 'glass', 'parallax', 'glow'];
  final _frames = const ['none', 'ring', 'neon', 'pixel', 'soft'];
  String _frame = 'none';

  String t(String es, String en) => SettingsService.instance.locale == 'en' ? en : es;

  @override
  void dispose() {
    _displayNameCtrl.dispose();
    _usernameCtrl.dispose();
    _bioCtrl.dispose();
    _pronounsCtrl.dispose();
    _statusCtrl.dispose();
    _badgesCtrl.dispose();
    _linkLabelCtrl.dispose();
    _linkUrlCtrl.dispose();
    _profileBackgroundCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final profile = await SupabaseService.getProfile();
    if (profile != null) {
      _displayNameCtrl.text = profile['display_name'] ?? '';
      _usernameCtrl.text = profile['username'] ?? '';
      _bioCtrl.text = profile['bio'] ?? '';
      _pronounsCtrl.text = profile['pronouns'] ?? '';
      _statusCtrl.text = profile['status_text'] ?? '';
      _badgesCtrl.text = profile['badges'] ?? '';
      final mangasValue = profile['favorite_mangas'];
      final rawMangas = mangasValue is String ? mangasValue : jsonEncode(mangasValue ?? []);
      _favoriteMangas.clear();
      try {
        final decoded = jsonDecode(rawMangas);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && (item['title']?.toString().trim().isNotEmpty ?? false)) {
              _favoriteMangas.add({
                'id': item['id']?.toString() ?? '',
                'title': item['title'].toString(),
                'cover': item['cover']?.toString(),
              });
            }
          }
        }
      } catch (_) {}
      _linkLabelCtrl.text = profile['link_label'] ?? '';
      _linkUrlCtrl.text = profile['link_url'] ?? '';
      _isPublic = profile['is_public'] != false;
      _showListening = profile['show_listening'] != false;
      _avatarUrl = profile['avatar_url'];
      _bannerUrl = profile['banner_url'];
      _profileBackgroundCtrl.text = profile['profile_background_url']?.toString() ?? '';
      _profileStyleId = profile['profile_style_id']?.toString() ?? 'classic';
      _nameplateStyle = profile['nameplate_style']?.toString() ?? 'aurora';
      _nameColor = profile['name_color']?.toString() ?? '#F3F2FA';
      _nameFont = profile['name_font']?.toString() ?? 'default';
      _nameplatePrimaryColor = profile['nameplate_primary_color']?.toString() ?? '#355C9A';
      _nameplateSecondaryColor = profile['nameplate_secondary_color']?.toString() ?? '#7C4C9D';
      _theme = profile['theme']?.toString()
          ?? SettingsService.instance.profileTheme
          ?? 'default';
      _effect = profile['effect']?.toString()
          ?? SettingsService.instance.profileEffect
          ?? 'glass';
      _frame = profile['frame']?.toString()
          ?? SettingsService.instance.profileFrame
          ?? 'none';
    }
    if (mounted) setState(() => _loading = false);
  }

  String _mangaJsonFromSelected() => jsonEncode(_favoriteMangas.take(12).map((item) => {
    'id': item['id'] ?? '',
    'title': item['title'] ?? '',
    'cover': item['cover'],
  }).toList());

  Future<void> _showMangaPicker() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _MangaPickerDialog(
        search: (query) => MangaDexService.instance.search(query),
        selectedIds: _favoriteMangas.map((m) => m['id'] ?? '').toSet(),
        onSelect: (item) {
          if (_favoriteMangas.length >= 12 || _favoriteMangas.any((m) => m['id'] == item['id'])) return;
          setState(() => _favoriteMangas.add(item));
        },
        count: _favoriteMangas.length,
        onCountChanged: () => setState(() {}),
        strings: (es, en) => t(es, en),
      ),
    );
  }


  Future<void> _pickMedia({required bool isAvatar}) async {
    // Custom in-app gallery (PhotoManager) — not system Google Photos.
    final bytes = await NaliGalleryPicker.pickImage(context);
    if (bytes == null) return;
    setState(() {
      if (isAvatar) {
        _newAvatarBytes = bytes;
        _newBannerBytes = _newBannerBytes;
      } else {
        _newBannerBytes = bytes;
      }
    });
    if (!kIsWeb) {
      try {
        final dir = await getTemporaryDirectory();
        final f = File(
            '${dir.path}/nali_${isAvatar ? 'avatar' : 'banner'}_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await f.writeAsBytes(bytes);
        setState(() {
          if (isAvatar) {
            _newAvatar = f;
          } else {
            _newBanner = f;
          }
        });
      } catch (e) {
        debugPrint('temp file write failed (ok on web): $e');
      }
    }
  }

  Future<String?> _uploadBytes(Uint8List bytes, String folder) async {
    final userId = SupabaseService.currentUser?.id;
    if (userId == null) throw Exception('Debes iniciar sesión para subir fotos');
    final bucket = folder == 'banners' ? 'banners' : 'avatars';
    final path = '$userId/${DateTime.now().millisecondsSinceEpoch}.jpg';
    try {
      await SupabaseService.kokoro.storage.from(bucket).uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(
          upsert: true,
          contentType: 'image/jpeg',
          cacheControl: '3600',
        ),
      );
      return SupabaseService.kokoro.storage.from(bucket).getPublicUrl(path);
    } catch (e) {
      throw Exception(
        'No se pudo subir ${folder == 'banners' ? 'el banner' : 'el avatar'} al bucket $bucket. '
        'Comprueba que exista y que sus políticas Storage permitan subir archivos al directorio del usuario. Detalle: $e',
      );
    }
  }

  Future<String?> _uploadFile(File file, String folder) async {
    final bytes = await file.readAsBytes();
    return _uploadBytes(bytes, folder);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      String? avatar = _avatarUrl;
      String? banner = _bannerUrl;
      if (_newAvatarBytes != null) {
        avatar = await _uploadBytes(_newAvatarBytes!, 'avatars');
      } else if (_newAvatar != null) {
        avatar = await _uploadFile(_newAvatar!, 'avatars');
      }
      if (_newBannerBytes != null) {
        banner = await _uploadBytes(_newBannerBytes!, 'banners');
      } else if (_newBanner != null) {
        banner = await _uploadFile(_newBanner!, 'banners');
      }
      await SupabaseService.updateProfile(
        displayName: _displayNameCtrl.text.trim(),
        bio: _bioCtrl.text.trim(),
        avatarUrl: avatar,
        bannerUrl: banner,
        username: _usernameCtrl.text.trim().isEmpty ? null : _usernameCtrl.text.trim(),
        pronouns: _pronounsCtrl.text,
        statusText: _statusCtrl.text,
        badges: _badgesCtrl.text,
        isPublic: _isPublic,
        linkLabel: _linkLabelCtrl.text,
        linkUrl: _linkUrlCtrl.text,
        showListening: _showListening,
        favoriteMangas: _mangaJsonFromSelected(),
        theme: _theme,
        effect: _effect,
        frame: _frame,
        profileBackgroundUrl: _profileBackgroundCtrl.text.trim(),
        profileStyleId: _profileStyleId,
        nameplateStyle: _nameplateStyle,
        nameColor: _nameColor,
        nameFont: _nameFont,
        nameplatePrimaryColor: _nameplatePrimaryColor,
        nameplateSecondaryColor: _nameplateSecondaryColor,
      );
      SettingsService.instance.profileTheme = _theme;
      SettingsService.instance.profileEffect = _effect;
      SettingsService.instance.profileFrame = _frame;
      await SettingsService.instance.save();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('Perfil guardado', 'Profile saved')), backgroundColor: const Color(0xfffc3c44)),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _shareProfile() async {
    final name = _displayNameCtrl.text.trim().isEmpty ? 'Nali' : _displayNameCtrl.text.trim();
    final id = SupabaseService.currentUser?.id ?? '';
    if (id.isEmpty) return;
    final link = NaliLinks.profile(id).toString();
    final handle = _usernameCtrl.text.trim().isEmpty ? name : _usernameCtrl.text.trim();
    // Custom Liquid Glass sheet (not the system "1 elemento" sheet).
    await LiquidShareSheet.show(
      context,
      title: name,
      subtitle: '@$handle',
        link: link,
      shareText: '🎵 $name · Nali\n@$handle\n$link',
    );
  }


  int _tab = 0;

  Widget _applyEffect(Widget child) {
    switch (_effect) {
      case 'glass':
        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              child,
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white.withOpacity(0.18)),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withOpacity(0.12),
                          Colors.white.withOpacity(0.02),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      case 'glow':
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: (_themes[_theme] ?? _themes['default']!).last
                    .withOpacity(0.55),
                blurRadius: 28,
                spreadRadius: 2,
              ),
            ],
          ),
          child: child,
        );
      case 'parallax':
        return Transform(
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.001)
            ..rotateX(-0.04)
            ..rotateY(0.03),
          alignment: Alignment.center,
          child: child,
        );
      default:
        return child;
    }
  }

  Widget _profileField(TextEditingController controller, String label, {String? hint, int maxLines = 1, TextInputType? keyboardType}) {
    return LiquidGlass(
      blur: 14, opacity: 0.08, borderRadius: BorderRadius.circular(14),
      child: TextField(
        controller: controller, maxLines: maxLines, keyboardType: keyboardType,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          labelText: label, hintText: hint,
          labelStyle: TextStyle(color: Colors.white.withOpacity(0.45)),
          hintStyle: TextStyle(color: Colors.white.withOpacity(0.25)),
          border: InputBorder.none, contentPadding: const EdgeInsets.all(14),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = _themes[_theme] ?? _themes['default']!;
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0C0C0E),
        body: Center(child: CircularProgressIndicator(color: Color(0xfffc3c44))),
      );
    }
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors[1].withOpacity(0.55), colors[0], const Color(0xFF0C0C0E)],
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Row(children: [
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new_rounded,
                        color: Colors.white, size: 20)),
                Expanded(
                    child: Text(t('Editar perfil', 'Edit profile'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w800))),
                IconButton(
                    onPressed: _shareProfile,
                    icon: const Icon(Icons.ios_share_rounded,
                        color: Colors.white70)),
                FilledButton(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black),
                    child: Text(t('Guardar', 'Save'))),
              ]),
              const SizedBox(height: 8),
              // Banner
              GestureDetector(
                onTap: () => _pickMedia(isAvatar: false),
                child: _applyEffect(Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        height: 140,
                        width: double.infinity,
                        child: _newBannerBytes != null
                            ? Image.memory(_newBannerBytes!, fit: BoxFit.cover)
                            : (_newBanner != null
                                ? Image.file(_newBanner!, fit: BoxFit.cover)
                                : (_bannerUrl != null
                                    ? Image.network(_bannerUrl!, fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(color: colors[1].withOpacity(0.4)))
                                    : Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(colors: colors),
                                        ),
                                      ))),
                      ),
                    ),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: LiquidGlass(
                        blur: 12,
                        opacity: 0.2,
                        borderRadius: BorderRadius.circular(20),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Text(t('Cambiar banner', 'Change banner'),
                              style: const TextStyle(color: Colors.white, fontSize: 12)),
                        ),
                      ),
                    ),
                  ],
                )),
              ),
              const SizedBox(height: 12),
              Center(
                child: GestureDetector(
                  onTap: () => _pickMedia(isAvatar: true),
                  child: Stack(
                    children: [
                      CircleAvatar(
                        radius: 48,
                        backgroundColor: Colors.white12,
                        backgroundImage: (_newAvatarBytes != null)
                            ? MemoryImage(_newAvatarBytes!)
                            : (_newAvatar != null
                                ? FileImage(_newAvatar!)
                                : (_avatarUrl != null ? NetworkImage(_avatarUrl!) as ImageProvider : null)),
                        child: (_newAvatarBytes == null && _newAvatar == null && _avatarUrl == null)
                            ? const Icon(Icons.person, size: 40, color: Colors.white38)
                            : null,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(color: Color(0xfffc3c44), shape: BoxShape.circle),
                          child: const Icon(Icons.camera_alt, size: 16, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(t('Toca para cambiar (JPG, PNG, GIF)', 'Tap to change (JPG, PNG, GIF)'),
                    style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 12)),
              ),
              const SizedBox(height: 20),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 0, label: Text(t('Perfil', 'Profile'))),
                  ButtonSegment(value: 1, label: Text(t('Estilo', 'Style'))),
                  ButtonSegment(value: 2, label: Text(t('Privacidad', 'Privacy'))),
                ],
                selected: {_tab},
                onSelectionChanged: (v) => setState(() => _tab = v.first),
              ),
              TweenAnimationBuilder<double>(
                key: ValueKey(_tab),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (_, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(
                        offset: Offset(0, 22 * (1 - v)), child: child)),
                child: Container(
                  margin: const EdgeInsets.only(top: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_tab == 0) ...[
              LiquidGlass(
                blur: 14,
                opacity: 0.08,
                borderRadius: BorderRadius.circular(14),
                child: TextField(
                  controller: _displayNameCtrl,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: t('Nombre / Nickname', 'Name / Nickname'),
                    labelStyle: TextStyle(color: Colors.white.withOpacity(0.45)),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.all(14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LiquidGlass(
                blur: 14,
                opacity: 0.08,
                borderRadius: BorderRadius.circular(14),
                child: TextField(
                  controller: _bioCtrl,
                  maxLines: 3,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Bio',
                    labelStyle: TextStyle(color: Colors.white.withOpacity(0.45)),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.all(14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _profileField(_usernameCtrl, t('Nombre de usuario', 'Username'), hint: '@usuario'),
              const SizedBox(height: 12),
              _profileField(_pronounsCtrl, t('Pronombres (opcional)', 'Pronouns (optional)')),
              const SizedBox(height: 12),
              _profileField(_statusCtrl, t('Estado', 'Status'), hint: t('¿Qué estás haciendo?', 'What are you up to?')),
              const SizedBox(height: 12),
              _profileField(_badgesCtrl, t('Insignias', 'Badges'), hint: t('Separadas por comas', 'Comma separated')),
              const SizedBox(height: 12),
              Text(t('Mangas favoritos', 'Favorite manga'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _favoriteMangas.map((m) {
                  final cover = (m['cover'] ?? '').toString();
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 88,
                        decoration: BoxDecoration(
                          color: Colors.white10,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(12)),
                              child: AspectRatio(
                                aspectRatio: 0.7,
                                child: cover.startsWith('http')
                                    ? Image.network(
                                        cover,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const ColoredBox(
                                          color: Colors.white12,
                                          child: Icon(Icons.menu_book_rounded,
                                              color: Colors.white38),
                                        ),
                                      )
                                    : const ColoredBox(
                                        color: Colors.white12,
                                        child: Icon(Icons.menu_book_rounded,
                                            color: Colors.white38),
                                      ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
                              child: Text(
                                m['title'] ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  height: 1.2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: -6,
                        right: -6,
                        child: Material(
                          color: const Color(0xFF2A2A2E),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => setState(() => _favoriteMangas
                                .removeWhere((item) => item['id'] == m['id'])),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.close, size: 14, color: Colors.white70),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _favoriteMangas.length >= 12 ? null : _showMangaPicker,
                icon: const Icon(Icons.search),
                label: Text(t('Buscar y agregar manga (${_favoriteMangas.length}/12)', 'Search and add manga (${_favoriteMangas.length}/12')),
              ),
              const SizedBox(height: 12),
              _profileField(_linkLabelCtrl, t('Etiqueta del enlace', 'Link label')),
              const SizedBox(height: 12),
              _profileField(_linkUrlCtrl, t('URL del enlace', 'Link URL'), keyboardType: TextInputType.url),
              const SizedBox(height: 8),],
                        if (_tab == 1) ...[
              Text(t('Tema del perfil', 'Profile theme'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: _themes.entries.map((e) {
                    final selected = _theme == e.key;
                    return GestureDetector(
                      onTap: () => setState(() => _theme = e.key),
                      child: Container(
                        width: 44,
                        height: 44,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: e.value),
                          border: Border.all(
                            color: selected ? Colors.white : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 18),
              Text(t('Fondo propio del perfil', 'Profile-only background'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              LiquidGlass(borderRadius: BorderRadius.circular(12), child: TextField(controller: _profileBackgroundCtrl, keyboardType: TextInputType.url, style: const TextStyle(color: Colors.white), decoration: InputDecoration(border: InputBorder.none, contentPadding: const EdgeInsets.all(12), hintText: t('URL de imagen o fondo', 'Image/background URL'), hintStyle: const TextStyle(color: Colors.white38)))),
              const SizedBox(height: 14),
              Text(t('Estilo visual', 'Visual style'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [for (final item in <String, String>{'classic':'Clásico','retro':'Retro','retro_anime':'Retro anime'}.entries) ChoiceChip(label: Text(item.value), selected: _profileStyleId == item.key, onSelected: (_) => setState(() => _profileStyleId = item.key))]),
              const SizedBox(height: 10),
              OutlinedButton.icon(onPressed: () async { final style = await Navigator.push<Map<String,dynamic>>(context, MaterialPageRoute(builder: (_) => const ProfileStyleMarketplaceScreen())); if (style != null && mounted) setState(() { _profileStyleId = style['style_key']?.toString() ?? _profileStyleId; if ((style['preview_url'] ?? '').toString().startsWith('http')) _profileBackgroundCtrl.text = style['preview_url'].toString(); }); }, icon: const Icon(Icons.storefront_rounded), label: Text(t('Explorar marketplace de estilos', 'Explore style marketplace'))),
              const SizedBox(height: 14),
              Text(t('Nameplate del nombre', 'Nameplate'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final item in <String, String>{'aurora':'Aurora','neon':'Neon','royal':'Royal','minimal':'Minimal','cyber':'Cyber'}.entries)
                  ChoiceChip(label: Text(item.value), selected: _nameplateStyle == item.key, onSelected: (_) => setState(() => _nameplateStyle = item.key), selectedColor: const Color(0xfffc3c44), backgroundColor: Colors.white10, labelStyle: TextStyle(color: _nameplateStyle == item.key ? Colors.white : Colors.white70)),
              ]),
              const SizedBox(height: 12),
              Text(t('Diseño de placa', 'Plate finish'), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, children: [
                for (final pair in <List<String>>[
                  ['#355C9A', '#7C4C9D'], ['#244A45', '#76A99A'],
                  ['#6C4B20', '#B28B43'], ['#67213E', '#293B72'],
                  ['#343A46', '#858D9C'], ['#5A315F', '#C17D9C'],
                ])
                  GestureDetector(
                    onTap: () => setState(() { _nameplatePrimaryColor = pair[0]; _nameplateSecondaryColor = pair[1]; }),
                    child: Container(width: 38, height: 30, decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(colors: [Color(int.parse(pair[0].substring(1), radix: 16) + 0xff000000), Color(int.parse(pair[1].substring(1), radix: 16) + 0xff000000)]),
                      border: Border.all(color: _nameplatePrimaryColor == pair[0] && _nameplateSecondaryColor == pair[1] ? Colors.white : Colors.white24, width: 2),
                    )),
                  ),
              ]),
              const SizedBox(height: 12),
              Text(t('Color del nombre', 'Name color'), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 12, children: [
                for (final hex in <String>['#F3F2FA','#FFB3C7','#A8D8FF','#B7F0D0','#F7D58B','#C8B6FF','#FF7B72','#FFFFFF'])
                  GestureDetector(onTap: () => setState(() => _nameColor = hex), child: Container(width: 30,height: 30,decoration: BoxDecoration(shape: BoxShape.circle,color: Color(int.parse(hex.substring(1),radix:16)+0xFF000000),border: Border.all(color: _nameColor == hex ? Colors.white : Colors.white24,width: _nameColor == hex ? 3 : 1)))),
              ]),
              const SizedBox(height: 12),
              Text(t('Tipografía del nombre', 'Name typography'), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [for (final item in <String,String>{'default':'Nali','serif':'Serif','rounded':'Rounded','mono':'Mono','display':'Display'}.entries) ChoiceChip(label: Text(item.value), selected: _nameFont == item.key, onSelected: (_) => setState(() => _nameFont = item.key), selectedColor: const Color(0xfffc3c44), backgroundColor: Colors.white10, labelStyle: TextStyle(color: _nameFont == item.key ? Colors.white : Colors.white70))]),
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerLeft, child: Container(
                padding: EdgeInsets.symmetric(horizontal: _nameplateStyle == 'minimal' ? 0 : 12, vertical: _nameplateStyle == 'minimal' ? 0 : 7),
                decoration: BoxDecoration(
                  gradient: _nameplateStyle == 'minimal' ? null : LinearGradient(colors: [Color(int.parse(_nameplatePrimaryColor.substring(1), radix: 16) + 0xff000000), Color(int.parse(_nameplateSecondaryColor.substring(1), radix: 16) + 0xff000000)]),
                  borderRadius: BorderRadius.circular(12), border: _nameplateStyle == 'minimal' ? null : Border.all(color: Colors.white24),
                ),
                child: Text(_displayNameCtrl.text.trim().isEmpty ? 'Tu nombre' : _displayNameCtrl.text.trim(), style: TextStyle(color: Color(int.parse(_nameColor.substring(1), radix: 16) + 0xFF000000), fontSize: 22, fontWeight: FontWeight.w800, fontFamily: _nameFont == 'serif' || _nameFont == 'display' ? 'serif' : (_nameFont == 'mono' ? 'monospace' : (_nameFont == 'rounded' ? 'sans-serif-rounded' : null)), letterSpacing: _nameFont == 'mono' ? 1.1 : (_nameFont == 'display' ? .7 : 0))),
              )),
              const SizedBox(height: 14),
              LiquidGlass(borderRadius: BorderRadius.circular(12), child: ListTile(leading: const Icon(Icons.dashboard_customize_rounded, color: Color(0xfffc3c44)), title: Text(t('Personalizar distribución', 'Customize layout'), style: const TextStyle(color: Colors.white)), subtitle: Text(t('Arrastra y redimensiona bloques con el dedo', 'Drag and resize blocks with your finger'), style: const TextStyle(color: Colors.white54, fontSize: 11)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () async { await Navigator.pushNamed(context, '/profile_layout'); })),
              const SizedBox(height: 18),
              Text(t('Efecto del perfil', 'Profile effect'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _effects.map((e) {
                  final selected = _effect == e;
                  final labels = {
                    'none': t('Ninguno', 'None'),
                    'glass': 'Glass',
                    'parallax': 'Parallax',
                    'glow': 'Glow',
                  };
                  return ChoiceChip(
                    label: Text(labels[e] ?? e),
                    selected: selected,
                    selectedColor: const Color(0xfffc3c44),
                    labelStyle: TextStyle(
                        color: selected ? Colors.white : Colors.white70,
                        fontWeight: FontWeight.w600),
                    backgroundColor: Colors.white10,
                    onSelected: (_) => setState(() => _effect = e),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text(t('Marco del avatar', 'Avatar frame'),
                  style: const TextStyle(
                      color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _frames.map((f) {
                  final selected = _frame == f;
                  final labels = {
                    'none': t('Ninguno', 'None'),
                    'ring': 'Ring',
                    'neon': 'Neon',
                    'pixel': 'Pixel',
                    'soft': 'Soft',
                  };
                  return ChoiceChip(
                    label: Text(labels[f] ?? f),
                    selected: selected,
                    onSelected: (_) => setState(() => _frame = f),
                    selectedColor: const Color(0xfffc3c44),
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                    backgroundColor: const Color(0xFF1A1A1E),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),],
                        if (_tab == 2) ...[
              LiquidGlass(blur: 12, opacity: 0.08, borderRadius: BorderRadius.circular(14), child: Column(children: [
                SwitchListTile(value: _isPublic, activeColor: const Color(0xfffc3c44), title: Text(t('Perfil público', 'Public profile'), style: const TextStyle(color: Colors.white)), onChanged: (v) => setState(() => _isPublic = v)),
                SwitchListTile(value: _showListening, activeColor: const Color(0xfffc3c44), title: Text(t('Mostrar actividad musical', 'Show listening activity'), style: const TextStyle(color: Colors.white)), onChanged: (v) => setState(() => _showListening = v)),
              ])),
              if (_showListening) ...[
                const SizedBox(height: 12),
                _ListeningActivityPreview(t: t),
              ],
              const SizedBox(height: 20),
              LiquidGlass(
                blur: 14,
                opacity: 0.08,
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: const Icon(Icons.playlist_play, color: Colors.white70),
                  title: Text(t('Mis playlists', 'My playlists'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Crear y compartir', 'Create and share'),
                      style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                  onTap: () => Navigator.pushNamed(context, '/playlists'),
                ),
              ),],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _MangaPickerDialog extends StatefulWidget {
  final Future<List<Map<String, String?>>> Function(String) search;
  final Set<String> selectedIds;
  final void Function(Map<String, String?>) onSelect;
  final int count;
  final VoidCallback onCountChanged;
  final String Function(String, String) strings;
  const _MangaPickerDialog({required this.search, required this.selectedIds, required this.onSelect, required this.count, required this.onCountChanged, required this.strings});
  @override
  State<_MangaPickerDialog> createState() => _MangaPickerDialogState();
}


class _MangaPickerDialogState extends State<_MangaPickerDialog> {
  final _query = TextEditingController();
  late Set<String> _selectedIds;
  late int _selectedCount;
  @override
  void initState() {
    super.initState();
    _selectedIds = Set<String>.from(widget.selectedIds);
    _selectedCount = widget.count;
  }
  List<Map<String, String?>> _results = [];
  bool _loading = false;
  String? _error;
  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.length < 2) return;
    setState(() { _loading = true; _error = null; });
    try {
      final results = await widget.search(query);
      if (mounted) setState(() { _results = results; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _results = []; _loading = false; });
    }
  }
  @override
  void dispose() { _query.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: const Color(0xFF17171B),
    title: Text(widget.strings('Buscar mangas', 'Search manga'), style: const TextStyle(color: Colors.white)),
    content: SizedBox(width: 480, height: 420, child: Column(children: [
      Row(children: [Expanded(child: TextField(controller: _query, autofocus: true, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: widget.strings('Título de manga', 'Manga title'), hintStyle: const TextStyle(color: Colors.white54)), onSubmitted: (_) => _search())), IconButton(onPressed: _loading ? null : _search, icon: const Icon(Icons.search, color: Color(0xfffc3c44)))]),
      if (_loading) const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()),
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
      Expanded(child: ListView.builder(itemCount: _results.length, itemBuilder: (_, index) {
        final item = _results[index];
        final selected = _selectedIds.contains(item['id']);
        return ListTile(dense: true, leading: item['cover'] == null ? const Icon(Icons.book_outlined, color: Colors.white54) : ClipRRect(borderRadius: BorderRadius.circular(5), child: Image.network(item['cover']!, width: 40, height: 52, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.book_outlined, color: Colors.white54))), title: Text(item['title'] ?? '', style: const TextStyle(color: Colors.white), maxLines: 2, overflow: TextOverflow.ellipsis), trailing: Icon(selected ? Icons.check_circle : Icons.add_circle_outline, color: selected ? Colors.greenAccent : Colors.white70), onTap: selected || _selectedCount >= 12 ? null : () { widget.onSelect(item); widget.onCountChanged(); setState(() { _selectedIds.add(item['id'] ?? ''); _selectedCount++; }); });
      })),
    ])),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.strings('Cerrar', 'Done')))],
  );
}

/// Live preview of what others see when "Show listening activity" is on.
class _ListeningActivityPreview extends StatefulWidget {
  const _ListeningActivityPreview({required this.t});
  final String Function(String, String) t;

  @override
  State<_ListeningActivityPreview> createState() =>
      _ListeningActivityPreviewState();
}

class _ListeningActivityPreviewState extends State<_ListeningActivityPreview> {
  String? _line;

  @override
  void initState() {
    super.initState();
    PlayerController.instance.addListener(_onPlayer);
    _loadLine();
  }

  @override
  void dispose() {
    PlayerController.instance.removeListener(_onPlayer);
    super.dispose();
  }

  void _onPlayer() {
    if (mounted) setState(() {});
    _loadLine();
  }

  Future<void> _loadLine() async {
    final song = PlayerController.instance.currentSong;
    if (song == null) {
      if (mounted) setState(() => _line = null);
      return;
    }
    try {
      final raw = await LyricsService.fetch(
        title: (song['title'] ?? '').toString(),
        artist: (song['artist'] ?? '').toString(),
      );
      if (!mounted) return;
      final pos = PlayerController.instance.position;
      String? current;
      if (raw != null && raw.isNotEmpty) {
        // Simple LRC-ish: pick the last timestamp <= position.
        final lines = raw.split(RegExp(r'\r?\n'));
        Duration best = Duration.zero;
        for (final line in lines) {
          final m = RegExp(r'\[(\d+):(\d+)(?:\.(\d+))?\](.*)').firstMatch(line);
          if (m == null) continue;
          final d = Duration(
            minutes: int.parse(m.group(1)!),
            seconds: int.parse(m.group(2)!),
            milliseconds: int.parse((m.group(3) ?? '0').padRight(3, '0').substring(0, 3)),
          );
          if (d <= pos && d >= best) {
            best = d;
            current = m.group(4)?.trim();
          }
        }
      }
      setState(() => _line = current);
    } catch (_) {
      if (mounted) setState(() => _line = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = PlayerController.instance.currentSong;
    final t = widget.t;
    return LiquidGlass(
      blur: 16,
      opacity: 0.10,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: song == null
            ? Text(
                t(
                  'Cuando reproduzcas algo, aquí se verá la canción y la letra en el momento exacto.',
                  'When you play something, the song and the lyric at the current time will appear here.',
                ),
                style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 13),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('Actividad ahora', 'Listening now'),
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.45),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    (song['title'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    (song['artist'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.55),
                      fontSize: 13,
                    ),
                  ),
                  if (_line != null && _line!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      _line!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xfffc3c44),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
