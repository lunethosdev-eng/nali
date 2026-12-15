// Nali Plugin Store — Main entry screen
// Hybrid Liquid Glass + Editorial style.
// Opened from Settings → Nali Plugin Store.

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../models/plugin_models.dart';
import '../services/plugin_store_service.dart';
import 'plugin_detail_screen.dart';
import 'my_plugins_screen.dart';
import 'developer_center_screen.dart';
import 'security_center_screen.dart';

class PluginStoreScreen extends StatefulWidget {
  const PluginStoreScreen({super.key});

  @override
  State<PluginStoreScreen> createState() => _PluginStoreScreenState();
}

class _PluginStoreScreenState extends State<PluginStoreScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _service = PluginStoreService.instance;
  List<PluginListing> _featured = [];
  List<PluginListing> _popular = [];
  bool _loading = true;
  bool _isDeveloper = false;
  String _searchQuery = '';
  PluginCategory? _activeCategory;
  List<PluginListing> _categoryPlugins = [];
  List<PluginListing> _searchResults = [];
  bool _categoryLoading = false;
  bool _searching = false;

  final _tabs = const [
    'Descubrir',
    'Categorías',
    'Buscar',
    'Mis plugins',
    'Guardados',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    setState(() => _loading = true);
    final results = await Future.wait([
      _service.fetchFeatured(),
      _service.fetchByCategory(PluginCategory.themes),
      _service.isDeveloper(),
    ]);
    if (!mounted) return;
    setState(() {
      _featured = results[0] as List<PluginListing>;
      _popular = results[1] as List<PluginListing>;
      _isDeveloper = results[2] as bool;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text(
            'Nali Plugin Store',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 18,
              letterSpacing: -0.3,
            ),
          ),
          actions: [
            if (_isDeveloper)
              IconButton(
                icon: const Icon(Icons.developer_mode_rounded, color: Colors.white70),
                tooltip: 'Developer Center',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DeveloperCenterScreen()),
                  );
                },
              ),
            IconButton(
              icon: const Icon(Icons.security_rounded, color: Colors.white70),
              tooltip: 'Centro de seguridad',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SecurityCenterScreen()),
                );
              },
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            indicatorColor: const Color(0xfffc3c44),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white54,
            tabs: _tabs.map((t) => Tab(text: t)).toList(),
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            : TabBarView(
                controller: _tabController,
                children: [
                  _buildDiscover(),
                  _buildCategories(),
                  _buildSearch(),
                  const MyPluginsScreen(),
                  _buildSavedPlaceholder(),
                ],
              ),
      ),
    );
  }

  Widget _buildDiscover() {
    return RefreshIndicator(
      color: const Color(0xfffc3c44),
      onRefresh: _loadInitial,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _sectionTitle('Destacados'),
          const SizedBox(height: 10),
          if (_featured.isEmpty)
            _emptyCard('Aún no hay plugins destacados. El catálogo se llena desde el backend.')
          else
            SizedBox(
              height: 180,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _featured.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _featuredCard(_featured[i]),
              ),
            ),
          const SizedBox(height: 24),
          _sectionTitle('Populares'),
          const SizedBox(height: 10),
          if (_popular.isEmpty)
            _emptyCard('No hay plugins publicados todavía.')
          else
            ..._popular.map(_listTile),
          const SizedBox(height: 24),
          _sectionTitle('Colecciones editoriales'),
          const SizedBox(height: 10),
          _emptyCard('Las colecciones se cargarán cuando existan en el backend.'),
        ],
      ),
    );
  }

  Widget _buildCategories() {
    if (_activeCategory != null) return _buildCategoryDetail(_activeCategory!);
    final cats = PluginCategory.values;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      itemCount: cats.length,
      itemBuilder: (_, i) {
        final cat = cats[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: LiquidGlass(
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              leading: Icon(_categoryIcon(cat), color: const Color(0xfffc3c44)),
              title: Text(
                _categoryLabel(cat),
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
              ),
              trailing: const Icon(Icons.chevron_right, color: Colors.white38),
              onTap: () => _openCategory(cat),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearch() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LiquidGlass(
            borderRadius: BorderRadius.circular(14),
            child: TextField(
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Buscar plugins…',
                hintStyle: TextStyle(color: Colors.white38),
                prefixIcon: Icon(Icons.search, color: Colors.white54),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
              onChanged: (v) => setState(() { _searchQuery = v; _searchResults = []; }),
              onSubmitted: (_) => _searchPlugins(),
            ),
          ),
        ),
        Expanded(
          child: _searchQuery.isEmpty
              ? Center(child: Text('Escribe para buscar en el catálogo', style: TextStyle(color: Colors.white.withOpacity(0.4))))
              : _searching
                  ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
                  : _searchResults.isEmpty
                      ? Center(child: Text('No se encontraron plugins.', style: TextStyle(color: Colors.white.withOpacity(0.45))))
                      : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: _searchResults.map(_listTile).toList()),
        ),
      ],
    );
  }

  Future<void> _openCategory(PluginCategory category) async {
    setState(() {
      _activeCategory = category;
      _categoryLoading = true;
      _categoryPlugins = [];
    });
    final items = await _service.fetchByCategory(category, limit: 60);
    if (!mounted) return;
    setState(() {
      _categoryPlugins = items;
      _categoryLoading = false;
    });
  }

  Widget _buildCategoryDetail(PluginCategory category) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
          child: Row(children: [
            IconButton(onPressed: () => setState(() => _activeCategory = null), icon: const Icon(Icons.arrow_back, color: Colors.white70)),
            Text(_categoryLabel(category), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          ]),
        ),
        Expanded(
          child: _categoryLoading
              ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
              : _categoryPlugins.isEmpty
                  ? _emptyCard('Todavía no hay publicaciones en esta categoría.')
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: _categoryPlugins.map(_listTile).toList()),
        ),
      ],
    );
  }

  Future<void> _searchPlugins() async {
    final query = _searchQuery.trim();
    if (query.isEmpty) return;
    setState(() => _searching = true);
    final items = await _service.search(query, limit: 60);
    if (!mounted) return;
    setState(() {
      _searchResults = items;
      _searching = false;
    });
  }

  Widget _buildSavedPlaceholder() {
    return Center(
      child: Text(
        'Plugins guardados (próximamente conectados al backend)',
        style: TextStyle(color: Colors.white.withOpacity(0.4)),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
    );
  }

  Widget _emptyCard(String message) {
    return LiquidGlass(
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          message,
          style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13, height: 1.4),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _featuredCard(PluginListing plugin) {
    return GestureDetector(
      onTap: () => _openDetail(plugin),
      child: SizedBox(
        width: 280,
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                    color: Colors.white.withOpacity(0.06),
                  ),
                  child: (plugin.manifest.bannerUrl ?? plugin.manifest.iconUrl) != null
                      ? Image.network(
                          plugin.manifest.bannerUrl ?? plugin.manifest.iconUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.extension_rounded, color: Colors.white24, size: 40)),
                        )
                      : const Center(child: Icon(Icons.extension_rounded, color: Colors.white24, size: 40)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plugin.manifest.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plugin.manifest.developerName,
                      style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _listTile(PluginListing plugin) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: Colors.white.withOpacity(0.08),
            child: const Icon(Icons.extension_rounded, color: Colors.white54, size: 20),
          ),
          title: Text(plugin.manifest.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
          subtitle: Text(
            '${plugin.manifest.developerName} · ★ ${plugin.averageRating.toStringAsFixed(1)}',
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
          ),
          trailing: const Icon(Icons.chevron_right, color: Colors.white38),
          onTap: () => _openDetail(plugin),
        ),
      ),
    );
  }

  void _openDetail(PluginListing plugin) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PluginDetailScreen(pluginId: plugin.id, initial: plugin)),
    );
  }

  IconData _categoryIcon(PluginCategory c) {
    switch (c) {
      case PluginCategory.themes:
        return Icons.palette_rounded;
      case PluginCategory.animations:
        return Icons.animation_rounded;
      case PluginCategory.audio:
        return Icons.graphic_eq_rounded;
      case PluginCategory.player:
        return Icons.play_circle_rounded;
      case PluginCategory.playerThemes:
        return Icons.album_rounded;
      case PluginCategory.backgrounds:
        return Icons.wallpaper_rounded;
      case PluginCategory.profileCards:
        return Icons.badge_rounded;
      case PluginCategory.customization:
        return Icons.tune_rounded;
      case PluginCategory.social:
        return Icons.people_rounded;
      case PluginCategory.utilities:
        return Icons.handyman_rounded;
    }
  }

  String _categoryLabel(PluginCategory c) {
    switch (c) {
      case PluginCategory.themes:
        return 'Themes';
      case PluginCategory.animations:
        return 'Animations';
      case PluginCategory.audio:
        return 'Audio';
      case PluginCategory.player:
        return 'Player';
      case PluginCategory.playerThemes:
        return 'Temas del reproductor';
      case PluginCategory.backgrounds:
        return 'Fondos personalizados';
      case PluginCategory.profileCards:
        return 'Tarjetas de perfil y Listening Cards';
      case PluginCategory.customization:
        return 'Personalización';
      case PluginCategory.social:
        return 'Social';
      case PluginCategory.utilities:
        return 'Utilities';
    }
  }
}
