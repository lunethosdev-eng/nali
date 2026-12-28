// Vista de perfil (solo lectura). Editar abre ProfileEditScreen.

import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/listening_card.dart';
import 'package:nali/widgets/liquid_share_sheet.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/screens/playlist_detail_screen.dart';

class ProfileViewScreen extends StatefulWidget {
  final String? userId;
  const ProfileViewScreen({super.key, this.userId});

  @override
  State<ProfileViewScreen> createState() => _ProfileViewScreenState();
}

class _ProfileViewScreenState extends State<ProfileViewScreen> with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _profile;
  bool _loading = true;
  List<Map<String, dynamic>> _publicPlaylists = [];
  List<Map<String, dynamic>> _createdPlugins = [];
  bool _isFollowing = false;
  bool _isFriend = false;
  bool _socialBusy = false;
  late final AnimationController _entryController = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final Animation<double> _entryFade = CurvedAnimation(parent: _entryController, curve: Curves.easeOutCubic);
  late final Animation<Offset> _entrySlide = Tween<Offset>(begin: const Offset(0, .035), end: Offset.zero).animate(CurvedAnimation(parent: _entryController, curve: Curves.easeOutQuart));

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _entryController.forward();
    _load();
  }

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final userId = widget.userId ?? SupabaseService.currentUser?.id;
      if (userId != null && userId == SupabaseService.currentUser?.id) {
        _profile = await SupabaseService.ensureProfile();
      } else {
        _profile = userId == null ? null : await SupabaseService.kokoro.from('profiles').select().eq('id', userId).maybeSingle();
      }
      if (_profile != null && _profile!['is_public'] == false && userId != SupabaseService.currentUser?.id) _profile = null;
      if (_profile != null && userId != null && userId != SupabaseService.currentUser?.id && SupabaseService.currentUser != null) {
        final me = SupabaseService.currentUser!.id;
        try { _isFollowing = (await SupabaseService.kokoro.from('user_follows').select('follower_id').eq('follower_id', me).eq('followed_id', userId).maybeSingle()) != null; } catch (_) { _isFollowing = false; }
        try { _isFriend = (await SupabaseService.kokoro.from('friendships').select('id').eq('status', 'accepted').or('and(requester_id.eq.$me,addressee_id.eq.$userId),and(requester_id.eq.$userId,addressee_id.eq.$me)').maybeSingle()) != null; } catch (_) { _isFriend = false; }
      }
      final canShowPublicContent = _profile != null && (_profile!['is_public'] != false || userId == SupabaseService.currentUser?.id);
      if (userId != null && canShowPublicContent) {
        try {
          final rows = await SupabaseService.kokoro.from('playlists').select('id,name,description,cover_url,track_count,is_public')
              .eq('user_id', userId).eq('is_public', true).order('updated_at', ascending: false).limit(12);
          _publicPlaylists = List<Map<String, dynamic>>.from(rows);
        } catch (_) { _publicPlaylists = []; }
        try {
          final rows = await SupabaseService.kokoro.from('plugins').select('id,name,description,icon_url,banner_url,category,status,download_count')
              .eq('developer_id', userId).eq('status', 'published').order('published_at', ascending: false).limit(12);
          _createdPlugins = List<Map<String, dynamic>>.from(rows);
        } catch (_) { _createdPlugins = []; }
      }
    } catch (_) {
      _profile = null;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggleFollow() async {
    final me = SupabaseService.currentUser?.id;
    final target = widget.userId;
    if (me == null || target == null || _socialBusy) return;
    setState(() => _socialBusy = true);
    try {
      if (_isFollowing) {
        await SupabaseService.kokoro.from('user_follows').delete().eq('follower_id', me).eq('followed_id', target);
        if (mounted) setState(() => _isFollowing = false);
      } else {
        await SupabaseService.kokoro.from('user_follows').insert({'follower_id': me, 'followed_id': target});
        if (mounted) setState(() => _isFollowing = true);
      }
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo actualizar el seguimiento: $e'))); }
    finally { if (mounted) setState(() => _socialBusy = false); }
  }

  Future<void> _addFriend() async {
    final me = SupabaseService.currentUser?.id;
    final target = widget.userId;
    if (me == null || target == null || _socialBusy || _isFriend) return;
    setState(() => _socialBusy = true);
    try {
      await SupabaseService.kokoro.from('friendships').insert({'requester_id': me, 'addressee_id': target, 'status': 'pending'});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Solicitud de amistad enviada.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar la solicitud: $e'))); }
    finally { if (mounted) setState(() => _socialBusy = false); }
  }

  Future<void> _openEditor() async {
    await Navigator.pushNamed(context, '/profile_edit');
    await _load();
  }

  Future<void> _share() async {
    if (!_loading && _profile == null && widget.userId != null) return;
    final p = _profile ?? {};
    final name = (p['display_name'] ?? 'Nali').toString();
    final id = widget.userId ?? SupabaseService.currentUser?.id ?? '';
    if (id.isEmpty) return;
    final handle = (p['username'] ?? name).toString();
    final link = NaliLinks.profile(id).toString();
    await LiquidShareSheet.show(
      context,
      title: name,
      subtitle: '@$handle',
      link: link,
      shareText: '🎵 $name · Nali\n@$handle\n$link',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && _profile == null && widget.userId != null) {
      return Scaffold(backgroundColor: const Color(0xff08090d), appBar: AppBar(backgroundColor: Colors.transparent, leading: IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_rounded, color: Colors.white))), body: const Center(child: Text('Este perfil es privado o ya no está disponible.', style: TextStyle(color: Colors.white70))));
    }
    final p = _profile ?? {};
    final name = (p['display_name'] ?? t('Sin nombre', 'No name')).toString();
    final username = (p['username'] ?? '').toString();
    final pronouns = (p['pronouns'] ?? '').toString();
    final statusText = (p['status_text'] ?? '').toString();
    final badges = (p['badges'] ?? '').toString();
    final nameplateStyle = (p['nameplate_style'] ?? 'aurora').toString();
    final nameColor = (p['name_color'] ?? '#F3F2FA').toString();
    final nameFont = (p['name_font'] ?? 'default').toString();
    final bio = (p['bio'] ?? '').toString();
    final avatar = p['avatar_url'] as String?;
    final effect = (p['effect'] ?? SettingsService.instance.profileEffect ?? 'none').toString();
    final banner = p['banner_url'] as String?;
    final theme = (p['theme'] ?? SettingsService.instance.profileTheme ?? 'default').toString();
    final showListening = p['show_listening'] != false;
    final top = MediaQuery.paddingOf(context).top;
    final isOwner = SupabaseService.currentUser != null && (widget.userId == null || widget.userId == SupabaseService.currentUser?.id);
    final profileBackground = (p['profile_background_url'] ?? '').toString();
    final profileStyle = (p['profile_style_id'] ?? 'classic').toString();
    final themeColors = <String, List<Color>>{
      'default': const [Color(0xff08090d), Color(0xff171820)],
      'sunset': const [Color(0xff2d1b0e), Color(0xfffc3c44)],
      'ocean': const [Color(0xff0a1628), Color(0xff1b6ca8)],
      'violet': const [Color(0xff1a0a2e), Color(0xff713b91)],
      'mint': const [Color(0xff0a1f1a), Color(0xff238b69)],
      'gold': const [Color(0xff1a1508), Color(0xff9c7b25)],
      'rose': const [Color(0xff1a0a12), Color(0xffa52c62)],
      'cyber': const [Color(0xff050510), Color(0xff087c91)],
      'ember': const [Color(0xff1a0c05), Color(0xffa74712)],
      'retro': const [Color(0xff241a16), Color(0xff8a5c3a)],
      'retro_anime': const [Color(0xff171a2d), Color(0xff80506f)],
    };
    final profileThemeColors = themeColors[theme] ?? themeColors['default']!;
    final styleColors = profileStyle == 'retro_anime'
        ? const [Color(0xff20233b), Color(0xff5d385e)]
        : profileStyle == 'retro'
            ? const [Color(0xff2a211c), Color(0xff76533c)]
            : profileThemeColors;
    final customBlocks = _buildCustomBlocks(p, bio, showListening, theme, MediaQuery.sizeOf(context).width - 40);

    return Scaffold(
        backgroundColor: const Color(0xFF08090D),
        extendBodyBehindAppBar: true,
        body: Stack(fit: StackFit.expand, children: [
          if (profileBackground.startsWith('http')) Image.network(profileBackground, fit: BoxFit.cover, errorBuilder: (_, __, ___) => DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: styleColors)))) else DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: styleColors))),
          ColoredBox(color: profileBackground.startsWith('http') ? profileThemeColors.first.withOpacity(.34) : Colors.transparent),
          _loading
            ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            : FadeTransition(
                opacity: _entryFade,
                child: SlideTransition(
                  position: _entrySlide,
                  child: RefreshIndicator(
                    color: const Color(0xfffc3c44),
                    onRefresh: _load,
                    child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    // Banner + avatar header
                    SliverToBoxAdapter(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            height: top + 180,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              image: banner != null && banner.isNotEmpty
                                  ? DecorationImage(image: NetworkImage(banner), fit: BoxFit.cover)
                                  : null,
                              gradient: banner == null || banner.isEmpty
                                  ? const LinearGradient(
                                      colors: [Color(0xff2a1a2e), Color(0xff121018)],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    )
                                  : null,
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.56, 0.82, 1.0],
                                      colors: [
                                        Colors.black.withOpacity(0.12),
                                        Colors.transparent,
                                        profileThemeColors.first.withOpacity(0.72),
                                        profileThemeColors.first,
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 0, right: 0, bottom: 0, height: 148,
                                  child: ClipRect(
                                    child: BackdropFilter(
                                      filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              profileThemeColors.first.withOpacity(0.0),
                                              profileThemeColors.first.withOpacity(0.72),
                                              profileThemeColors.first,
                                            ],
                                            stops: const [0, .55, 1],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            top: top + 8,
                            left: 8,
                            right: 8,
                            child: Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.maybePop(context),
                                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                                ),
                                const Spacer(),
                                TextButton(
                                  onPressed: _share,
                                  child: Text(t('Compartir', 'Share'),
                                      style: const TextStyle(color: Colors.white70)),
                                ),
                                if (isOwner) TextButton(
                                  onPressed: _openEditor,
                                  child: Text(t('Editar', 'Edit'), style: const TextStyle(color: Color(0xfffc3c44), fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            left: 20,
                            bottom: -36,
                            child: _Avatar(avatar: avatar, effect: effect),
                          ),
                        ],
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 48, 20, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ProfileNameplate(
                              name: name,
                              styleId: nameplateStyle,
                              colorHex: nameColor,
                              fontId: nameFont,
                              imageUrl: p['nameplate_image_url']?.toString(),
                              primaryHex: p['nameplate_primary_color']?.toString(),
                              secondaryHex: p['nameplate_secondary_color']?.toString(),
                            ),
                            if (username.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text('@$username',
                                  style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 14)),
                            ],
                            if (pronouns.isNotEmpty || statusText.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(spacing: 8, runSpacing: 6, children: [
                                if (pronouns.isNotEmpty)
                                  _ProfileMetaPill(icon: Icons.person_outline_rounded, text: pronouns),
                                if (statusText.isNotEmpty)
                                  _ProfileMetaPill(icon: Icons.circle, text: statusText),
                              ]),
                            ],
                            if (badges.trim().isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(spacing: 6, runSpacing: 6, children: badges
                                  .split(',').map((v) => v.trim()).where((v) => v.isNotEmpty).take(8)
                                  .map((v) => _ProfileMetaPill(icon: Icons.verified_rounded, text: v)).toList()),
                            ],
                            if (!isOwner && SupabaseService.currentUser != null) ...[
                              const SizedBox(height: 14),
                              Wrap(spacing: 10, children: [
                                OutlinedButton.icon(onPressed: _socialBusy ? null : _toggleFollow, icon: Icon(_isFollowing ? Icons.check : Icons.person_add_alt_1), label: Text(_isFollowing ? t('Siguiendo', 'Following') : t('Seguir', 'Follow'))),
                                if (SettingsService.instance.flag('beta_social')) OutlinedButton.icon(onPressed: _socialBusy || _isFriend ? null : _addFriend, icon: const Icon(Icons.group_add_outlined), label: Text(_isFriend ? t('Amigos', 'Friends') : t('Agregar', 'Add friend'))),
                              ]),
                            ],
                            const SizedBox(height: 18),
                            customBlocks,
                            if (_publicPlaylists.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              _sectionHeading(t('Playlists públicas', 'Public playlists')),
                              const SizedBox(height: 10),
                              SizedBox(height: 150, child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: _publicPlaylists.length, separatorBuilder: (_, __) => const SizedBox(width: 10), itemBuilder: (ctx, i) {
                                final item = _publicPlaylists[i]; final cover = item['cover_url']?.toString() ?? '';
                                return SizedBox(width: 126, child: GestureDetector(onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlist: item))), child: LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(14)), child: cover.startsWith('http') ? Image.network(cover, height: 92, width: 126, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _playlistPlaceholder()) : _playlistPlaceholder()),
                                  Padding(padding: const EdgeInsets.all(8), child: Text(item['name']?.toString() ?? 'Playlist', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12))),
                                  Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('${item['track_count'] ?? 0} canciones', style: const TextStyle(color: Colors.white54, fontSize: 10))),
                                ]))));
                              })),
                            ],
                            if (_createdPlugins.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              _sectionHeading(t('Plugins creados', 'Created plugins')),
                              const SizedBox(height: 10),
                              for (final plugin in _createdPlugins) Padding(padding: const EdgeInsets.only(bottom: 8), child: LiquidGlass(borderRadius: BorderRadius.circular(14), child: ListTile(
                                leading: CircleAvatar(backgroundColor: Colors.white10, backgroundImage: (plugin['icon_url']?.toString().startsWith('http') ?? false) ? NetworkImage(plugin['icon_url'].toString()) : null, child: plugin['icon_url'] == null ? const Icon(Icons.extension_rounded, color: Colors.white54) : null),
                                title: Text(plugin['name']?.toString() ?? 'Plugin', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                                subtitle: Text(plugin['description']?.toString() ?? plugin['category']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11)),
                                trailing: Text('${plugin['download_count'] ?? 0}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                              ))),
                            ],
                            const SizedBox(height: 18),
                            const SizedBox(height: 28),
                            if (isOwner) LiquidGlass(
                              borderRadius: BorderRadius.circular(16),
                              child: ListTile(
                                leading: const Icon(Icons.edit_outlined, color: Color(0xfffc3c44)),
                                title: Text(t('Editar perfil', 'Edit profile'),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  t('Avatar, banner, bio, tema y efectos',
                                      'Avatar, banner, bio, theme and effects'),
                                  style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                                ),
                                trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                                onTap: _openEditor,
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
        ]),
      );
  }

  Widget _sectionHeading(String value) => Text(value, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700));

  Widget _playlistPlaceholder() => Container(height: 92, width: 126, color: Colors.white10, child: const Icon(Icons.queue_music_rounded, color: Colors.white38));

  Widget _buildCustomBlocks(Map<String, dynamic> profile, String bio, bool showListening, String theme, double availableWidth) {
    final raw = profile['profile_layout'];
    List<Map<String, dynamic>> blocks = [];
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) blocks = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {}
    if (blocks.isEmpty) {
      blocks = [
        {'id':'bio','span':2,'height':112.0,'visible':true},
        {'id':'listening','span':2,'height':126.0,'visible':true},
        {'id':'manga','span':1,'height':150.0,'visible':true},
        {'id':'links','span':2,'height':92.0,'visible':true},
      ];
    }
    final mangaRaw = profile['favorite_mangas'];
    List<dynamic> mangas = [];
    try { final decoded = mangaRaw is String ? jsonDecode(mangaRaw) : mangaRaw; if (decoded is List) mangas = decoded; } catch (_) {}
    final children = <Widget>[];
    var visibleBlockIndex = 0;
    for (final block in blocks) {
      if (block['visible'] == false) continue;
      final id = block['id']?.toString();
      Widget? child;
      switch (id) {
        case 'bio':
          if (bio.isNotEmpty) child = LiquidGlass(borderRadius: BorderRadius.circular(16), child: Padding(padding: const EdgeInsets.all(14), child: Text(bio, style: TextStyle(color: Colors.white.withOpacity(0.82), fontSize: 14, height: 1.4))));
          break;
        case 'listening':
          if (showListening) child = ListeningCard(themeId: theme, editable: false);
          break;
        case 'manga':
          if (mangas.isNotEmpty) child = LiquidGlass(borderRadius: BorderRadius.circular(16), child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children:[Text(t('Mangas favoritos','Favorite manga'),style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600)),const SizedBox(height:8),Wrap(spacing:6,runSpacing:6,children:[for(final item in mangas.take(8)) if(item is Map && (item['title']?.toString().isNotEmpty ?? false)) Chip(label:Text(item['title'].toString(),maxLines:1,overflow:TextOverflow.ellipsis),backgroundColor:Colors.white10,labelStyle:const TextStyle(color:Colors.white,fontSize:11))])])));
          break;
        case 'links':
          final url = profile['link_url']?.toString() ?? '';
          if (url.isNotEmpty) child = LiquidGlass(borderRadius: BorderRadius.circular(16), child: ListTile(dense:true,leading:const Icon(Icons.link_rounded,color:Color(0xfffc3c44)),title:Text((profile['link_label']?.toString().isNotEmpty ?? false)?profile['link_label'].toString():url,style:const TextStyle(color:Colors.white),maxLines:1,overflow:TextOverflow.ellipsis),subtitle:Text(url,style:const TextStyle(color:Colors.white54,fontSize:11),maxLines:1,overflow:TextOverflow.ellipsis)));
          break;
        case 'favorites':
          final favorites = profile['favorite_artists'];
          if (favorites is List && favorites.isNotEmpty) child = LiquidGlass(borderRadius:BorderRadius.circular(16),child:Padding(padding:const EdgeInsets.all(12),child:Text(favorites.join(' · '),style:const TextStyle(color:Colors.white70))));
          break;
      }
      if (child != null) {
        final span = (block['span'] as num?)?.toInt() ?? 2;
        final height = (block['height'] as num?)?.toDouble() ?? (id == 'listening' ? 158 : 120);
        final delayMs = (visibleBlockIndex * 65).clamp(0, 390).toInt();
        visibleBlockIndex++;
        children.add(TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: Duration(milliseconds: 430 + delayMs),
          curve: Curves.easeOutCubic,
          builder: (context, value, animatedChild) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, 13 * (1 - value)),
              child: Transform.scale(scale: .985 + (.015 * value), child: animatedChild),
            ),
          ),
          child: SizedBox(
            width: span == 2 ? availableWidth : (availableWidth - 10) / 2,
            height: height.clamp(80, 320).toDouble(),
            child: child,
          ),
        ));
      }
    }
    return Wrap(spacing:10,runSpacing:10,children:children);
  }


}

class _ProfileNameplate extends StatelessWidget {
  const _ProfileNameplate({required this.name, required this.styleId, required this.colorHex, required this.fontId, this.imageUrl, this.primaryHex, this.secondaryHex});
  final String name, styleId, colorHex, fontId;
  final String? imageUrl, primaryHex, secondaryHex;

  @override
  Widget build(BuildContext context) {
    Color parsed;
    try { parsed = Color(int.parse(colorHex.replaceFirst('#', '0xff'))); } catch (_) { parsed = Colors.white; }
    final colors = switch (styleId) {
      'aurora' => const [Color(0xff355c9a), Color(0xff7c4c9d), Color(0xff327e80)],
      'neon' => const [Color(0xff172f65), Color(0xff6334a0)],
      'royal' => const [Color(0xff6c4b20), Color(0xffb28b43)],
      'cyber' => const [Color(0xff67213e), Color(0xff293b72)],
      _ => const [Colors.transparent, Colors.transparent],
    };
    final hasPlate = styleId != 'minimal' && styleId != 'none';
    Color? customStart, customEnd;
    try { if (primaryHex != null) customStart = Color(int.parse(primaryHex!.replaceFirst('#', '0xff'))); } catch (_) {}
    try { if (secondaryHex != null) customEnd = Color(int.parse(secondaryHex!.replaceFirst('#', '0xff'))); } catch (_) {}
    final hasCustomGradient = customStart != null && customEnd != null;
    final family = switch (fontId) {
      'serif' => 'serif',
      'mono' => 'monospace',
      'rounded' => 'sans-serif-rounded',
      'display' => 'serif',
      _ => null,
    };
    final fontSize = fontId == 'display' ? 28.0 : 25.0;
    final letterSpacing = switch (fontId) { 'mono' => 1.1, 'display' => .7, 'rounded' => -.25, _ => 0.0 };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: hasPlate ? 12 : 0, vertical: hasPlate ? 6 : 0),
      decoration: BoxDecoration(
        gradient: hasCustomGradient ? LinearGradient(colors: [customStart!, customEnd!]) : (hasPlate ? LinearGradient(colors: colors) : null),
        image: imageUrl != null && imageUrl!.startsWith('http') ? DecorationImage(image: NetworkImage(imageUrl!), fit: BoxFit.cover) : null,
        borderRadius: BorderRadius.circular(12),
        border: hasPlate ? Border.all(color: Colors.white.withOpacity(.18)) : null,
        boxShadow: styleId == 'neon' ? [BoxShadow(color: colors.last.withOpacity(.28), blurRadius: 18)] : null,
      ),
      child: Text(name, style: TextStyle(
        color: parsed, fontSize: fontSize, fontWeight: FontWeight.w800, fontFamily: family,
        letterSpacing: letterSpacing,
        shadows: hasPlate ? [const Shadow(color: Colors.black54, blurRadius: 8)] : null,
      )),
    );
  }
}

class _ProfileMetaPill extends StatelessWidget {
  const _ProfileMetaPill({required this.icon, required this.text});
  final IconData icon; final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(color: Colors.white.withOpacity(.07), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withOpacity(.09))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 12, color: const Color(0xffd7a7c7)), const SizedBox(width: 5), Text(text, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600))]),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.avatar, required this.effect});
  final String? avatar;
  final String effect;

  @override
  Widget build(BuildContext context) {
    Widget a = CircleAvatar(
      radius: 44,
      backgroundColor: Colors.white12,
      backgroundImage: avatar != null && avatar!.isNotEmpty ? NetworkImage(avatar!) : null,
      child: avatar == null || avatar!.isEmpty
          ? const Icon(Icons.person, size: 40, color: Colors.white38)
          : null,
    );
    if (effect == 'glow') {
      a = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: const Color(0xfffc3c44).withOpacity(0.4), blurRadius: 16, spreadRadius: 1),
          ],
        ),
        child: a,
      );
    } else if (effect == 'glass') {
      a = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.45), width: 2),
        ),
        child: a,
      );
    }
    return a;
  }
}
