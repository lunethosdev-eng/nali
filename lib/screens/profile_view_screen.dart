// Vista de perfil (solo lectura). Editar abre ProfileEditScreen.

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/listening_card.dart';
import 'package:nali/widgets/liquid_share_sheet.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/screens/profile_edit_screen.dart';

class ProfileViewScreen extends StatefulWidget {
  const ProfileViewScreen({super.key});

  @override
  State<ProfileViewScreen> createState() => _ProfileViewScreenState();
}

class _ProfileViewScreenState extends State<ProfileViewScreen> {
  Map<String, dynamic>? _profile;
  bool _loading = true;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      _profile = await SupabaseService.getProfile();
    } catch (_) {
      _profile = null;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 430),
      reverseTransitionDuration: const Duration(milliseconds: 330),
      pageBuilder: (_, animation, secondaryAnimation) => const ProfileEditScreen(),
      transitionsBuilder: (_, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, .035), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    ));
    await _load();
  }

  Future<void> _share() async {
    final p = _profile ?? {};
    final name = (p['display_name'] ?? 'Nali').toString();
    final id = SupabaseService.currentUser?.id ?? '';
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
    final p = _profile ?? {};
    final metadata = SupabaseService.currentUser?.userMetadata ?? const <String, dynamic>{};
    final name = (p['display_name'] ?? metadata['display_name'] ?? metadata['full_name'] ?? metadata['name'] ?? t('Sin nombre', 'No name')).toString();
    final username = (p['username'] ?? metadata['username'] ?? '').toString();
    final nickname = (p['nickname'] ?? p['display_name'] ?? metadata['nickname'] ?? '').toString();
    final bio = (p['bio'] ?? '').toString();
    final avatar = p['avatar_url'] as String?;
    final banner = p['banner_url'] as String?;
    final theme = (p['theme'] ?? SettingsService.instance.profileTheme ?? 'default').toString();
    final effect = (p['effect'] ?? SettingsService.instance.profileEffect ?? 'none').toString();
    final showListening = p['show_listening'] != false;
    final top = MediaQuery.paddingOf(context).top;
    final customBlocks = _buildCustomBlocks(p, bio, showListening, theme, MediaQuery.sizeOf(context).width - 40);

    final profileBackground = (p['profile_background_url'] ?? p['background_url'] ?? '').toString();
    final themeColors = <String, List<Color>>{
      'default': [const Color(0xff111116), const Color(0xff08090d)],
      'ocean': [const Color(0xff173f61), const Color(0xff071322)],
      'sunset': [const Color(0xff6a342c), const Color(0xff160d17)],
      'violet': [const Color(0xff45245e), const Color(0xff100b1c)],
      'mint': [const Color(0xff174c40), const Color(0xff081712)],
      'gold': [const Color(0xff59471c), const Color(0xff151107)],
      'rose': [const Color(0xff63213d), const Color(0xff190b13)],
      'cyber': [const Color(0xff123e4c), const Color(0xff070a17)],
      'ember': [const Color(0xff65331a), const Color(0xff160c08)],
    };
    final colors = themeColors[theme] ?? themeColors['default']!;
    return Scaffold(
        backgroundColor: const Color(0xff090a0e),
        extendBodyBehindAppBar: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xff090a0e),
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [colors.first.withOpacity(.32), const Color(0xff090a0e), colors.last]),
                image: profileBackground.isNotEmpty
                    ? DecorationImage(image: NetworkImage(profileBackground), fit: BoxFit.cover, opacity: .30)
                    : null,
              ),
            ),
            if (profileBackground.isNotEmpty)
              const Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Color(0x55000000)))),
            if (_loading)
              const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            else
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .0, end: 1),
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) => Opacity(
                  opacity: value,
                  child: Transform.translate(offset: Offset(0, 18 * (1 - value)), child: child),
                ),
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
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.25),
                                    Colors.black.withOpacity(0.75),
                                  ],
                                ),
                              ),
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
                                TextButton(
                                  onPressed: _openEditor,
                                  child: Text(t('Editar', 'Edit'),
                                      style: const TextStyle(
                                          color: Color(0xfffc3c44), fontWeight: FontWeight.w700)),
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
                            Text(name,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800)),
                            if (nickname.isNotEmpty && nickname != name) ...[
                              const SizedBox(height: 3),
                              Text(nickname, style: TextStyle(color: Colors.white.withOpacity(.68), fontSize: 14)),
                            ],
                            if (username.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text('@$username',
                                  style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 14)),
                            ],
                            const SizedBox(height: 18),
                            customBlocks,
                            const SizedBox(height: 18),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
  }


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
        final height = (block['height'] as num?)?.toDouble() ?? 120;
        children.add(SizedBox(width: span == 2 ? availableWidth : (availableWidth - 10) / 2, height: height.clamp(80, 320).toDouble(), child: child));
      }
    }
    return Wrap(spacing:10,runSpacing:10,children:children);
  }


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
