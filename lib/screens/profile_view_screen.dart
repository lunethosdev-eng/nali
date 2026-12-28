// Vista de perfil (solo lectura). Editar abre ProfileEditScreen.

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  double _avatarRadius = 44;
  bool _tallBanner = true;

  Future<void> _loadStyle() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _avatarRadius = prefs.getDouble('profile_avatar_radius') ?? 44;
      _tallBanner = prefs.getBool('profile_tall_banner') ?? true;
    });
  }

  void _openStyle() {
    Future<void> save() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('profile_avatar_radius', _avatarRadius);
      await prefs.setBool('profile_tall_banner', _tallBanner);
    }

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(builder: (context, setSheet) {
        void change(VoidCallback fn) {
          setState(fn);
          setSheet(() {});
          save();
        }

        return SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SegmentedButton<double>(
              segments: [
                ButtonSegment(value: 44, label: Text(t('Círculo', 'Circle'))),
                ButtonSegment(value: 28, label: Text(t('Suave', 'Soft'))),
                ButtonSegment(value: 14, label: Text(t('Cuadrado', 'Square'))),
              ],
              selected: {_avatarRadius},
              onSelectionChanged: (v) => change(() => _avatarRadius = v.first),
            ),
            SwitchListTile(
              title: Text(t('Portada alta', 'Tall banner')),
              value: _tallBanner,
              onChanged: (v) => change(() => _tallBanner = v),
            ),
          ]),
        ));
      }),
    );
  }
  late final AnimationController _entryController = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final Animation<double> _entryFade = CurvedAnimation(parent: _entryController, curve: Curves.easeOutCubic);
  late final Animation<Offset> _entrySlide = Tween<Offset>(begin: const Offset(0, .035), end: Offset.zero).animate(CurvedAnimation(parent: _entryController, curve: Curves.easeOutQuart));

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _entryController.forward();
    _loadStyle();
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

    final accent = profileThemeColors.last == const Color(0xff171820)
        ? const Color(0xfffc3c44)
        : profileThemeColors.last;
    final top = MediaQuery.paddingOf(context).top;
    const white = TextStyle(color: Colors.white, fontWeight: FontWeight.w600);
    const dim = TextStyle(color: Colors.white54, fontSize: 12);

    Widget round(IconData icon, String tip, VoidCallback onTap) => IconButton.filled(
          tooltip: tip,
          onPressed: onTap,
          style: IconButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
          icon: Icon(icon, size: 20),
        );

    final tall = !isOwner || _tallBanner;
    final actions = <Widget>[
      if (isOwner) FilledButton.tonal(onPressed: _openStyle, child: Text(t('Estilo', 'Style'))),
      if (isOwner) FilledButton(
        onPressed: _openEditor,
        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
        child: Text(t('Editar perfil', 'Edit profile')),
      ),
      if (!isOwner && SupabaseService.currentUser != null) FilledButton(
        onPressed: _socialBusy ? null : _toggleFollow,
        style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
        child: Text(_isFollowing ? t('Siguiendo', 'Following') : t('Seguir', 'Follow')),
      ),
      if (!isOwner && SupabaseService.currentUser != null && SettingsService.instance.flag('beta_social'))
        FilledButton.tonal(
          onPressed: _socialBusy || _isFriend ? null : _addFriend,
          child: Text(_isFriend ? t('Amigos', 'Friends') : t('Agregar', 'Add friend')),
        ),
    ];

    return Scaffold(
      backgroundColor: const Color(0xff08090d),
      body: Stack(fit: StackFit.expand, children: [
        DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [styleColors.last.withOpacity(.55), const Color(0xff08090d)],
          stops: const [0, .7],
        ))),
        if (profileBackground.startsWith('http'))
          Opacity(opacity: .35, child: Image.network(profileBackground, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink())),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else
          FadeTransition(opacity: _entryFade, child: SlideTransition(position: _entrySlide,
            child: RefreshIndicator(onRefresh: _load, child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, top + 8, 20, 120),
              children: [
                Row(children: [
                  round(Icons.arrow_back_rounded, t('Volver', 'Back'), () => Navigator.maybePop(context)),
                  const Spacer(),
                  round(Icons.ios_share_rounded, t('Compartir', 'Share'), _share),
                ]),
                const SizedBox(height: 12),
                // Portada flotante con el avatar montado encima
                SizedBox(height: tall ? 210 : 166, child: Stack(alignment: Alignment.bottomCenter, children: [
                  Positioned(left: 0, right: 0, top: 0, height: tall ? 164 : 120, child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    child: banner != null && banner.isNotEmpty
                        ? Image.network(banner, fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => ColoredBox(color: styleColors.last))
                        : DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: styleColors))),
                  )),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: .8, end: 1),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.elasticOut,
                    builder: (_, v, child) => Transform.scale(scale: v, child: child),
                    child: _Avatar(avatar: avatar, effect: effect, radius: isOwner ? _avatarRadius : 44),
                  ),
                ])),
                const SizedBox(height: 14),
                Center(child: _ProfileNameplate(
                  name: name, styleId: nameplateStyle, colorHex: nameColor, fontId: nameFont,
                  imageUrl: p['nameplate_image_url']?.toString(),
                  primaryHex: p['nameplate_primary_color']?.toString(),
                  secondaryHex: p['nameplate_secondary_color']?.toString(),
                )),
                if (username.isNotEmpty || pronouns.isNotEmpty) Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text([if (username.isNotEmpty) '@$username', if (pronouns.isNotEmpty) pronouns].join('   '),
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
                ),
                if (statusText.isNotEmpty) Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(statusText, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                ),
                if (badges.trim().isNotEmpty) Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: badges
                      .split(',').map((v) => v.trim()).where((v) => v.isNotEmpty).take(8)
                      .map((v) => _ProfileMetaPill(icon: Icons.verified_rounded, text: v)).toList()),
                ),
                const SizedBox(height: 18),
                Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 8, children: actions),
                const SizedBox(height: 26),
                customBlocks,
                if (_publicPlaylists.isNotEmpty) ...[
                  const SizedBox(height: 30),
                  _sectionHeading(t('Playlists públicas', 'Public playlists')),
                  const SizedBox(height: 12),
                  SizedBox(height: 200, child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _publicPlaylists.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 14),
                    itemBuilder: (_, i) {
                      final item = _publicPlaylists[i];
                      final cover = item['cover_url']?.toString() ?? '';
                      return GestureDetector(
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlist: item))),
                        child: SizedBox(width: 144, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          ClipRRect(borderRadius: BorderRadius.circular(20), child: SizedBox.square(dimension: 144,
                            child: cover.startsWith('http')
                                ? Image.network(cover, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _playlistPlaceholder())
                                : _playlistPlaceholder())),
                          const SizedBox(height: 8),
                          Text(item['name']?.toString() ?? 'Playlist', maxLines: 1, overflow: TextOverflow.ellipsis, style: white),
                          Text('${item['track_count'] ?? 0} ${t('canciones', 'songs')}', style: dim),
                        ])),
                      );
                    },
                  )),
                ],
                if (_createdPlugins.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _sectionHeading(t('Plugins creados', 'Created plugins')),
                  for (final plugin in _createdPlugins) ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: Colors.white10,
                      backgroundImage: (plugin['icon_url']?.toString().startsWith('http') ?? false)
                          ? NetworkImage(plugin['icon_url'].toString()) : null,
                    ),
                    title: Text(plugin['name']?.toString() ?? 'Plugin', style: white),
                    subtitle: Text(plugin['description']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: dim),
                    trailing: Text('${plugin['download_count'] ?? 0}', style: dim),
                  ),
                ],
              ],
            )),
          )),
      ]),
    );
  }

  Widget _sectionHeading(String value) => Text(value, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700));

  Widget _playlistPlaceholder() => Container(color: Colors.white10, child: const Icon(Icons.queue_music_rounded, color: Colors.white38));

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
  const _Avatar({required this.avatar, required this.effect, required this.radius});
  final String? avatar;
  final String effect;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final url = avatar ?? '';
    final shape = BorderRadius.circular(radius);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutBack,
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        borderRadius: shape,
        color: const Color(0xff24222a),
        image: url.isEmpty ? null : DecorationImage(image: NetworkImage(url), fit: BoxFit.cover),
        border: effect == 'glass' ? Border.all(color: Colors.white54, width: 2) : null,
        boxShadow: effect == 'glow' ? const [BoxShadow(color: Color(0x66fc3c44), blurRadius: 16)] : null,
      ),
      child: url.isEmpty ? const Icon(Icons.person, size: 40, color: Colors.white38) : null,
    );
  }
}
