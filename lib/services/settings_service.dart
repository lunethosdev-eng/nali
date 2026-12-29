import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/native_player_bridge.dart';

/// Settings that are actually wired to UI / playback / privacy.
class SettingsService extends ChangeNotifier {
  static final SettingsService instance = SettingsService._();
  SettingsService._();

  // Must stay aligned with LyricsSource.offered in BitChord's Kotlin player.
  static const _nativeLyricsProviders = <String>{
    'lrc_red', 'bini_lyrics', 'better_lyrics', 'better_lyrics_portato',
    'paxsenix', 'paxsenix_spotify', 'paxsenix_musixmatch', 'lyrics_plus',
    'unison', 'youtube_transcript', 'youtube_music', 'kugou', 'lrclib',
    'musixmatch', 'genius',
  };

  // Appearance
  String themeModePreference = 'dark';
  bool liquidGlassEnabled = true;
  double glassOpacity = 0.14;
  double glassBlur = 18;
  bool reduceAnimations = false;
  /// low | balanced | high — controls expensive visual effects and cache budget.
  String performanceProfile = 'balanced';
  /// Global accessibility text scale, clamped to a comfortable range.
  double textScale = 1.0;
  /// Android system Picture-in-Picture; disabled by default.
  bool pictureInPictureEnabled = false;

  /// Cada perfil recorta el desenfoque sin llegar a quitar el cristal.
  double get effectiveGlassBlur {
    final limit = switch (performanceProfile) {
      'ultra_low' => 6.0,
      'low' => 10.0,
      'high' => 30.0,
      'ultra' => 44.0,
      _ => 18.0,
    };
    return glassBlur.clamp(0, limit).toDouble();
  }

  /// Lente en los bordes del cristal (requiere Impeller).
  bool get refractionEnabled =>
      flag('ui_refraction', def: true) &&
      performanceProfile != 'ultra_low' &&
      performanceProfile != 'low';

  bool get effectiveReduceAnimations => reduceAnimations || performanceProfile == 'ultra_low';
  bool get allowExpensiveEffects => performanceProfile == 'high' || performanceProfile == 'ultra';

  void _applyPerformanceBudget() {
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSize = switch (performanceProfile) {
      'ultra_low' => 32,
      'low' => 48,
      'balanced' => 120,
      'high' => 240,
      'ultra' => 400,
      _ => 120,
    };
    cache.maximumSizeBytes = switch (performanceProfile) {
      'ultra_low' => 24 * 1024 * 1024,
      'low' => 32 * 1024 * 1024,
      'balanced' => 72 * 1024 * 1024,
      'high' => 144 * 1024 * 1024,
      'ultra' => 256 * 1024 * 1024,
      _ => 72 * 1024 * 1024,
    };
  }

  Future<void> setPerformanceProfile(String value) async {
    if (!const {'ultra_low', 'low', 'balanced', 'high', 'ultra'}.contains(value)) return;
    performanceProfile = value;
    _applyPerformanceBudget();
    await save();
  }

  Future<void> setTextScale(double value) async {
    textScale = value.clamp(0.85, 1.35).toDouble();
    await save();
  }

  Future<void> setPictureInPictureEnabled(bool value) async {
    pictureInPictureEnabled = value;
    await save();
  }
  bool showMiniPlayer = true;
  bool miniPlayerCollapseOnScroll = true;
  String miniPlayerCollapsedSide = 'right'; // left | right
  bool miniPlayerShowLyrics = false;
  bool amoled = false;
  String? homeBackgroundPath;
  /// Web: base64 data URL or raw base64 of home background image.
  String? homeBackgroundDataUrl;
  String locale = 'es';
  String playerFont = 'default';
  String selectedFontId = 'nothing-font-5x7.otf';
  String? customFontPath;
  String? fontFamily;
  String profileTheme = 'default';
  String profileFrame = 'none';
  String profileEffect = 'glass'; // none | glass | parallax | glow

  // Privacy / playback
  bool historyLocal = true;
  bool profilePublic = true;
  /// Appear in Wrapped “shared taste” matches for other users.
  bool wrappedShareAffinity = true;
  bool wrappedShareLocation = false;
  bool downloadsWifiOnly = true;
  bool crossfade = true;
  double crossfadeSeconds = 4;

  // ── Player customization ──────────────────────────────────────────
  /// minimal | liquid | bold | timeline | hidden
  String sliderStyle = 'liquid';
  /// circle | line | hidden
  String sliderThumb = 'circle';
  /// sides | center | hidden
  String timeDisplay = 'sides';
  /// large | medium | rotating | blur_bg
  String coverStyle = 'large';
  /// below | beside | chip
  String artistStyle = 'below';
  bool karaokeOn = true;
  /// Proveedor primario de letras (solo uno). Backups se prueban en orden si falla.
  String primaryLyricsProvider = 'lrclib';
  List<String> lyricsBackupProviders = ['better_lyrics', 'lyrics_plus', 'lrclib'];

  /// blur | solid | gradient
  String playerBackground = 'blur';
  /// Ordered blocks for full player layout
  List<String> playerLayout = const [
    'cover',
    'title',
    'slider',
    'controls',
    'artist',
    'lyrics',
  ];

  // ── Playlist defaults ─────────────────────────────────────────────
  /// compact | comfortable | large
  String playlistListLayout = 'comfortable';
  bool playlistShowNumbers = true;
  bool playlistDragHandles = true;
  /// manual | recent | az | most_played
  String playlistDefaultSort = 'manual';
  /// private | link | public
  String playlistDefaultPrivacy = 'private';

  // ── Home / Library / Nav ──────────────────────────────────────────
  bool homeSectionsEnabled = true;
  bool libraryGrid = false;
  bool libraryRecentsFirst = true;
  bool showRadioTab = true;
  /// Browse tab hidden by default; enable from Settings → Appearance.
  bool showBrowseTab = false;
  bool searchHistory = true;
  bool compactHeaderOnScroll = true;
  bool navLabels = true;
  bool navBubble = true;
  /// compact | normal | dense
  String homeCardDensity = 'normal';

  // ── Beta / experimental ───────────────────────────────────────────
  bool betaAiLyricsTranslate = false;
  bool betaAiKaraokeSync = false;
  bool betaNavCollapseOnScroll = true;
  bool betaPlayerBlurDismiss = true;
  bool betaSmartQueue = false;
  String betaGroqKey = '';
  String betaOpenRouterKey = '';
  /// none | message | joyous | bubble | twinkle | marimba | chime
  String notificationSound = 'chime';
  bool notificationSoundEnabled = true;

  static const catalog = <Map<String, String>>[
    {'id': 'ui_liquid_glass', 'cat': 'appearance', 'es': 'Liquid Glass', 'en': 'Liquid Glass'},
    {'id': 'ui_refraction', 'cat': 'appearance', 'es': 'Refracción del cristal', 'en': 'Glass refraction'},
    {'id': 'ui_amoled', 'cat': 'appearance', 'es': 'Tema AMOLED', 'en': 'AMOLED theme'},
    {'id': 'ui_reduce_anim', 'cat': 'appearance', 'es': 'Reducir animaciones', 'en': 'Reduce animations'},
    {'id': 'ui_mini_player', 'cat': 'appearance', 'es': 'Mini player', 'en': 'Mini player'},
    {'id': 'play_crossfade', 'cat': 'playback', 'es': 'Crossfade', 'en': 'Crossfade'},
    {'id': 'priv_history_local', 'cat': 'privacy', 'es': 'Historial local', 'en': 'Local history'},
    {'id': 'priv_profile_public', 'cat': 'privacy', 'es': 'Perfil público', 'en': 'Public profile'},
    {'id': 'priv_download_wifi', 'cat': 'privacy', 'es': 'Descargas solo Wi‑Fi', 'en': 'Downloads on Wi‑Fi only'},
    {'id': 'nav_labels', 'cat': 'nav', 'es': 'Etiquetas del nav', 'en': 'Nav labels'},
    {'id': 'nav_bubble', 'cat': 'nav', 'es': 'Burbuja Liquid', 'en': 'Liquid bubble'},
    {'id': 'ui_compact_header', 'cat': 'nav', 'es': 'Header compacto al scroll', 'en': 'Compact header on scroll'},
    {'id': 'ui_show_radio', 'cat': 'nav', 'es': 'Mostrar Radio', 'en': 'Show Radio'},
    {'id': 'ui_show_browse', 'cat': 'appearance', 'es': 'Mostrar Browse', 'en': 'Show Browse'},
    {'id': 'ui_search_history', 'cat': 'nav', 'es': 'Historial de búsqueda', 'en': 'Search history'},
    {'id': 'lib_grid', 'cat': 'library', 'es': 'Library en cuadrícula', 'en': 'Library grid'},
    {'id': 'lib_recents_first', 'cat': 'library', 'es': 'Recientes primero', 'en': 'Recents first'},
    {'id': 'pl_numbers', 'cat': 'playlist', 'es': 'Numeración en playlists', 'en': 'Playlist numbers'},
    {'id': 'pl_drag', 'cat': 'playlist', 'es': 'Asas de arrastre', 'en': 'Drag handles'},
    {'id': 'play_karaoke', 'cat': 'playback', 'es': 'Karaoke', 'en': 'Karaoke'},
    {'id': 'beta_nav_collapse', 'cat': 'beta', 'es': 'Nav colapsa al scroll', 'en': 'Collapse nav on scroll'},
    {'id': 'beta_player_blur', 'cat': 'beta', 'es': 'Dismiss con blur progresivo', 'en': 'Progressive blur dismiss'},
    {'id': 'beta_social', 'cat': 'beta', 'es': 'Funciones sociales', 'en': 'Social features'},
  ];

  final Map<String, bool> flags = {};

  bool flag(String id, {bool def = false}) => flags[id] ?? def;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    // Las pantallas solo tienen diseño oscuro.
    themeModePreference = 'dark';
    liquidGlassEnabled = p.getBool('lg_enabled') ?? true;
    glassOpacity = p.getDouble('lg_opacity') ?? 0.14;
    glassBlur = p.getDouble('lg_blur') ?? 18;
    reduceAnimations = p.getBool('reduce_anim') ?? false;
    performanceProfile = p.getString('performance_profile') ?? 'balanced';
    if (!const {'ultra_low', 'low', 'balanced', 'high', 'ultra'}.contains(performanceProfile)) performanceProfile = 'balanced';
    textScale = (p.getDouble('accessibility_text_scale') ?? 1.0).clamp(0.85, 1.35).toDouble();
    pictureInPictureEnabled = p.getBool('picture_in_picture_enabled') ?? false;
    _applyPerformanceBudget();
    showMiniPlayer = p.getBool('mini_player') ?? true;
    miniPlayerCollapseOnScroll = p.getBool('mini_player_scroll_collapse') ?? true;
    miniPlayerCollapsedSide = p.getString('mini_player_collapsed_side') ?? 'right';
    miniPlayerShowLyrics = p.getBool('mini_player_show_lyrics') ?? false;
    amoled = p.getBool('amoled') ?? false;
    homeBackgroundPath = p.getString('home_background_path');
    homeBackgroundDataUrl = p.getString('home_background_data');
    locale = p.getString('locale') ?? 'es';
    playerFont = p.getString('player_font') ?? 'default';
    selectedFontId = p.getString('selected_font_id') ?? 'nothing-font-5x7.otf';
    customFontPath = p.getString('custom_font_path');
    fontFamily = p.getString('font_family');
    profileTheme = p.getString('profile_theme') ?? 'default';
    profileEffect = p.getString('profile_effect') ?? 'glass';
    profileFrame = p.getString('profile_frame') ?? 'none';
    historyLocal = p.getBool('history_local') ?? true;
    profilePublic = p.getBool('profile_public') ?? true;
    wrappedShareAffinity = p.getBool('wrapped_share_affinity') ?? true;
    wrappedShareLocation = p.getBool('wrapped_share_location') ?? false;
    downloadsWifiOnly = p.getBool('dl_wifi') ?? true;
    crossfade = p.getBool('crossfade') ?? true;
    crossfadeSeconds = p.getDouble('crossfade_sec') ?? 4;

    sliderStyle = p.getString('slider_style') ?? 'liquid';
    sliderThumb = p.getString('slider_thumb') ?? 'circle';
    timeDisplay = p.getString('time_display') ?? 'sides';
    coverStyle = p.getString('cover_style') ?? 'large';
    artistStyle = p.getString('artist_style') ?? 'below';
    karaokeOn = p.getBool('karaoke_on') ?? true;
    final savedPrimaryLyrics = p.getString('primary_lyrics_provider') ?? 'lrclib';
    primaryLyricsProvider = _nativeLyricsProviders.contains(savedPrimaryLyrics) ? savedPrimaryLyrics : 'lrclib';
    // Read the raw value instead of getStringList(): older builds stored this
    // preference as a single String/Set on Android and as a differently typed
    // value on web. The typed getter can throw a runtime cast exception during
    // startup, before the authentication route is rendered.
    final rawLyricsBackups = p.get('lyrics_backup_providers');
    final Iterable<Object?> savedLyricsValues;
    if (rawLyricsBackups is Iterable) {
      savedLyricsValues = rawLyricsBackups.cast<Object?>();
    } else if (rawLyricsBackups is String) {
      savedLyricsValues = rawLyricsBackups.split(',');
    } else {
      savedLyricsValues = const <Object?>[
        'better_lyrics',
        'lyrics_plus',
        'lrclib',
      ];
    }
    lyricsBackupProviders = savedLyricsValues
        .map((value) => value?.toString().trim() ?? '')
        .where((value) => _nativeLyricsProviders.contains(value))
        .toSet()
        .toList();
    if (lyricsBackupProviders.isEmpty) {
      lyricsBackupProviders = ['better_lyrics', 'lyrics_plus', 'lrclib'];
    }
    await p.setString('primary_lyrics_provider', primaryLyricsProvider);
    await p.setStringList('lyrics_backup_providers', lyricsBackupProviders);
    playerBackground = p.getString('player_bg') ?? 'blur';
    final layout = p.getStringList('player_layout');
    if (layout != null && layout.isNotEmpty) playerLayout = layout;

    playlistListLayout = p.getString('pl_list_layout') ?? 'comfortable';
    playlistShowNumbers = p.getBool('pl_numbers') ?? true;
    playlistDragHandles = p.getBool('pl_drag') ?? true;
    playlistDefaultSort = p.getString('pl_sort') ?? 'manual';
    playlistDefaultPrivacy = p.getString('pl_privacy') ?? 'private';

    homeSectionsEnabled = p.getBool('home_sections') ?? true;
    libraryGrid = p.getBool('lib_grid') ?? false;
    libraryRecentsFirst = p.getBool('lib_recents') ?? true;
    showRadioTab = p.getBool('show_radio') ?? true;
    showBrowseTab = p.getBool('show_browse') ?? false;
    searchHistory = p.getBool('search_history') ?? true;
    compactHeaderOnScroll = p.getBool('compact_header') ?? true;
    navLabels = p.getBool('nav_labels') ?? true;
    navBubble = p.getBool('nav_bubble') ?? true;
    homeCardDensity = p.getString('home_density') ?? 'normal';

    betaAiLyricsTranslate = false;
    betaAiKaraokeSync = false;
    betaNavCollapseOnScroll = p.getBool('beta_nav_collapse') ?? true;
    betaPlayerBlurDismiss = p.getBool('beta_player_blur') ?? true;
    betaSmartQueue = false;
    betaGroqKey = p.getString('beta_groq_key') ?? '';
    betaOpenRouterKey = p.getString('beta_or_key') ?? '';
    notificationSound = p.getString('notif_sound') ?? 'chime';
    notificationSoundEnabled = p.getBool('notif_sound_on') ?? true;

    for (final item in catalog) {
      final id = item['id']!;
      flags[id] = p.getBool('flag_$id') ?? _defaultFor(id);
    }
    flags['ui_liquid_glass'] = liquidGlassEnabled;
    flags['ui_amoled'] = amoled;
    flags['ui_reduce_anim'] = reduceAnimations;
    flags['ui_mini_player'] = showMiniPlayer;
    flags['play_crossfade'] = crossfade;
    flags['priv_history_local'] = historyLocal;
    flags['priv_profile_public'] = profilePublic;
    flags['priv_download_wifi'] = downloadsWifiOnly;
    flags['nav_labels'] = navLabels;
    flags['nav_bubble'] = navBubble;
    flags['ui_compact_header'] = compactHeaderOnScroll;
    flags['ui_show_radio'] = showRadioTab;
    flags['ui_show_browse'] = showBrowseTab;
    flags['ui_search_history'] = searchHistory;
    flags['lib_grid'] = libraryGrid;
    flags['lib_recents_first'] = libraryRecentsFirst;
    flags['pl_numbers'] = playlistShowNumbers;
    flags['pl_drag'] = playlistDragHandles;
    flags['play_karaoke'] = karaokeOn;
    flags['beta_ai'] = false;
    flags['beta_nav_collapse'] = betaNavCollapseOnScroll;
    flags['beta_player_blur'] = betaPlayerBlurDismiss;
    flags['beta_smart_queue'] = false;
    await _syncNativeCrossfade();
  }

  Future<void> _syncNativeCrossfade() async {
    if (!NativePlayerBridge.instance.supported) return;
    try {
      await NativePlayerBridge.instance.invoke('configureCrossfade', {
        'enabled': crossfade,
        'seconds': crossfadeSeconds.round().clamp(2, 12),
      });
    } catch (e) {
      debugPrint('native crossfade settings: $e');
    }
  }

  bool _defaultFor(String id) {
    const on = {
      'ui_liquid_glass',
      'ui_refraction',
      'ui_mini_player',
      'play_crossfade',
      'priv_history_local',
      'priv_profile_public',
      'priv_download_wifi',
      'nav_labels',
      'nav_bubble',
      'ui_compact_header',
      'ui_show_radio',
      'ui_search_history',
      'lib_recents_first',
      'pl_numbers',
      'pl_drag',
      'play_karaoke',
      'beta_nav_collapse',
      'beta_player_blur',
    };
    return on.contains(id);
  }

  Future<void> setThemeModePreference(String value) async {
    if (!['dark', 'light', 'system'].contains(value)) return;
    themeModePreference = value;
    await save();
  }

  Future<void> setFlag(String id, bool v) async {
    flags[id] = v;
    switch (id) {
      case 'ui_liquid_glass':
        liquidGlassEnabled = v;
        break;
      case 'ui_amoled':
        amoled = v;
        break;
      case 'ui_reduce_anim':
        reduceAnimations = v;
        break;
      case 'ui_mini_player':
        showMiniPlayer = v;
        break;
      case 'play_crossfade':
        crossfade = v;
        break;
      case 'priv_history_local':
        historyLocal = v;
        break;
      case 'priv_profile_public':
        profilePublic = v;
        break;
      case 'wrapped_share_affinity':
        wrappedShareAffinity = v;
        break;
      case 'wrapped_share_location':
        wrappedShareLocation = v;
        break;
      case 'priv_download_wifi':
        downloadsWifiOnly = v;
        break;
      case 'nav_labels':
        navLabels = v;
        break;
      case 'nav_bubble':
        navBubble = v;
        break;
      case 'ui_compact_header':
        compactHeaderOnScroll = v;
        break;
      case 'ui_show_radio':
        showRadioTab = v;
        break;
      case 'ui_show_browse':
        showBrowseTab = v;
        break;
      case 'ui_search_history':
        searchHistory = v;
        break;
      case 'lib_grid':
        libraryGrid = v;
        break;
      case 'lib_recents_first':
        libraryRecentsFirst = v;
        break;
      case 'pl_numbers':
        playlistShowNumbers = v;
        break;
      case 'pl_drag':
        playlistDragHandles = v;
        break;
      case 'play_karaoke':
        karaokeOn = v;
        break;
      case 'beta_ai':
        betaAiLyricsTranslate = v;
        betaAiKaraokeSync = v;
        break;
      case 'beta_nav_collapse':
        betaNavCollapseOnScroll = v;
        break;
      case 'beta_player_blur':
        betaPlayerBlurDismiss = v;
        break;
      case 'beta_smart_queue':
        betaSmartQueue = v;
        break;
    }
    await save();
  }

  Future<void> setString(String key, String value) async {
    switch (key) {
      case 'slider_style':
        sliderStyle = value;
        break;
      case 'slider_thumb':
        sliderThumb = value;
        break;
      case 'time_display':
        timeDisplay = value;
        break;
      case 'cover_style':
        coverStyle = value;
        break;
      case 'artist_style':
        artistStyle = value;
        break;
      case 'player_bg':
        playerBackground = value;
        break;
      case 'pl_list_layout':
        playlistListLayout = value;
        break;
      case 'pl_sort':
        playlistDefaultSort = value;
        break;
      case 'pl_privacy':
        playlistDefaultPrivacy = value;
        break;
      case 'home_density':
        homeCardDensity = value;
        break;
      case 'locale':
        locale = value;
        break;
      case 'profile_effect':
        profileEffect = value;
        break;
      case 'profile_theme':
        profileTheme = value;
        break;
      case 'player_font':
        playerFont = value;
        break;
      case 'notif_sound':
        notificationSound = value;
        break;
      default:
        break;
    }
    await save();
  }

  Future<void> setHomeBackgroundPath(String? path) async {
    homeBackgroundPath = path;
    final p = await SharedPreferences.getInstance();
    if (path == null || path.isEmpty) {
      await p.remove('home_background_path');
    } else {
      await p.setString('home_background_path', path);
    }
    notifyListeners();
  }

  Future<void> setHomeBackgroundDataUrl(String? dataUrl) async {
    homeBackgroundDataUrl = dataUrl;
    final p = await SharedPreferences.getInstance();
    if (dataUrl == null || dataUrl.isEmpty) {
      await p.remove('home_background_data');
    } else {
      // Cap ~1.5MB in prefs
      if (dataUrl.length > 2000000) {
        // still store but notify
      }
      await p.setString('home_background_data', dataUrl);
    }
    notifyListeners();
  }

  Future<void> setPlayerLayout(List<String> layout) async {
    playerLayout = List<String>.from(layout);
    await save();
  }


  /// Re-read lyrics choices after returning from the native Kotlin player.
  /// Both sides share the same FlutterSharedPreferences keys.
  Future<void> reloadLyricsPreferences() async {
    final p = await SharedPreferences.getInstance();
    final savedPrimary = p.getString('primary_lyrics_provider') ?? primaryLyricsProvider;
    primaryLyricsProvider = _nativeLyricsProviders.contains(savedPrimary) ? savedPrimary : 'lrclib';
    // The Kotlin player and older app builds may leave this key with a
    // different SharedPreferences value type. Never use getStringList here:
    // its runtime cast can throw when the stored value is not a List<String>.
    final rawBackups = p.get('lyrics_backup_providers');
    final Iterable<Object?> backupValues = rawBackups is Iterable
        ? rawBackups.cast<Object?>()
        : rawBackups is String
            ? rawBackups.split(',')
            : lyricsBackupProviders;
    lyricsBackupProviders = backupValues
        .map((value) => value?.toString().trim() ?? '')
        .where(_nativeLyricsProviders.contains)
        .toSet()
        .toList();
    if (lyricsBackupProviders.isEmpty) {
      lyricsBackupProviders = ['better_lyrics', 'lyrics_plus', 'lrclib'];
    }
    // Persist the migration so the native player and Settings never diverge
    // again because of an old Flutter-only provider id.
    await p.setString('primary_lyrics_provider', primaryLyricsProvider);
    await p.setStringList('lyrics_backup_providers', lyricsBackupProviders);
    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('theme_mode', themeModePreference);
    await p.setBool('lg_enabled', liquidGlassEnabled);
    await p.setDouble('lg_opacity', glassOpacity);
    await p.setDouble('lg_blur', glassBlur);
    await p.setBool('reduce_anim', reduceAnimations);
    await p.setString('performance_profile', performanceProfile);
    await p.setDouble('accessibility_text_scale', textScale);
    await p.setBool('picture_in_picture_enabled', pictureInPictureEnabled);
    await p.setBool('mini_player', showMiniPlayer);
    await p.setBool('mini_player_scroll_collapse', miniPlayerCollapseOnScroll);
    await p.setString('mini_player_collapsed_side', miniPlayerCollapsedSide);
    await p.setBool('mini_player_show_lyrics', miniPlayerShowLyrics);
    await p.setBool('amoled', amoled);
    await p.setString('locale', locale);
    await p.setString('player_font', playerFont);
    await p.setString('selected_font_id', selectedFontId);
    if (customFontPath != null) { await p.setString('custom_font_path', customFontPath!); }
    if (fontFamily != null) { await p.setString('font_family', fontFamily!); }
    await p.setString('profile_theme', profileTheme);
    await p.setString('profile_effect', profileEffect);
    await p.setString('profile_frame', profileFrame);
    await p.setBool('history_local', historyLocal);
    await p.setBool('profile_public', profilePublic);
    await p.setBool('wrapped_share_affinity', wrappedShareAffinity);
    await p.setBool('wrapped_share_location', wrappedShareLocation);
    await p.setBool('dl_wifi', downloadsWifiOnly);
    await p.setBool('crossfade', crossfade);
    await p.setDouble('crossfade_sec', crossfadeSeconds);
    await _syncNativeCrossfade();

    await p.setString('slider_style', sliderStyle);
    await p.setString('slider_thumb', sliderThumb);
    await p.setString('time_display', timeDisplay);
    await p.setString('cover_style', coverStyle);
    await p.setString('artist_style', artistStyle);
    await p.setBool('karaoke_on', karaokeOn);
    await p.setString('primary_lyrics_provider', primaryLyricsProvider);
    await p.setStringList('lyrics_backup_providers', lyricsBackupProviders);
    await p.setString('player_bg', playerBackground);
    await p.setStringList('player_layout', playerLayout);

    await p.setString('pl_list_layout', playlistListLayout);
    await p.setBool('pl_numbers', playlistShowNumbers);
    await p.setBool('pl_drag', playlistDragHandles);
    await p.setString('pl_sort', playlistDefaultSort);
    await p.setString('pl_privacy', playlistDefaultPrivacy);

    await p.setBool('home_sections', homeSectionsEnabled);
    await p.setBool('lib_grid', libraryGrid);
    await p.setBool('lib_recents', libraryRecentsFirst);
    await p.setBool('show_radio', showRadioTab);
    await p.setBool('show_browse', showBrowseTab);
    await p.setBool('search_history', searchHistory);
    await p.setBool('compact_header', compactHeaderOnScroll);
    await p.setBool('nav_labels', navLabels);
    await p.setBool('nav_bubble', navBubble);
    await p.setString('home_density', homeCardDensity);

    await p.setBool('beta_ai_translate', betaAiLyricsTranslate);
    await p.setBool('beta_ai_karaoke', betaAiKaraokeSync);
    await p.setBool('beta_nav_collapse', betaNavCollapseOnScroll);
    await p.setBool('beta_player_blur', betaPlayerBlurDismiss);
    await p.setBool('beta_smart_queue', betaSmartQueue);
    await p.setString('beta_groq_key', betaGroqKey);
    await p.setString('beta_or_key', betaOpenRouterKey);
    await p.setString('notif_sound', notificationSound);
    await p.setBool('notif_sound_on', notificationSoundEnabled);

    for (final e in flags.entries) {
      await p.setBool('flag_${e.key}', e.value);
    }
    notifyListeners();
  }
}
