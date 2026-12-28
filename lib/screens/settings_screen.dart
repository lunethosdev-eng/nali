import 'package:nali/services/search_history.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/canvas_service.dart';
import 'package:nali/services/dj_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/native_preferences_bridge.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/audio_cache_service.dart';
import 'package:nali/services/spotify_service.dart';
import 'package:nali/screens/settings_providers_section.dart';
import 'package:nali/screens/spotify_web_import_screen.dart';
import 'package:nali/screens/listen_together_screen.dart';
import 'package:nali/screens/social_hub_screen.dart';
import 'package:nali/screens/private_friends_map_screen.dart';
import 'package:nali/screens/wrapped_screen.dart';
import 'package:nali/services/wrapped_schedule_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/screens/font_manager_screen.dart';
import 'package:nali/services/account_sessions_service.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/services/lyra_dynamic_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:nali/screens/account_sessions_screen.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:nali/plugins/screens/plugin_store_screen.dart';
import 'package:nali/plugins/screens/my_plugins_screen.dart';
import 'package:nali/plugins/screens/security_center_screen.dart';
import 'package:nali/plugins/screens/external_providers_screen.dart';
import 'package:nali/plugins/screens/developer_center_screen.dart';
import 'package:nali/plugins/screens/plugin_safety_terms_screen.dart';
import 'package:nali/plugins/screens/plugin_report_request_screen.dart';

class SettingsScreen extends StatefulWidget {
  final String? category;
  const SettingsScreen({super.key, this.category});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _showListening = true;
  bool _socialAiMessageAccess = false;
  bool _appleCanvas = false;
  bool _spotifyCanvas = false;
  bool _externalCanvas = true;
  bool _canvasRepeat = false;
  bool _animatedCovers = true;
  bool _lyraEnabled = false;
  bool _lyraAlwaysVisible = false;
  bool _lyraShowRemaining = false;
  bool _lyraLiveLyrics = false;
  bool _lyraVisualizer = false;
  bool _lyraHaptics = true;
  bool _lyraGlass = true;
  bool _lyraChromatic = true;
  bool _lyraHideLandscape = false;
  String _lyraCornerStyle = 'pill';
  String _lyraSpringProfile = 'expressive';
  bool _lyraOverlayPermission = false;
  double _lyraHeightDp = 64;
  double _lyraWidthDp = 260;
  double _lyraOffsetXDp = 0;
  double _lyraOffsetYDp = 0;
  String _lyraSingleGesture = 'expand';
  String _lyraDoubleGesture = 'assistant';
  String _lyraHoldGesture = 'collapse';
  String _lyraPersonality = 'default';
  String _lyraBackgroundPreset = 'midnight';
  String _lyraAnimationStyle = 'spectrum';
  String _lyraVoiceId = 'd4efcc49bf3b4e4da060b23f6d9e5a83';
  bool _lyraVoiceOutput = true;
  bool _lyraPowerButton = false;
  bool _lyraNavGesture = false;
  bool _lyraReduceMotion = false;
  double _lyraGlassIntensity = 1.0;
  String _lyraAccentColor = '';
  bool _lyraAssistantRole = false;
  bool _lyraAccessibility = false;
  String? _lyraCustomBackgroundPath;
  String? _lyraAnimationPresetPath;
  final TextEditingController _lyraCustomPersonalityController = TextEditingController();
  bool _lyraLoading = true;
  List<Map<String, dynamic>> _lyraHistory = const [];
  Timer? _lyraUpdateDebounce;

  @override
  void initState() {
    super.initState();
    _loadLyraSettings();
    _loadSocialAiPrivacy();
    SupabaseService.getProfile().then((profile) {
      if (mounted && profile != null) setState(() {
        _showListening = profile['show_listening'] != false;
        SettingsService.instance.profilePublic = profile['is_public'] != false;
      });
    });
    CanvasService.instance.load();
    NativePreferencesBridge.instance.loadCanvasSettings().then((values) {
      if (!mounted) return;
      setState(() {
        _appleCanvas = values['appleMusic'] ?? false;
        _spotifyCanvas = values['spotify'] ?? false;
        _externalCanvas = values['external'] ?? true;
        _canvasRepeat = values['repeat'] ?? false;
        _animatedCovers = values['animatedCovers'] ?? true;
      });
    }).catchError((error) => debugPrint('Canvas preferences: $error'));
    SpotifyService.instance.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  String get _socialAiPrivacyKey =>
      'nali_social_ai_read_messages_${SupabaseService.kokoro.auth.currentUser?.id ?? 'guest'}';

  Future<void> _loadSocialAiPrivacy() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _socialAiMessageAccess = prefs.getBool(_socialAiPrivacyKey) ?? false);
  }

  Future<void> _setSocialAiPrivacy(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_socialAiPrivacyKey, enabled);
    if (mounted) setState(() => _socialAiMessageAccess = enabled);
  }

  Future<void> _loadLyraSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final permission = await LyraDynamicService.instance.hasOverlayPermission().catchError((_) => false);
    final history = (prefs.getStringList('lyra_recognition_history_v1') ?? const <String>[])
        .take(6).map((raw) => jsonDecode(raw)).whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row)).toList();
    final role = await LyraDynamicService.instance.hasAssistantRole().catchError((_) => false);
    final a11y = await LyraDynamicService.instance.isAccessibilityEnabled().catchError((_) => false);
    if (!mounted) return;
    setState(() {
      _lyraAssistantRole = role;
      _lyraAccessibility = a11y;
      _lyraEnabled = (prefs.getBool('lyra_dynamic_enabled') ?? false) && permission;
      _lyraAlwaysVisible = prefs.getBool('lyra_dynamic_always') ?? false;
      _lyraShowRemaining = prefs.getBool('lyra_dynamic_remaining') ?? false;
      _lyraLiveLyrics = prefs.getBool('lyra_dynamic_live_lyrics') ?? false;
      _lyraVisualizer = prefs.getBool('lyra_dynamic_visualizer') ?? false;
      _lyraHaptics = prefs.getBool('lyra_dynamic_haptics') ?? true;
      _lyraGlass = prefs.getBool('lyra_dynamic_glass') ?? true;
      _lyraChromatic = prefs.getBool('lyra_dynamic_chromatic') ?? true;
      _lyraHideLandscape = prefs.getBool('lyra_dynamic_hide_landscape') ?? false;
      _lyraHeightDp = (prefs.getInt('lyra_dynamic_height') ?? 64).toDouble();
      _lyraCornerStyle = prefs.getString('lyra_dynamic_corner') ?? 'pill';
      _lyraSpringProfile = prefs.getString('lyra_dynamic_spring') ?? 'expressive';
      _lyraWidthDp = (prefs.getInt('lyra_dynamic_width') ?? 260).toDouble();
      _lyraOffsetXDp = (prefs.getInt('lyra_dynamic_x') ?? 0).toDouble();
      _lyraOffsetYDp = (prefs.getInt('lyra_dynamic_y') ?? 0).toDouble();
      _lyraSingleGesture = prefs.getString('lyra_gesture_single') ?? 'expand';
      _lyraDoubleGesture = prefs.getString('lyra_gesture_double') ?? 'assistant';
      _lyraHoldGesture = prefs.getString('lyra_gesture_hold') ?? 'collapse';
      _lyraPersonality = prefs.getString('lyra_personality') ?? 'default';
      _lyraBackgroundPreset = prefs.getString('lyra_background_preset') ?? 'midnight';
      _lyraAnimationStyle = prefs.getString('lyra_animation_style') ?? 'spectrum';
      _lyraVoiceId = prefs.getString('lyra_voice_id') ?? 'd4efcc49bf3b4e4da060b23f6d9e5a83';
      _lyraVoiceOutput = prefs.getBool('lyra_voice_output') ?? true;
      _lyraPowerButton = prefs.getBool('lyra_assistant_power_button') ?? false;
      _lyraNavGesture = prefs.getBool('lyra_assistant_nav_gesture') ?? false;
      _lyraReduceMotion = prefs.getBool('lyra_reduce_motion') ?? false;
      _lyraGlassIntensity = prefs.getDouble('lyra_glass_intensity') ?? 1.0;
      _lyraAccentColor = prefs.getString('lyra_accent_color') ?? '';
      _lyraCustomPersonalityController.text = prefs.getString('lyra_personality_custom') ?? '';
      _lyraOverlayPermission = permission;
      _lyraHistory = history;
      _lyraLoading = false;
    });
  }

  Future<void> _setLyraEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!enabled) {
      await LyraDynamicService.instance.disable();
      await prefs.setBool('lyra_dynamic_enabled', false);
      if (mounted) setState(() => _lyraEnabled = false);
      return;
    }
    final started = await LyraDynamicService.instance.enable(
      alwaysVisible: _lyraAlwaysVisible,
      showRemaining: _lyraShowRemaining,
      showLiveLyrics: _lyraLiveLyrics,
      visualizerEnabled: _lyraVisualizer, hapticsEnabled: _lyraHaptics,
      glassEnabled: _lyraGlass, chromaticEnabled: _lyraChromatic,
      heightDp: _lyraHeightDp.round(), cornerStyle: _lyraCornerStyle, springProfile: _lyraSpringProfile,
      widthDp: _lyraWidthDp.round(), offsetXDp: _lyraOffsetXDp.round(), offsetYDp: _lyraOffsetYDp.round(), gestureSingle: _lyraSingleGesture, gestureDouble: _lyraDoubleGesture, gestureHold: _lyraHoldGesture, personality: _lyraPersonality, backgroundPreset: _lyraBackgroundPreset, animationStyle: _lyraAnimationStyle, customPersonality: _lyraCustomPersonalityController.text.trim(), voiceId: _lyraVoiceId, voiceOutputEnabled: _lyraVoiceOutput,
      assistantPowerButton: _lyraPowerButton, assistantNavGesture: _lyraNavGesture,
      reduceMotion: _lyraReduceMotion, accentColor: _lyraAccentColor,
      glassIntensity: _lyraGlassIntensity,
      hideInLandscape: _lyraHideLandscape,
    );
    final permission = await LyraDynamicService.instance.hasOverlayPermission();
    await prefs.setBool('lyra_dynamic_enabled', started);
    if (!mounted) return;
    setState(() { _lyraEnabled = started; _lyraOverlayPermission = permission; });
    if (!started) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Concede el permiso de superposición en Android y vuelve a activar Lyra.', 'Grant Android overlay permission, then enable Lyra again.'))));
    }
  }

  void _scheduleLyraOptionsUpdate() {
    _lyraUpdateDebounce?.cancel();
    _lyraUpdateDebounce = Timer(const Duration(milliseconds: 140), () {
      if (mounted) _updateLyraOptions();
    });
  }

  Future<void> _updateLyraOptions() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lyra_dynamic_always', _lyraAlwaysVisible);
    await prefs.setBool('lyra_dynamic_remaining', _lyraShowRemaining);
    await prefs.setBool('lyra_dynamic_live_lyrics', _lyraLiveLyrics);
    await prefs.setBool('lyra_dynamic_visualizer', _lyraVisualizer);
    await prefs.setBool('lyra_dynamic_haptics', _lyraHaptics);
    await prefs.setBool('lyra_dynamic_glass', _lyraGlass);
    await prefs.setBool('lyra_dynamic_chromatic', _lyraChromatic);
    await prefs.setBool('lyra_dynamic_hide_landscape', _lyraHideLandscape);
    await prefs.setInt('lyra_dynamic_height', _lyraHeightDp.round());
    await prefs.setString('lyra_dynamic_corner', _lyraCornerStyle);
    await prefs.setString('lyra_dynamic_spring', _lyraSpringProfile);
    await prefs.setInt('lyra_dynamic_width', _lyraWidthDp.round());
    await prefs.setInt('lyra_dynamic_x', _lyraOffsetXDp.round());
    await prefs.setInt('lyra_dynamic_y', _lyraOffsetYDp.round());
    await prefs.setString('lyra_gesture_single', _lyraSingleGesture);
    await prefs.setString('lyra_gesture_double', _lyraDoubleGesture);
    await prefs.setString('lyra_gesture_hold', _lyraHoldGesture);
    await prefs.setString('lyra_personality', _lyraPersonality);
    await prefs.setString('lyra_background_preset', _lyraBackgroundPreset);
    await prefs.setString('lyra_animation_style', _lyraAnimationStyle);
    await prefs.setString('lyra_voice_id', _lyraVoiceId);
    await prefs.setBool('lyra_voice_output', _lyraVoiceOutput);
    await prefs.setBool('lyra_assistant_power_button', _lyraPowerButton);
    await prefs.setBool('lyra_assistant_nav_gesture', _lyraNavGesture);
    await prefs.setBool('lyra_reduce_motion', _lyraReduceMotion);
    await prefs.setDouble('lyra_glass_intensity', _lyraGlassIntensity);
    await prefs.setString('lyra_accent_color', _lyraAccentColor);
    await prefs.setString('lyra_personality_custom', _lyraCustomPersonalityController.text.trim());
    if (_lyraEnabled) {
      await LyraDynamicService.instance.enable(alwaysVisible: _lyraAlwaysVisible, showRemaining: _lyraShowRemaining, showLiveLyrics: _lyraLiveLyrics, visualizerEnabled: _lyraVisualizer, hapticsEnabled: _lyraHaptics, glassEnabled: _lyraGlass, chromaticEnabled: _lyraChromatic, heightDp: _lyraHeightDp.round(), cornerStyle: _lyraCornerStyle, springProfile: _lyraSpringProfile, widthDp: _lyraWidthDp.round(), offsetXDp: _lyraOffsetXDp.round(), offsetYDp: _lyraOffsetYDp.round(), gestureSingle: _lyraSingleGesture, gestureDouble: _lyraDoubleGesture, gestureHold: _lyraHoldGesture, personality: _lyraPersonality, backgroundPreset: _lyraBackgroundPreset, animationStyle: _lyraAnimationStyle, customPersonality: _lyraCustomPersonalityController.text.trim(), voiceId: _lyraVoiceId, voiceOutputEnabled: _lyraVoiceOutput, assistantPowerButton: _lyraPowerButton, assistantNavGesture: _lyraNavGesture, reduceMotion: _lyraReduceMotion, accentColor: _lyraAccentColor, glassIntensity: _lyraGlassIntensity, hideInLandscape: _lyraHideLandscape);
    }
  }

  Future<void> _setLyraVisualizer(bool enabled) async {
    if (enabled) {
      final status = await Permission.microphone.status;
      if (!status.isGranted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Primero inicia Lyra Assistant y concede el permiso de audio. Android exige ese permiso técnico para leer el audio de BitChord; el visualizador no graba el micrófono.', 'First start Lyra Assistant and grant audio permission. Android requires this technical permission to read BitChord output; the visualizer does not record the microphone.'))));
        return;
      }
    }
    if (mounted) setState(() => _lyraVisualizer = enabled);
    await _updateLyraOptions();
  }

  Future<void> _refreshLyraPermission() async {
    final permission = await LyraDynamicService.instance.hasOverlayPermission();
    if (mounted) setState(() => _lyraOverlayPermission = permission);
    if (permission) await _setLyraEnabled(true);
    else await LyraDynamicService.instance.requestOverlayPermission();
  }

  Future<void> _openLyraRecognition() async {
    await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const _LyraSettingsAssistantDialog());
  }

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  String _spotifyErrorText() {
    final err = SpotifyService.instance.friendlyError.isNotEmpty ? SpotifyService.instance.friendlyError : (SpotifyService.instance.lastError ?? "");
    if (err == null || err.isEmpty) {
      return t(
        'No se pudo conectar. Revisa Client ID y redirect pokke://spotify-callback en Spotify Dashboard',
        'Could not connect. Check Client ID and pokke://spotify-callback in Spotify Dashboard',
      );
    }
    return err;
  }


  Future<void> _importSpotifyWithPicker(BuildContext context) async {
    String t(String es, String en) =>
        SettingsService.instance.locale == 'en' ? en : es;
    final lists = await SpotifyService.instance.fetchPlaylists();
    if (!mounted) return;
    if (lists.isEmpty) {
      final err = SpotifyService.instance.friendlyError.isNotEmpty ? SpotifyService.instance.friendlyError : (SpotifyService.instance.lastError ?? "");
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            err != null && err.isNotEmpty
                ? err
                : t(
                    'No hay playlists (¿permisos? vuelve a Conectar)',
                    'No playlists (permissions? reconnect)',
                  ),
          ),
          backgroundColor: const Color(0xFF3A1A1A),
        ),
      );
      return;
    }
    final selected = <String>{};
    var includeLiked = true;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSt) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      t('Elige playlists a importar', 'Pick playlists to import'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: includeLiked,
                      activeColor: const Color(0xFF1DB954),
                      title: Text(t('Liked Songs', 'Liked Songs'),
                          style: const TextStyle(color: Colors.white)),
                      onChanged: (v) => setSt(() => includeLiked = v ?? true),
                    ),
                    SizedBox(
                      height: MediaQuery.of(ctx).size.height * 0.45,
                      child: ListView.builder(
                        itemCount: lists.length,
                        itemBuilder: (_, i) {
                          final pl = lists[i];
                          final id = (pl['id'] ?? '').toString();
                          final name = (pl['name'] ?? 'Playlist').toString();
                          final total = pl['tracks']?['total'];
                          final checked = selected.contains(id);
                          return CheckboxListTile(
                            value: checked,
                            activeColor: const Color(0xFF1DB954),
                            title: Text(name,
                                style: const TextStyle(color: Colors.white)),
                            subtitle: total != null
                                ? Text(
                                    '$total tracks',
                                    style: TextStyle(
                                        color: Colors.white.withOpacity(0.45),
                                        fontSize: 12),
                                  )
                                : null,
                            onChanged: (v) {
                              setSt(() {
                                if (v == true) {
                                  selected.add(id);
                                } else {
                                  selected.remove(id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1DB954),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          t('Importar seleccionadas', 'Import selected'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (ok != true || !mounted) return;
    if (selected.isEmpty && !includeLiked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('No elegiste ninguna', 'None selected'))),
      );
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1E),
        content: Row(
          children: [
            const CircularProgressIndicator(color: Color(0xFF1DB954)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                t('Importando Spotify…', 'Importing Spotify…'),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    try {
      final n = await SpotifyService.instance.importSelectedPlaylists(
        selected.toList(),
        includeLiked: includeLiked,
      );
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('Importadas: $n playlists', 'Imported: $n playlists'),
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _lyraUpdateDebounce?.cancel();
    _lyraCustomPersonalityController.dispose();
    super.dispose();
  }

  Future<void> _pickLyraBackground() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88, maxWidth: 1400);
    if (picked == null) return;
    final directory = await getApplicationDocumentsDirectory();
    final target = File('${directory.path}/lyra_dynamic_background${picked.path.toLowerCase().endsWith('.png') ? '.png' : '.jpg'}');
    await File(picked.path).copy(target.path);
    _lyraCustomBackgroundPath = target.path;
    await LyraDynamicService.instance.setCustomBackground(target.path);
    if (mounted) setState(() {});
  }


  Future<void> _pickLyraAnimationPreset() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.single;
    final bytes = picked.bytes ?? (picked.path != null ? await File(picked.path!).readAsBytes() : null);
    if (bytes == null) return;
    Map<String, dynamic> preset;
    try {
      preset = Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
      final style = (preset['style'] ?? 'spectrum').toString();
      final color = (preset['color'] ?? '#DCD2FF').toString();
      final intensity = (preset['intensity'] is num ? preset['intensity'] as num : 1).toDouble();
      if (!{'spectrum', 'wave', 'pulse', 'dots', 'mirror', 'ribbon', 'orbit', 'aurora', 'spark'}.contains(style) ||
          !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(color) || intensity < 0.4 || intensity > 1.8) {
        throw const FormatException('Preset fuera del formato admitido.');
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('El archivo no es un preset Lyra válido.', 'This is not a valid Lyra preset.'))));
      return;
    }
    final directory = await getApplicationDocumentsDirectory();
    final target = File('${directory.path}/lyra_animation_${DateTime.now().millisecondsSinceEpoch}.json');
    await target.writeAsBytes(bytes, flush: true);
    await LyraDynamicService.instance.setCustomAnimationPreset(target.path);
    if (!mounted) return;
    setState(() {
      _lyraAnimationPresetPath = target.path;
      _lyraAnimationStyle = preset['style'].toString();
    });
    await _updateLyraOptions();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Preset de animación importado.', 'Animation preset imported.'))));
  }

  Widget _lyraGestureDropdown(String value, ValueChanged<String> onChanged) => DropdownButtonFormField<String>(
    value: value, dropdownColor: const Color(0xff202027), decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
    items: [DropdownMenuItem(value: 'expand', child: Text(t('Expandir / contraer', 'Expand / collapse'))), DropdownMenuItem(value: 'collapse', child: Text(t('Cerrar expansión', 'Close expanded mode'))), DropdownMenuItem(value: 'assistant', child: Text('Lyra Assistant')), DropdownMenuItem(value: 'play_pause', child: Text(t('Reproducir / pausar', 'Play / pause')))],
    onChanged: (v) { if (v != null) onChanged(v); },
  );

  @override
  Widget build(BuildContext context) {
    final s = SettingsService.instance;
    final lyraDimensionMax = (MediaQuery.of(context).size.shortestSide - 20.0).clamp(160.0, 1200.0);
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        if (widget.category == null) return _buildCategoryDashboard(s);
        return Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: Text(_categoryTitle(widget.category!)),
            foregroundColor: Colors.white,
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: Colors.transparent,
            forceMaterialTransparency: true,
          ),
          body: Stack(
            fit: StackFit.expand,
            children: [
              const CustomAppBackground(scrimOpacity: 0.42),
              ListView(
                padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + kToolbarHeight + 8, 16, 40),
                children: [
              if (widget.category == 'appearance') ...[
              // ── IDIOMA ────────────────────────────────────────
              _section(t('Tema de la aplicación', 'App theme')),
              LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                RadioListTile<String>(value: 'dark', groupValue: s.themeModePreference, activeColor: const Color(0xfffc3c44), title: Text(t('Oscuro', 'Dark'), style: const TextStyle(color: Colors.white)), onChanged: (v) => s.setThemeModePreference(v!)),
                RadioListTile<String>(value: 'light', groupValue: s.themeModePreference, activeColor: const Color(0xfffc3c44), title: Text(t('Claro', 'Light'), style: const TextStyle(color: Colors.white)), onChanged: (v) => s.setThemeModePreference(v!)),
                RadioListTile<String>(value: 'system', groupValue: s.themeModePreference, activeColor: const Color(0xfffc3c44), title: Text(t('Automático (sistema)', 'System automatic'), style: const TextStyle(color: Colors.white)), onChanged: (v) => s.setThemeModePreference(v!)),
              ])),
              _section(t('Idioma', 'Language')),

              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    RadioListTile<String>(
                      value: 'es',
                      groupValue: s.locale,
                      activeColor: const Color(0xfffc3c44),
                      title: const Text('Español',
                          style: TextStyle(color: Colors.white)),
                      onChanged: (v) async {
                        s.locale = v!;
                        await s.save();
                      },
                    ),
                    RadioListTile<String>(
                      value: 'en',
                      groupValue: s.locale,
                      activeColor: const Color(0xfffc3c44),
                      title: const Text('English',
                          style: TextStyle(color: Colors.white)),
                      onChanged: (v) async {
                        s.locale = v!;
                        await s.save();
                      },
                    ),
                  ],
                ),
              ),

              // ── APARIENCIA RÁPIDA ─────────────────────────────
              _section(t('Apariencia rápida', 'Quick appearance')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Liquid Glass', 'Liquid Glass'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.liquidGlassEnabled,
                      onChanged: (v) => s.setFlag('ui_liquid_glass', v),
                    ),
                    if (s.liquidGlassEnabled) ...[
                      ListTile(
                        title: Text(t('Opacidad', 'Opacity'),
                            style: const TextStyle(color: Colors.white70)),
                        subtitle: Slider(
                          value: s.glassOpacity.clamp(0.04, 0.4),
                          min: 0.04,
                          max: 0.4,
                          activeColor: const Color(0xfffc3c44),
                          onChanged: (v) {
                            s.glassOpacity = v;
                            s.save();
                          },
                        ),
                      ),
                      ListTile(
                        title: Text(t('Blur', 'Blur'),
                            style: const TextStyle(color: Colors.white70)),
                        subtitle: Slider(
                          value: s.glassBlur.clamp(0, 40),
                          min: 0,
                          max: 40,
                          activeColor: const Color(0xfffc3c44),
                          onChanged: (v) {
                            s.glassBlur = v;
                            s.save();
                          },
                        ),
                      ),
                    ],
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Tema AMOLED', 'AMOLED theme'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.amoled,
                      onChanged: (v) => s.setFlag('ui_amoled', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Reducir animaciones', 'Reduce animations'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.reduceAnimations,
                      onChanged: (v) => s.setFlag('ui_reduce_anim', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Mini player', 'Mini player'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.showMiniPlayer,
                      onChanged: (v) => s.setFlag('ui_mini_player', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Mini player circular al hacer scroll', 'Collapse mini player on scroll'),
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Se convierte en un círculo compacto.', 'Turns into a compact floating circle.'),
                          style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
                      value: s.miniPlayerCollapseOnScroll,
                      onChanged: (v) async { s.miniPlayerCollapseOnScroll = v; await s.save(); },
                    ),
                    ListTile(
                      title: Text(t('Posición del mini player', 'Mini player position'),
                          style: const TextStyle(color: Colors.white)),
                      trailing: SegmentedButton<String>(
                        segments: [
                          ButtonSegment(value: 'left', label: Text(t('Izquierda', 'Left'))),
                          ButtonSegment(value: 'right', label: Text(t('Derecha', 'Right'))),
                        ],
                        selected: {s.miniPlayerCollapsedSide},
                        onSelectionChanged: (v) async { s.miniPlayerCollapsedSide = v.first; await s.save(); },
                      ),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Letras sincronizadas en mini player', 'Synced lyrics in mini player'),
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Muestra la línea actual del karaoke.', 'Shows the current karaoke line.'),
                          style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
                      value: s.miniPlayerShowLyrics,
                      onChanged: (v) async { s.miniPlayerShowLyrics = v; await s.save(); },
                    ),
                  ],
                ),
              ),

              // ── TYPOGRAPHY ────────────────────────────────────
              _section(t('Tipografía', 'Typography')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: const Icon(Icons.font_download_outlined, color: Colors.white70),
                  title: Text(t('Fuentes', 'Fonts'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Elige o importa tu propia tipografía', 'Choose or import your own typeface'), style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FontManagerScreen())),
                ),
              ),
              _section(t('Fondo de Home', 'Home background')),
              LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                if (!kIsWeb && s.homeBackgroundPath != null && File(s.homeBackgroundPath!).existsSync())
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.file(File(s.homeBackgroundPath!), height: 110, width: double.infinity, fit: BoxFit.cover)),
                if (kIsWeb && s.homeBackgroundDataUrl != null && s.homeBackgroundDataUrl!.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      base64Decode(s.homeBackgroundDataUrl!.contains(',')
                          ? s.homeBackgroundDataUrl!.split(',').last
                          : s.homeBackgroundDataUrl!),
                      height: 110,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                ListTile(leading: const Icon(Icons.wallpaper_rounded, color: Colors.white70), title: Text(t('Seleccionar imagen', 'Choose image'), style: const TextStyle(color: Colors.white)), onTap: _pickHomeBackground),
                if (s.homeBackgroundPath != null)
                  ListTile(leading: const Icon(Icons.delete_outline_rounded, color: Colors.white70), title: Text(t('Quitar fondo', 'Remove background'), style: const TextStyle(color: Colors.white)), onTap: _clearHomeBackground),
              ])),
              _incompleteNote(t('El modo oscuro sigue siendo el tema global actual. El modo claro global todavía requiere una migración visual de todas las pantallas.', 'Dark mode remains the current global theme. A global light theme still requires a visual migration of all screens.')),
              ],
              if (widget.category == 'playback') ...[
              // ── PLAYBACK ──────────────────────────────────────
              _section(t('Reproducción', 'Playback')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Crossfade entre canciones', 'Crossfade between songs'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.crossfade,
                      onChanged: (v) => s.setFlag('play_crossfade', v),
                    ),
                    if (s.crossfade)
                      ListTile(
                        title: Text(
                            t('Duración (${s.crossfadeSeconds.round()}s)',
                                'Duration (${s.crossfadeSeconds.round()}s)'),
                            style: const TextStyle(color: Colors.white70)),
                        subtitle: Slider(
                          value: s.crossfadeSeconds.clamp(2, 12),
                          min: 2,
                          max: 12,
                          activeColor: const Color(0xfffc3c44),
                          onChanged: (v) {
                            s.crossfadeSeconds = v;
                            s.save();
                          },
                        ),
                      ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Karaoke', 'Karaoke'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.karaokeOn,
                      onChanged: (v) => s.setFlag('play_karaoke', v),
                    ),
                  ],
                ),
              ),

              ],
              if (widget.category == 'dj') ...[
                _section(t('Radio', 'Radio')),
                const _DjSettingsPanel(),
                ListTile(
                  leading: const Icon(Icons.radio_rounded, color: Color(0xfffc3c44)),
                  title: Text(t('Abrir Radio', 'Open Radio'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Pantalla dedicada con blob y voz', 'Dedicated blob + voice screen'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  onTap: () => Navigator.of(context).pushNamed('/dj'),
                ),
                _incompleteNote(t(
                  'Coloca los MP3 en assets/dj/nugget_dj/ (welcome, pause, skip, …) y haz rebuild. Más DJs = más carpetas bajo assets/dj/.',
                  'Put MP3s in assets/dj/nugget_dj/ (welcome, pause, skip, …) and rebuild. More DJs = more folders under assets/dj/.',
                )),
              ],
              if (widget.category == 'canvas') ...[
                _section(t('Canvas y portadas animadas', 'Canvas and animated covers')),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                  _canvasSwitch('appleMusic', t('Canvas de Apple Music', 'Apple Music Canvas'), _appleCanvas),
                  _canvasSwitch('spotify', t('Canvas de Spotify', 'Spotify Canvas'), _spotifyCanvas),
                  _canvasSwitch('external', t('Fuentes externas', 'External sources'), _externalCanvas),
                  _canvasSwitch('repeat', t('Mantener Canvas durante toda la canción', 'Keep Canvas playing for the whole song'), _canvasRepeat),
                  _canvasSwitch('animatedCovers', t('Portadas animadas', 'Animated covers'), _animatedCovers),
                ])),
                _incompleteNote(t('Las preferencias se guardan en este dispositivo. La reproducción de Canvas depende de la fuente y de las capacidades de la plataforma.', 'Preferences are saved on this device. Canvas playback depends on source and platform capabilities.')),
              ],
              if (widget.category == 'library') ...[
              // ── CACHE ─────────────────────────────────────────
              _section(t('Almacenamiento', 'Storage')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: const Icon(Icons.sd_storage_outlined, color: Colors.white70),
                  title: Text(t('Caché de audio', 'Audio cache'),
                      style: const TextStyle(color: Colors.white)),
                  subtitle: FutureBuilder<int>(
                    future: AudioCacheService.instance.cachedSongCount(),
                    builder: (_, snap) {
                      final n = snap.data ?? 0;
                      return Text(
                        t('$n canciones en caché', '$n songs cached'),
                        style: TextStyle(
                            color: Colors.white.withOpacity(0.45), fontSize: 12),
                      );
                    },
                  ),
                ),
              ),

              // ── SPOTIFY ───────────────────────────────────────
                                          _section(t('Cuentas vinculadas', 'Linked accounts')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: const Icon(Icons.library_music, color: Color(0xFF1DB954)),
                  title: Text(t('Spotify (Web)', 'Spotify (Web)'),
                      style: const TextStyle(color: Colors.white)),
                  subtitle: Text(
                    t(
                      'Sin API · inicia sesión en un navegador in-app, extrae playlists y las busca en Pokke.',
                      'No API · sign in via in-app browser, extract playlists, match in Pokke.',
                    ),
                    style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const SpotifyWebImportScreen()),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              LiquidGlass(
                    borderRadius: BorderRadius.circular(14),
                    child: ListTile(
                      leading: const Icon(Icons.auto_awesome_rounded, color: Color(0xfffc3c44)),
                      title: Text(t('Nali Wrapped', 'Nali Wrapped'), style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        WrappedScheduleService.instance.isWrappedAvailable
                            ? t('Tu Rap del año ya está listo', 'Your yearly Rap is ready')
                            : (WrappedScheduleService.instance.isCountdownPeriod
                                ? t('Cuenta regresiva hasta el 1 de diciembre', 'Countdown to December 1')
                                : t('Disponible cada 1 de diciembre', 'Unlocks every December 1')),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                      onTap: () {
                        if (WrappedScheduleService.instance.isWrappedAvailable) {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const WrappedScreen()));
                        } else {
                          final days = WrappedScheduleService.instance.daysUntilUnlock;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(days != null
                                ? t('Faltan $days días para el Wrapped', '$days days until Wrapped')
                                : t('Disponible el 1 de diciembre', 'Available December 1')),
                          ));
                        }
                      },
                    ),
                  ),
                  LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  leading: const Icon(Icons.headphones, color: Color(0xfffc3c44)),
                  title: Text(t('Escuchar juntos', 'Listen together'),
                      style: const TextStyle(color: Colors.white)),
                  subtitle: Text(
                    t('Beta · salas con código y sesión dual',
                        'Beta · room codes and dual session'),
                    style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const ListenTogetherScreen()),
                    );
                  },
                ),
              ),

              ],
              if (widget.category == 'advanced') ...[
              // ── PERFORMANCE / ACCESSIBILITY / PIP ─────────────
              _section(t('Rendimiento y accesibilidad', 'Performance & accessibility')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(children: [
                  ListTile(
                    title: Text(t('Perfil de rendimiento', 'Performance profile'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(
                      t('Muy bajo / Bajo limitan blur; Equilibrado es el default; Alto / Ultra maximizan efectos, Canvas y caché.', 'Ultra-low / Low limit blur; Balanced is default; High / Ultra maximize effects, Canvas and cache.'),
                      style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12),
                    ),
                    trailing: DropdownButton<String>(
                      value: s.performanceProfile,
                      dropdownColor: const Color(0xff202024),
                      style: const TextStyle(color: Colors.white),
                      underline: const SizedBox.shrink(),
                      items: [
                        DropdownMenuItem(value: 'ultra_low', child: Text(t('Muy bajo', 'Ultra low'))),
                        DropdownMenuItem(value: 'low', child: Text(t('Bajo', 'Low'))),
                        DropdownMenuItem(value: 'balanced', child: Text(t('Equilibrado', 'Balanced'))),
                        DropdownMenuItem(value: 'high', child: Text(t('Alto', 'High'))),
                        DropdownMenuItem(value: 'ultra', child: Text(t('Ultra', 'Ultra'))),
                      ],
                      onChanged: (value) { if (value != null) s.setPerformanceProfile(value); },
                    ),
                  ),
                  const Divider(height: 1, color: Colors.white10),
                  ListTile(
                    title: Text(t('Tamaño del texto', 'Text size'), style: const TextStyle(color: Colors.white)),
                    subtitle: Slider(
                      value: s.textScale.clamp(0.85, 1.35).toDouble(), min: 0.85, max: 1.35, divisions: 10,
                      activeColor: const Color(0xfffc3c44),
                      label: '${(s.textScale * 100).round()}%',
                      onChanged: (value) { s.textScale = value; s.save(); },
                    ),
                    trailing: Text('${(s.textScale * 100).round()}%', style: const TextStyle(color: Colors.white70)),
                  ),
                  const Divider(height: 1, color: Colors.white10),
                  ListTile(
                    leading: const Icon(Icons.keyboard_outlined, color: Colors.white70),
                    title: Text(t('Atajos de teclado', 'Keyboard shortcuts'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text('Espacio: reproducir/pausar · Ctrl + ←/→: anterior/siguiente · Shift + ←/→: ±10 s', style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 11)),
                  ),
                  if (kIsWeb) ...[
                    const Divider(height: 1, color: Colors.white10),
                    ListTile(
                      leading: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white70),
                      title: Text('Picture in Picture', style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('El navegador no ofrece una ventana PiP genérica para un reproductor de audio Flutter. No se activa una ventana de vídeo falsa.', 'Browsers do not provide generic Picture-in-Picture for a Flutter audio player. Nali will not create a fake video window.'), style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12)),
                    ),
                  ],
                  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                    const Divider(height: 1, color: Colors.white10),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Picture in Picture', 'Picture in Picture'), style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Al salir de la app, el reproductor nativo puede quedarse en una ventana flotante.', 'When leaving the app, the native player can remain in a floating window.'), style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12)),
                      value: s.pictureInPictureEnabled,
                      onChanged: (value) async {
                        await s.setPictureInPictureEnabled(value);
                        await NativePlayerBridge.instance.invoke<bool>('setPipEnabled', {'enabled': value});
                      },
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: 14),
              // ── EDITORES ──────────────────────────────────────
              _section(t('Estudio', 'Studio')),
              Text(
                t(
                  'Cada editor abre una pantalla completa para diseñar esa parte de la app. No son interruptores sueltos.',
                  'Each editor opens a full screen to design that part of the app. Not loose toggles.',
                ),
                style: TextStyle(
                    color: Colors.white.withOpacity(0.42), fontSize: 12, height: 1.35),
              ),
              const SizedBox(height: 12),
              _editorCard(
                icon: Icons.graphic_eq_rounded,
                color: const Color(0xFF2EE6A6),
                title: t('Editor de Mezcla', 'Mix Editor'),
                subtitle: t(
                  'Combina dos canciones con timeline, punto de corte y crossfade real.',
                  'Blend two tracks with timeline, cut point and real crossfade.',
                ),
                where: t(
                  'También desde el menú ⋮ del player → Combinar.',
                  'Also from player ⋮ menu → Blend.',
                ),
                onTap: () => Navigator.pushNamed(context, '/mix'),
              ),
              _editorCard(
                icon: Icons.queue_music_rounded,
                color: const Color(0xFF6C8CFF),
                title: t('Playlists · defaults', 'Playlists · defaults'),
                subtitle: t(
                  'Densidad de lista, numeración, asas, orden y privacidad por defecto.',
                  'List density, numbers, handles, sort and default privacy.',
                ),
                where: t(
                  'Afecta todas las playlists nuevas y la vista de detalle.',
                  'Affects new playlists and the detail view.',
                ),
                onTap: () => _openPlaylistDefaults(),
              ),

              ],
              
              if (widget.category == 'extensions') ...[
                _section(t('Nali Plugin Store', 'Nali Plugin Store')),
                Text(
                  t(
                    'Personaliza Nali con extensiones de la comunidad. Usa tu cuenta actual; no hace falta crear otra.',
                    'Personalize Nali with community extensions. Use your current account; no new account needed.',
                  ),
                  style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12, height: 1.35),
                ),
                const SizedBox(height: 12),
                LiquidGlass(
                  borderRadius: BorderRadius.circular(14),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.extension_rounded, color: Color(0xfffc3c44)),
                        title: Text(t('Abrir tienda', 'Open store'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
                        subtitle: Text(t('Descubrir e instalar plugins', 'Discover and install plugins'), style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12)),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginStoreScreen())),
                      ),
                      ListTile(
                        leading: const Icon(Icons.inventory_2_outlined, color: Colors.white70),
                        title: Text(t('Mis plugins', 'My plugins'), style: const TextStyle(color: Colors.white)),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyPluginsScreen())),
                      ),
                      ListTile(
                        leading: const Icon(Icons.shield_outlined, color: Colors.white70),
                        title: Text(t('Centro de seguridad', 'Security Center'), style: const TextStyle(color: Colors.white)),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SecurityCenterScreen())),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _section(t('Desarrolladores', 'Developers')),
                LiquidGlass(
                  borderRadius: BorderRadius.circular(14),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.badge_outlined, color: Color(0xfffc3c44)),
                        title: Text(t('Convertirse en desarrollador', 'Become a developer'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
                        subtitle: Text(t('Solicitud con tu cuenta Nali actual', 'Apply with your current Nali account'), style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12)),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeveloperCenterScreen())),
                      ),

                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _section(t('Seguridad y términos', 'Safety and terms')),
                LiquidGlass(
                  borderRadius: BorderRadius.circular(14),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.info_outline_rounded, color: Colors.white70),
                        title: Text(t('Términos de plugins', 'Plugin terms'), style: const TextStyle(color: Colors.white)),
                        subtitle: Text(
                          t('Riesgos, verificación y buenas prácticas', 'Risks, verification and best practices'),
                          style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12),
                        ),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginSafetyTermsScreen())),
                      ),
                      ListTile(
                        leading: const Icon(Icons.flag_outlined, color: Colors.white70),
                        title: Text(t('Reportar plugin o desarrollador', 'Report plugin or developer'), style: const TextStyle(color: Colors.white)),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginReportRequestScreen(kind: PluginFeedbackKind.report))),
                      ),
                      ListTile(
                        leading: const Icon(Icons.lightbulb_outline, color: Color(0xfffc3c44)),
                        title: Text(t('Pedir función oficial', 'Request official feature'), style: const TextStyle(color: Colors.white)),
                        subtitle: Text(
                          t('Proveedor o tema nativo; agrupamos votos', 'Native provider or theme; we aggregate votes'),
                          style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12),
                        ),
                        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginReportRequestScreen(kind: PluginFeedbackKind.officialRequest))),
                      ),
                    ],
                  ),
                ),
              ],

              if (widget.category == 'account') ...[
              // ── ACCOUNT ───────────────────────────────────────
              _section(t('Cuenta', 'Account')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    ListTile(
                      leading:
                          const Icon(Icons.person_outline, color: Colors.white70),
                      title: Text(t('Editar perfil', 'Edit profile'),
                          style: const TextStyle(color: Colors.white)),
                      trailing:
                          const Icon(Icons.chevron_right, color: Colors.white38),
                      onTap: () => Navigator.pushNamed(context, '/profile_edit'),
                    ),
                    if ((SupabaseService.currentUser?.email ?? '')
                            .toLowerCase() ==
                        SupabaseService.reservedEmail)
                      ListTile(
                        leading: const Icon(Icons.admin_panel_settings_outlined,
                            color: Colors.white70),
                        title: Text(t('Admin', 'Admin'),
                            style: const TextStyle(color: Colors.white)),
                        trailing: const Icon(Icons.chevron_right,
                            color: Colors.white38),
                        onTap: () => Navigator.pushNamed(context, '/admin'),
                      ),
                    ListTile(
                      leading: const Icon(Icons.email_outlined, color: Colors.white70),
                      title: Text(SupabaseService.currentUser?.email ?? t('Sin sesión', 'Signed out'), style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Correo de la cuenta actual', 'Current account email'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    ),
                    ListTile(
                      leading: const Icon(Icons.lock_reset_rounded, color: Colors.white70),
                      title: Text(t('¿Olvidaste tu contraseña?', 'Forgot your password?'), style: const TextStyle(color: Colors.white)),
                      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                      onTap: _showPasswordRecovery,
                    ),
                    ListTile(
                      leading: const Icon(Icons.switch_account_outlined, color: Colors.white70),
                      title: Text(t('Administrar cuentas', 'Manage accounts'), style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Guardar sesiones y cambiar de cuenta', 'Save sessions and switch accounts'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountSessionsScreen())),
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_forever_outlined, color: Color(0xffff7777)),
                      title: Text(t('Eliminar cuenta', 'Delete account'), style: const TextStyle(color: Color(0xffff7777))),
                      subtitle: Text(t('Requiere una Edge Function protegida', 'Requires a protected Edge Function'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      onTap: _confirmAccountDeletion,
                    ),
                    ListTile(
                      leading: const Icon(Icons.logout_rounded, color: Color(0xffff7777)),
                      title: Text(t('Cerrar sesión', 'Sign out'), style: const TextStyle(color: Color(0xffff7777))),
                      onTap: _confirmSignOut,
                    ),
                  ],
                ),
              ),
              _incompleteNote(t('La recuperación de contraseña y el cierre de sesión ya están conectados. Cambio entre varias cuentas y eliminación de cuenta siguen pendientes de un flujo seguro de backend.', 'Password recovery and sign-out are connected. Multi-account switching and account deletion still require a secure backend flow.')),
              ],
              if (widget.category == 'privacy') ...[
                _section(t('Privacidad de Lyra AI', 'Lyra AI privacy')),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: SwitchListTile(
                  activeColor: const Color(0xfffc3c44),
                  title: Text(t('Permitir resúmenes de conversaciones', 'Allow conversation summaries'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Desactivado por defecto. Lyra solo recibirá el chat que elijas resumir manualmente.', 'Off by default. Lyra only receives the chat you manually choose to summarize.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  value: _socialAiMessageAccess,
                  onChanged: _setSocialAiPrivacy,
                )),
                _section(t('Privacidad del perfil', 'Profile privacy')),

                SwitchListTile(
                  activeColor: const Color(0xfffc3c44),
                  title: Text(t('Aparecer en afinidades del Wrapped', 'Appear in Wrapped affinities'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Otros usuarios con gustos parecidos pueden ver tu nombre en el Rap anual. Desactívalo para ocultarte.', 'Users with similar taste may see your name in annual Wrapped. Turn off to stay private.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  value: s.wrappedShareAffinity,
                  onChanged: (value) async {
                    final old = s.wrappedShareAffinity;
                    setState(() => s.wrappedShareAffinity = value);
                    try {
                      await s.setFlag('wrapped_share_affinity', value);
                      await s.save();
                    } catch (error) {
                      if (mounted) setState(() => s.wrappedShareAffinity = old);
                    }
                  },
                ),
                SwitchListTile(
                  activeColor: const Color(0xfffc3c44),
                  title: Text(t('Mostrar región en Wrapped', 'Show region in Wrapped'), style: const TextStyle(color: Colors.white)),
                  subtitle: Text(t('Solo región aproximada, nunca ubicación exacta. Requiere afinidades activas.', 'Approximate region only, never exact location. Requires affinities on.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  value: s.wrappedShareLocation,
                  onChanged: (value) async {
                    final old = s.wrappedShareLocation;
                    setState(() => s.wrappedShareLocation = value);
                    try {
                      await s.setFlag('wrapped_share_location', value);
                      await s.save();
                    } catch (_) {
                      if (mounted) setState(() => s.wrappedShareLocation = old);
                    }
                  },
                ),

                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Perfil público', 'Public profile'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Controla si tu perfil puede mostrarse públicamente.', 'Controls whether your profile can be viewed publicly.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: s.profilePublic,
                    onChanged: (value) async {
                      final old = s.profilePublic;
                      setState(() => s.profilePublic = value);
                      try { await SupabaseService.updateProfileVisibility(value); await s.setFlag('priv_profile_public', value); }
                      catch (error) { if (mounted) setState(() => s.profilePublic = old); if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error'))); }
                    },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Mostrar actividad musical', 'Show listening activity'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Permite mostrar la canción actual en tu perfil.', 'Allows your current track to appear on your profile.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _showListening, onChanged: _setListeningVisibility,
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Historial local', 'Local listening history'), style: const TextStyle(color: Colors.white)),
                    value: s.historyLocal, onChanged: (value) => s.setFlag('priv_history_local', value),
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Historial de búsqueda', 'Search history'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Se guarda únicamente en este dispositivo.', 'Saved only on this device.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: s.searchHistory,
                    onChanged: (value) async {
                      setState(() => s.searchHistory = value);
                      await s.setFlag('ui_search_history', value);
                      await s.save();
                      if (!value) await SearchHistory.instance.clear();
                    },
                  ),
                ])),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: ListTile(leading: const Icon(Icons.map_outlined, color: Color(0xff7fc4c9)), title: Text(t('Mapa privado', 'Private map'), style: const TextStyle(color: Colors.white)), subtitle: Text(t('Controla la ubicación y qué datos de actividad compartes.', 'Control location and which activity data you share.'), style: const TextStyle(color: Colors.white54, fontSize: 12)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrivateFriendsMapScreen())))),
              ],
              if (widget.category == 'personalization') ...[
                _section(t('Personalización del perfil', 'Profile personalization')),
                _editorCard(icon: Icons.person_rounded, color: const Color(0xfffc3c44), title: t('Editar perfil', 'Edit profile'), subtitle: t('Avatar, banner, biografía y apariencia básica.', 'Avatar, banner, biography and basic appearance.'), where: t('Editor Flutter existente', 'Existing Flutter editor'), onTap: () => Navigator.pushNamed(context, '/profile_edit')),
                _incompleteNote(t('El perfil nativo de Nali ya contiene mangas favoritos, GIF, emblemas, pronombres, enlaces y nameplates. Su migración a la única interfaz Flutter sigue pendiente.', 'Nali native profile already contains favorite manga, GIFs, badges, pronouns, links and nameplates. Porting them into the single Flutter UI remains pending.')),
              ],
              if (widget.category == 'lyrics') ...[
                _section(t('Catálogo musical', 'Music catalog')),
                const SettingsProvidersSection(),
                const SizedBox(height: 20),
                _section(t('Proveedores de letras', 'Lyrics providers')),
                _incompleteNote(t('Los proveedores de letras personalizados se consultan primero por prioridad y después Nali usa LRCLIB como alternativa. Las claves y headers se guardan en almacenamiento seguro del dispositivo.', 'Custom lyrics providers are queried by priority first, then Nali falls back to LRCLIB. API keys and headers are stored in the device secure storage.')),
                const SizedBox(height: 12),
                _section(t('Proveedores externos (plugins)', 'External providers (plugins)')),
                LiquidGlass(
                  borderRadius: BorderRadius.circular(14),
                  child: ListTile(
                    leading: const Icon(Icons.podcasts_rounded, color: Color(0xfffc3c44)),
                    title: Text(t('Proveedores de plugins', 'Plugin providers'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(
                      t('Streaming o letras añadidos por plugins instalados.', 'Streaming or lyrics added by installed plugins.'),
                      style: TextStyle(color: Colors.white.withOpacity(0.48), fontSize: 12),
                    ),
                    trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExternalProvidersScreen())),
                  ),
                ),
              ],

              if (widget.category == 'social') ...[
                _section(t('Funciones sociales', 'Social features')),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: ListTile(leading: const Icon(Icons.people_alt_rounded, color: Color(0xffe8a0c0)), title: Text(t('Amigos, chats e historias', 'Friends, chats and stories'), style: const TextStyle(color: Colors.white)), subtitle: Text(t('Solicitudes, conversaciones e historias con las políticas de privacidad de tu cuenta.', 'Requests, conversations and stories protected by your account privacy policies.'), style: const TextStyle(color: Colors.white54, fontSize: 12)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SocialHubScreen())))),
                const SizedBox(height: 10),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: ListTile(leading: const Icon(Icons.headphones_rounded, color: Color(0xfffc3c44)), title: Text(t('Escuchar juntos', 'Listen together'), style: const TextStyle(color: Colors.white)), subtitle: Text(t('Salas de escucha compartida.', 'Shared listening rooms.'), style: const TextStyle(color: Colors.white54, fontSize: 12)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ListenTogetherScreen())))),
                _incompleteNote(t('El mapa de amigos con ubicación en vivo requiere consentimiento explícito y no se activa automáticamente. Esta pantalla social ya utiliza amistades, conversaciones, mensajes e historias existentes.', 'The friends map with live location requires explicit consent and is never enabled automatically. This social screen uses the existing friendships, conversations, messages and stories tables.')),
              ],
              if (widget.category == 'notifications') ...[
              _section(t('Notificaciones', 'Notifications')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Sonido de notificación', 'Notification sound'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.notificationSoundEnabled,
                      onChanged: (v) async {
                        s.notificationSoundEnabled = v;
                        await s.save();
                      },
                    ),
                    ...['none', 'message', 'joyous', 'bubble', 'twinkle', 'marimba', 'chime'].map((id) {
                      final labels = NotificationService.soundLabels[id] ?? {'es': id, 'en': id};
                      final label = s.locale == 'en' ? labels['en']! : labels['es']!;
                      return RadioListTile<String>(
                        value: id,
                        groupValue: s.notificationSound,
                        activeColor: const Color(0xfffc3c44),
                        title: Text(label, style: const TextStyle(color: Colors.white)),
                        secondary: id == 'none'
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.play_arrow, color: Colors.white54),
                                onPressed: () => NotificationService.instance.previewSound(id),
                              ),
                        onChanged: (v) async {
                          if (v == null) return;
                          s.notificationSound = v;
                          await s.save();
                          if (v != 'none') {
                            await NotificationService.instance.previewSound(v);
                          }
                        },
                      );
                    }),
                  ],
                ),
              ),

              ],
              if (widget.category == 'lyra') ...[
                _section(t('Lyra Dynamic · Experimental', 'Lyra Dynamic · Experimental')),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: const Text('Activar Lyra Dynamic', style: TextStyle(color: Colors.white)),
                    subtitle: Text(t('Controles flotantes conectados al reproductor BitChord.', 'Floating controls connected to the BitChord player.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _lyraEnabled,
                    onChanged: _lyraLoading ? null : _setLyraEnabled,
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Mantener siempre visible', 'Keep always visible'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Muestra Lyra en espera aunque no haya música. No activa el micrófono.', 'Shows Lyra idle without music. Does not activate the microphone.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _lyraAlwaysVisible,
                    onChanged: (v) { setState(() => _lyraAlwaysVisible = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Ocultar en modo horizontal', 'Hide in landscape'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Oculta Lyra cuando gires el teléfono. Puedes desactivarlo para mantenerla visible.', 'Hide Lyra when the phone rotates. Turn this off to keep it visible.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _lyraHideLandscape,
                    onChanged: (v) { setState(() => _lyraHideLandscape = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Mostrar tiempo restante', 'Show remaining time'), style: const TextStyle(color: Colors.white)),
                    value: _lyraShowRemaining,
                    onChanged: (v) { setState(() => _lyraShowRemaining = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Live Lyrics compacto', 'Compact Live Lyrics'), style: const TextStyle(color: Colors.white)),
                    subtitle: Text(t('Muestra la línea sincronizada cuando el tema contiene letras. Desactivado inicialmente.', 'Shows the synchronized line when lyrics are available. Off by default.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _lyraLiveLyrics,
                    onChanged: (v) { setState(() => _lyraLiveLyrics = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: const Text('Visualizador musical real', style: TextStyle(color: Colors.white)),
                    subtitle: Text(t('Requiere el permiso de audio que se concede al iniciar Lyra Assistant. Analiza BitChord, no graba el micrófono.', 'Requires the audio permission granted when starting Lyra Assistant. Analyzes BitChord, does not record the microphone.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    value: _lyraVisualizer,
                    onChanged: _setLyraVisualizer,
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Respuesta háptica', 'Haptic feedback'), style: const TextStyle(color: Colors.white)),
                    value: _lyraHaptics,
                    onChanged: (v) { setState(() => _lyraHaptics = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: const Text('Liquid Glass avanzado', style: TextStyle(color: Colors.white)),
                    value: _lyraGlass,
                    onChanged: (v) { setState(() => _lyraGlass = v); _updateLyraOptions(); },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xfffc3c44),
                    title: Text(t('Dispersión cromática', 'Chromatic dispersion'), style: const TextStyle(color: Colors.white)),
                    value: _lyraChromatic,
                    onChanged: (v) { setState(() => _lyraChromatic = v); _updateLyraOptions(); },
                  ),
                ])),
                const SizedBox(height: 12),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t('Dimensiones y posición', 'Size and position'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(t('Ancho · ${_lyraWidthDp.round()} dp', 'Width · ${_lyraWidthDp.round()} dp'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    Slider(value: _lyraWidthDp.clamp(56.0, lyraDimensionMax).toDouble(), min: 56, max: lyraDimensionMax, divisions: 40, activeColor: const Color(0xfffc3c44), onChanged: (v) { setState(() => _lyraWidthDp = v); _scheduleLyraOptionsUpdate(); }),
                    Text(t('Altura · ${_lyraHeightDp.round()} dp', 'Height · ${_lyraHeightDp.round()} dp'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    Slider(value: _lyraHeightDp.clamp(28.0, lyraDimensionMax).toDouble(), min: 28, max: lyraDimensionMax, divisions: 40, activeColor: const Color(0xfffc3c44), onChanged: (v) { setState(() => _lyraHeightDp = v); _scheduleLyraOptionsUpdate(); }),
                    Text(t('Forma', 'Shape'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(
                      value: _lyraCornerStyle,
                      dropdownColor: const Color(0xff202027),
                      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: [DropdownMenuItem(value: 'pill', child: Text(t('Píldora', 'Pill'))), DropdownMenuItem(value: 'rounded', child: Text(t('Redondeada', 'Rounded'))), DropdownMenuItem(value: 'soft', child: Text(t('Suave', 'Soft'))), DropdownMenuItem(value: 'squircle', child: Text('Squircle'))],
                      onChanged: (v) { if (v != null) { setState(() => _lyraCornerStyle = v); _updateLyraOptions(); } },
                    ),
                    const SizedBox(height: 10),
                    Text(t('Perfil de animación', 'Animation profile'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(
                      value: _lyraSpringProfile,
                      dropdownColor: const Color(0xff202027),
                      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: [
                        DropdownMenuItem(value: 'expressive', child: Text('Expressive')),
                        DropdownMenuItem(value: 'fluid', child: Text(t('Fluido', 'Fluid'))),
                        DropdownMenuItem(value: 'cinematic', child: Text('Cinematic')),
                        DropdownMenuItem(value: 'silk', child: Text(t('Seda', 'Silk'))),
                        DropdownMenuItem(value: 'pulse', child: Text('Pulse')),
                        DropdownMenuItem(value: 'soft', child: Text(t('Suave', 'Soft'))),
                        DropdownMenuItem(value: 'bouncy', child: Text(t('Elástico', 'Bouncy'))),
                      ],
                      onChanged: (v) { if (v != null) { setState(() => _lyraSpringProfile = v); _updateLyraOptions(); } },
                    ),
                    const SizedBox(height: 10),
                    Text(t('Posición horizontal · ${_lyraOffsetXDp.round()} dp', 'Horizontal position · ${_lyraOffsetXDp.round()} dp'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    Slider(value: _lyraOffsetXDp, min: -120, max: 120, divisions: 24, activeColor: const Color(0xfffc3c44), onChanged: (v) { setState(() => _lyraOffsetXDp = v); _scheduleLyraOptionsUpdate(); }),
                    Text(t('Desplazamiento vertical · ${_lyraOffsetYDp.round()} dp', 'Vertical offset · ${_lyraOffsetYDp.round()} dp'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    Slider(value: _lyraOffsetYDp.clamp(0, 96), min: 0, max: 96, divisions: 24, activeColor: const Color(0xfffc3c44), onChanged: (v) { setState(() => _lyraOffsetYDp = v); _scheduleLyraOptionsUpdate(); }),
                  ]),
                )),
                const SizedBox(height: 12),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t('Personalización de Lyra', 'Lyra customization'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    Text(t('Fondo de la isla', 'Island background'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(value: _lyraBackgroundPreset, dropdownColor: const Color(0xff202027), decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: [DropdownMenuItem(value: 'midnight', child: Text(t('Negro · Midnight', 'Black · Midnight'))), DropdownMenuItem(value: 'aurora', child: Text('Aurora')), DropdownMenuItem(value: 'rose', child: Text(t('Rosa oscuro', 'Dark rose'))), DropdownMenuItem(value: 'violet', child: Text(t('Violeta', 'Violet')))],
                      onChanged: (v) { if (v != null) { setState(() => _lyraBackgroundPreset = v); _updateLyraOptions(); } }),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: _pickLyraBackground, icon: const Icon(Icons.image_outlined), label: Text(t('Elegir fondo personalizado', 'Choose custom background'))),
                    if (_lyraCustomBackgroundPath != null) Text(t('Fondo personalizado aplicado', 'Custom background applied'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    const SizedBox(height: 12),
                    Text(t('Animación del visualizador', 'Visualizer animation'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(value: _lyraAnimationStyle, dropdownColor: const Color(0xff202027), decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: [DropdownMenuItem(value: 'spectrum', child: Text(t('Espectro', 'Spectrum'))), DropdownMenuItem(value: 'wave', child: Text(t('Ondas', 'Waves'))), DropdownMenuItem(value: 'pulse', child: Text(t('Pulso', 'Pulse'))), DropdownMenuItem(value: 'dots', child: Text(t('Partículas', 'Particles'))), DropdownMenuItem(value: 'mirror', child: Text(t('Espejo', 'Mirror'))), DropdownMenuItem(value: 'ribbon', child: Text(t('Cinta', 'Ribbon'))), DropdownMenuItem(value: 'orbit', child: Text(t('Órbita', 'Orbit'))), DropdownMenuItem(value: 'aurora', child: Text('Aurora')), DropdownMenuItem(value: 'spark', child: Text(t('Chispas', 'Sparks')))],
                      onChanged: (v) { if (v != null) { setState(() => _lyraAnimationStyle = v); _updateLyraOptions(); } }),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: _pickLyraAnimationPreset, icon: const Icon(Icons.file_upload_outlined), label: Text(t('Importar preset de animación (.json)', 'Import animation preset (.json)'))),
                    if (_lyraAnimationPresetPath != null) Text(t('Preset personalizado aplicado', 'Custom preset applied'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(t('Respuesta por voz · Fish Audio', 'Voice replies · Fish Audio'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(t('Lyra leerá sus respuestas en voz alta. BitChord seguirá siendo el reproductor de música.', 'Lyra will speak its replies. BitChord remains the music player.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      value: _lyraVoiceOutput,
                      onChanged: (v) { setState(() => _lyraVoiceOutput = v); _updateLyraOptions(); },
                    ),
                    Text(t('Voz de Lyra', 'Lyra voice'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(
                      value: _lyraVoiceId,
                      dropdownColor: const Color(0xff202027),
                      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 'd4efcc49bf3b4e4da060b23f6d9e5a83', child: Text('Siri')),
                        DropdownMenuItem(value: '0941b46c8e654b4e8f2d67e2cad9e17b', child: Text('Hatsune Miku')),
                        DropdownMenuItem(value: '0118a35dcb604837abe7961a43e13ba8', child: Text('Teto')),
                        DropdownMenuItem(value: '7a99b10146774a3093447380613ac87f', child: Text('Iruma')),
                        DropdownMenuItem(value: 'd140545476384b3e9385f700bc797ce5', child: Text('Raphtalia')),
                        DropdownMenuItem(value: '9cc3fd9eaf7b4523a46183e2a165aaf4', child: Text('Hoshino')),
                      ],
                      onChanged: (v) { if (v != null) { setState(() => _lyraVoiceId = v); _updateLyraOptions(); } },
                    ),
                    const SizedBox(height: 12),
                    Text(t('Personalidad', 'Personality'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    DropdownButtonFormField<String>(value: _lyraPersonality, dropdownColor: const Color(0xff202027), decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      items: [DropdownMenuItem(value: 'default', child: Text(t('Lyra · Sarcástica y divertida', 'Lyra · Witty and playful'))), DropdownMenuItem(value: 'gentle', child: Text(t('Dulce y tranquila', 'Gentle and calm'))), DropdownMenuItem(value: 'tsundere', child: Text('Tsundere')), DropdownMenuItem(value: 'dandere', child: Text('Dandere')), DropdownMenuItem(value: 'genz', child: Text('Gen Z'))],
                      onChanged: (v) { if (v != null) { setState(() => _lyraPersonality = v); _updateLyraOptions(); } }),
                    const SizedBox(height: 12),
                    Text(t('Instrucciones de personalidad propia', 'Custom personality instructions'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    TextField(controller: _lyraCustomPersonalityController, maxLines: 3, maxLength: 500, style: const TextStyle(color: Colors.white, fontSize: 13), decoration: InputDecoration(hintText: t('Ej. Sé curiosa, usa humor seco y respuestas breves…', 'E.g. Be curious, use dry humor and concise replies…'), hintStyle: const TextStyle(color: Colors.white38), border: const OutlineInputBorder()), onSubmitted: (_) => _updateLyraOptions(), onEditingComplete: _updateLyraOptions),
                    const SizedBox(height: 12),
                    Text(t('Gesto de toque simple', 'Single tap gesture'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    _lyraGestureDropdown(_lyraSingleGesture, (v) { setState(() => _lyraSingleGesture = v); _updateLyraOptions(); }),
                    Text(t('Gesto de doble toque', 'Double tap gesture'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    _lyraGestureDropdown(_lyraDoubleGesture, (v) { setState(() => _lyraDoubleGesture = v); _updateLyraOptions(); }),
                    Text(t('Mantener presionado', 'Long press gesture'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    _lyraGestureDropdown(_lyraHoldGesture, (v) { setState(() => _lyraHoldGesture = v); _updateLyraOptions(); }),
                    const SizedBox(height: 8),
                    Text(t('La biblioteca de animaciones y los fondos propios se ampliarán en la siguiente iteración. Estos perfiles ya se guardan en el dispositivo.', 'The animation library and custom image backgrounds will expand in the next iteration. These presets are stored on device.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  ]),
                )),
                const SizedBox(height: 12),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t('Disparadores del asistente', 'Assistant triggers'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(t('Así se abre Lyra sin tocar la isla. Es el mismo mecanismo que usan Gemini y ChatGPT.', 'This is how Lyra opens without touching the island. Same mechanism Gemini and ChatGPT use.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(_lyraAssistantRole ? Icons.check_circle_outline : Icons.assistant_outlined, color: _lyraAssistantRole ? Colors.greenAccent : Colors.white70),
                      title: Text(t('Ser el asistente del sistema', 'Be the system assistant'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(_lyraAssistantRole
                          ? t('Activo · mantén pulsado el botón de encendido o usa el gesto de navegación.', 'Active · long-press power or use the navigation gesture.')
                          : t('Permite que el gesto de asistente del teléfono abra Lyra.', 'Lets the phone assistant gesture open Lyra.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      trailing: TextButton(
                        onPressed: _lyraAssistantRole ? null : () async {
                          await LyraDynamicService.instance.requestAssistantRole();
                          final held = await LyraDynamicService.instance.hasAssistantRole().catchError((_) => false);
                          if (mounted) setState(() => _lyraAssistantRole = held);
                        },
                        child: Text(_lyraAssistantRole ? t('Listo', 'Done') : t('Activar', 'Enable')),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(t('Botón de encendido (mantener)', 'Power button (long-press)'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(_lyraAccessibility
                          ? t('Servicio de accesibilidad conectado.', 'Accessibility service connected.')
                          : t('Requiere el servicio de accesibilidad de Nali.', 'Requires the Nali accessibility service.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      value: _lyraPowerButton,
                      onChanged: (v) async {
                        setState(() => _lyraPowerButton = v);
                        await _updateLyraOptions();
                        if (v && !_lyraAccessibility) {
                          await LyraDynamicService.instance.openAccessibilitySettings();
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(t('Gesto de navegación del sistema', 'System navigation gesture'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(t('Elige Lyra como asistente en los ajustes de navegación.', 'Pick Lyra as the assistant in navigation settings.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      value: _lyraNavGesture,
                      onChanged: (v) async {
                        setState(() => _lyraNavGesture = v);
                        await _updateLyraOptions();
                        if (v && !_lyraAssistantRole) {
                          await LyraDynamicService.instance.requestAssistantRole();
                        }
                      },
                    ),
                    const Divider(height: 20, color: Colors.white12),
                    Text(t('Color de acento', 'Accent colour'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 8, children: [
                      for (final entry in const <String, Color>{
                        '': Color(0xff7c5cff),
                        '#FF6FA5': Color(0xffff6fa5),
                        '#7C5CFF': Color(0xff7c5cff),
                        '#4CD7F6': Color(0xff4cd7f6),
                        '#5BE49B': Color(0xff5be49b),
                        '#FFB547': Color(0xffffb547),
                      }.entries)
                        GestureDetector(
                          onTap: () {
                            setState(() => _lyraAccentColor = entry.key);
                            _updateLyraOptions();
                          },
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: entry.value,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _lyraAccentColor == entry.key ? Colors.white : Colors.white24,
                                width: _lyraAccentColor == entry.key ? 2.5 : 1,
                              ),
                            ),
                            child: entry.key.isEmpty
                                ? const Icon(Icons.auto_awesome, size: 14, color: Colors.white)
                                : null,
                          ),
                        ),
                    ]),
                    const SizedBox(height: 10),
                    Text(t('Intensidad del cristal · ${(_lyraGlassIntensity * 100).round()}%', 'Glass intensity · ${(_lyraGlassIntensity * 100).round()}%'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    Slider(
                      value: _lyraGlassIntensity,
                      min: 0.15,
                      max: 1.0,
                      divisions: 17,
                      activeColor: const Color(0xfffc3c44),
                      onChanged: (v) { setState(() => _lyraGlassIntensity = v); _scheduleLyraOptionsUpdate(); },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(t('Reducir movimiento', 'Reduce motion'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(t('Sustituye los resortes por transiciones cortas y lineales.', 'Replaces springs with short, linear transitions.'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      value: _lyraReduceMotion,
                      onChanged: (v) { setState(() => _lyraReduceMotion = v); _updateLyraOptions(); },
                    ),
                  ]),
                )),
                const SizedBox(height: 12),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined, color: Colors.white70),
                    title: Text(t('Notificaciones y respuestas rápidas', 'Notifications and quick replies'), style: const TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: Text(t('Permite a Lyra mostrar mensajes y responder usando las acciones que ofrece cada aplicación.', 'Allow Lyra to show messages and reply using actions provided by each app.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: TextButton(onPressed: LyraDynamicService.instance.openNotificationAccessSettings, child: Text(t('Conceder', 'Grant'))),
                  ),
                ])),
                const SizedBox(height: 12),
                LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                  ListTile(
                    leading: Icon(_lyraOverlayPermission ? Icons.check_circle_outline : Icons.open_in_new, color: _lyraOverlayPermission ? Colors.greenAccent : Colors.orangeAccent),
                    title: Text(t('Permiso para mostrarse sobre otras apps', 'Display over other apps permission'), style: const TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: Text(_lyraOverlayPermission ? t('Concedido por Android', 'Granted by Android') : t('Android debe autorizarlo explícitamente.', 'Android must explicitly authorize it.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: TextButton(onPressed: _refreshLyraPermission, child: Text(_lyraOverlayPermission ? t('Verificar', 'Check') : t('Conceder', 'Grant'))),
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  ListTile(
                    leading: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white70),
                    title: Text(t('Abrir reproductor flotante', 'Open floating player'), style: const TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: Text(t('Ventana independiente y arrastrable con controles de BitChord.', 'Independent draggable window with BitChord controls.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    trailing: const Icon(Icons.open_in_new_rounded, color: Colors.white54),
                    onTap: () async {
                      try {
                        final opened = await LyraDynamicService.instance.showFloatingPlayer();
                        if (mounted && !opened && !_lyraOverlayPermission) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Concede el permiso de superposición y vuelve a intentarlo.', 'Grant overlay permission and try again.'))));
                        }
                      } catch (e) {
                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('No se pudo abrir el reproductor flotante: $e', 'Could not open floating player: $e'))));
                      }
                    },
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  ListTile(
                    leading: const Icon(Icons.mic_none_rounded, color: Colors.white70),
                    title: Text(t('Micrófono para Lyra Assistant', 'Lyra Assistant microphone'), style: const TextStyle(color: Colors.white, fontSize: 14)),
                    subtitle: Text(t('Se solicitará al iniciar un reconocimiento. Nunca escucha en segundo plano.', 'Requested only when recognition starts. Never listens in the background.'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  ),
                ])),
                const SizedBox(height: 12),
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: _openLyraRecognition,
                  icon: const Icon(Icons.mic_rounded),
                  label: Text(t('Probar Lyra Assistant', 'Try Lyra Assistant')),
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xfffc3c44), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                )),
                if (_lyraHistory.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _section(t('Reconocimientos recientes', 'Recent recognitions')),
                  LiquidGlass(borderRadius: BorderRadius.circular(14), child: Column(children: [
                    for (final item in _lyraHistory) ListTile(
                      dense: true,
                      leading: item['cover'] != null && item['cover'].toString().startsWith('http')
                          ? ClipRRect(borderRadius: BorderRadius.circular(7), child: Image.network(item['cover'].toString(), width: 38, height: 38, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.music_note, color: Colors.white54)))
                          : const Icon(Icons.music_note, color: Colors.white54),
                      title: Text((item['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text((item['artist'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    ),
                  ])),
                ],
                const SizedBox(height: 10),
                _incompleteNote(t('La isla flotante usa Kotlin/Android y BitChord. Flutter controla esta configuración y el reconocimiento; ACRCloud identifica la canción y Nali solo inicia una fuente completa que supere la comprobación de coincidencia.', 'The floating island uses Kotlin/Android and BitChord. Flutter controls these settings and recognition; ACRCloud identifies the song and Nali only starts a full source that passes match validation.')),
              ],
              if (widget.category == 'advanced') ...[
              // ── BETA ─────────────────────────────────────────
              _section(t('Beta / experimental', 'Beta / experimental')),
              LiquidGlass(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  children: [
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Nav colapsa al scroll', 'Collapse nav on scroll'),
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        t('Home+Library cortos y Search se separa',
                            'Short Home+Library, Search peels off'),
                        style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                      ),
                      value: s.flag('beta_nav_collapse', def: true),
                      onChanged: (v) => s.setFlag('beta_nav_collapse', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Dismiss con blur', 'Blur dismiss'),
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        t('Al bajar el full player se ve el home',
                            'Pulling down full player reveals home'),
                        style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                      ),
                      value: s.flag('beta_player_blur', def: true),
                      onChanged: (v) => s.setFlag('beta_player_blur', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Funciones sociales', 'Social features'), style: const TextStyle(color: Colors.white)),
                      subtitle: Text(t('Activa chats, historias, perfiles sociales y solicitudes de amistad.', 'Enable chats, stories, social profiles and friend requests.'), style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
                      value: s.flag('beta_social'),
                      onChanged: (v) => s.setFlag('beta_social', v),
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xfffc3c44),
                      title: Text(t('Etiquetas del nav', 'Nav labels'),
                          style: const TextStyle(color: Colors.white)),
                      value: s.flag('nav_labels', def: true),
                      onChanged: (v) => s.setFlag('nav_labels', v),
                    ),
                  ],
                ),
              ),
              _incompleteNote(t('La eliminación de cuenta no se activa hasta disponer de una Edge Function protegida que valide el JWT, borre Auth y gestione datos asociados. No se ejecuta ninguna eliminación desde el cliente.', 'Account deletion remains disabled until a protected Edge Function validates the JWT, deletes Auth and handles associated data. No deletion is run from the client.')),

              ],
              const SizedBox(height: 24),
              Center(
                child: Text('nali · 1.0.0',
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.25), fontSize: 12)),
              ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickHomeBackground() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 75);
      if (picked == null) return;
      if (kIsWeb) {
        final bytes = await picked.readAsBytes();
        // Prefer JPEG-ish data URL; keep under prefs size
        final b64 = base64Encode(bytes);
        final mime = (picked.mimeType ?? 'image/jpeg');
        final dataUrl = 'data:$mime;base64,$b64';
        await SettingsService.instance.setHomeBackgroundDataUrl(dataUrl);
        await SettingsService.instance.setHomeBackgroundPath(null);
      } else {
        final directory = await getApplicationDocumentsDirectory();
        final extension = picked.path.split('.').last.toLowerCase();
        final safeExtension = const {'jpg', 'jpeg', 'png', 'webp'}.contains(extension) ? extension : 'jpg';
        final destination = File('${directory.path}/nali_home_background.$safeExtension');
        await File(picked.path).copy(destination.path);
        await SettingsService.instance.setHomeBackgroundPath(destination.path);
        await SettingsService.instance.setHomeBackgroundDataUrl(null);
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Fondo de Home actualizado.', 'Home background updated.'))));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _clearHomeBackground() async {
    final oldPath = SettingsService.instance.homeBackgroundPath;
    await SettingsService.instance.setHomeBackgroundPath(null);
    await SettingsService.instance.setHomeBackgroundDataUrl(null);
    if (oldPath != null) {
      try {
        final directory = await getApplicationDocumentsDirectory();
        if (oldPath.startsWith('${directory.path}/nali_home_background.')) {
          final oldFile = File(oldPath);
          if (await oldFile.exists()) await oldFile.delete();
        }
      } catch (_) {}
    }
  }

  Widget _canvasSwitch(String key, String title, bool value) => SwitchListTile(
    activeColor: const Color(0xfffc3c44),
    title: Text(title, style: const TextStyle(color: Colors.white)),
    value: value,
    onChanged: (enabled) async {
      final old = value;
      setState(() {
        switch (key) {
          case 'appleMusic': _appleCanvas = enabled; break;
          case 'spotify': _spotifyCanvas = enabled; break;
          case 'external': _externalCanvas = enabled; break;
          case 'repeat': _canvasRepeat = enabled; break;
          case 'animatedCovers': _animatedCovers = enabled; break;
        }
      });
      try {
        await NativePreferencesBridge.instance.setCanvasSetting(key, enabled);
        await CanvasService.instance.set(key, enabled);
      }
      catch (error) {
        if (mounted) setState(() {
          switch (key) {
            case 'appleMusic': _appleCanvas = old; break;
            case 'spotify': _spotifyCanvas = old; break;
            case 'external': _externalCanvas = old; break;
            case 'repeat': _canvasRepeat = old; break;
            case 'animatedCovers': _animatedCovers = old; break;
          }
        });
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    },
  );

  String _categoryTitle(String id) => switch (id) {
    'account' => t('Cuenta', 'Account'), 'appearance' => t('Apariencia', 'Appearance'),
    'privacy' => t('Privacidad', 'Privacy'), 'personalization' => t('Personalización', 'Personalization'),
    'playback' => t('Reproducción', 'Playback'), 'lyrics' => t('Letras', 'Lyrics'),
    'library' => t('Biblioteca', 'Library'), 'notifications' => t('Notificaciones', 'Notifications'),
    'social' => t('Social', 'Social'), 'dj' => t('Radio', 'Radio'), 'canvas' => t('Canvas', 'Canvas'), 'extensions' => t('Extensiones', 'Extensions'), 'advanced' => t('Ajustes avanzados', 'Advanced settings'), 'lyra' => 'Lyra Dynamic',
    _ => t('Ajustes', 'Settings'),
  };

  Widget _buildCategoryDashboard(SettingsService s) {
    final items = <(String, IconData, String, Color)>[
      ('account', Icons.manage_accounts_outlined, t('Sesión, correo y seguridad', 'Session, email and security'), const Color(0xff8da7ff)),
      ('appearance', Icons.palette_outlined, t('Idioma, efectos y tipografía', 'Language, effects and typography'), const Color(0xffd6a0ff)),
      ('privacy', Icons.shield_outlined, t('Visibilidad y actividad compartida', 'Visibility and shared activity'), const Color(0xff6ed6b1)),
      ('personalization', Icons.person_pin_circle_outlined, t('Perfil y presentación', 'Profile and presentation'), const Color(0xffffa477)),
      ('playback', Icons.graphic_eq_rounded, t('Crossfade y karaoke', 'Crossfade and karaoke'), const Color(0xfffc3c44)),
      ('lyrics', Icons.lyrics_outlined, t('Letras y proveedores', 'Lyrics and providers'), const Color(0xff7fc9ee)),
      ('library', Icons.library_music_outlined, t('Caché, importación y playlists', 'Cache, imports and playlists'), const Color(0xffa7c77a)),
      ('notifications', Icons.notifications_none_rounded, t('Sonidos y alertas', 'Sounds and alerts'), const Color(0xffffca70)),
      ('social', Icons.people_outline_rounded, t('Escucha compartida y comunidad', 'Shared listening and community'), const Color(0xff7fc4c9)),
      ('dj', Icons.podcasts_rounded, t('Radio de voz', 'Voice radio'), const Color(0xfffc3c44)),
      ('canvas', Icons.movie_outlined, t('Apple Music, Spotify y portadas animadas', 'Apple Music, Spotify and animated covers'), const Color(0xffb0a0ff)),
      ('extensions', Icons.extension_rounded, t('Tienda, plugins y seguridad', 'Store, plugins and security'), const Color(0xfffc3c44)),
      ('advanced', Icons.tune_rounded, t('Funciones beta y herramientas', 'Beta features and tools'), const Color(0xffb0a0ff)),
      ('lyra', Icons.graphic_eq_rounded, t('Dynamic Island y reconocimiento musical', 'Dynamic Island and music recognition'), const Color(0xfffc3c44)),
    ];
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(t('Ajustes', 'Settings')),
        foregroundColor: Colors.white,
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        forceMaterialTransparency: true,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          const CustomAppBackground(scrimOpacity: 0.42),
          ListView(padding: EdgeInsets.fromLTRB(16, topInset + kToolbarHeight + 8, 16, 36), children: [
        Text(t('Todo en su sitio.', 'Everything in its place.'), style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(t('Cada categoría abre sus propios controles.', 'Each category opens its own controls.'), style: const TextStyle(color: Colors.white54, fontSize: 13)),
        const SizedBox(height: 18),
        for (final item in items.where((item) => item.$1 != 'social' || s.flag('beta_social')))
          TweenAnimationBuilder<double>(
            key: ValueKey(item.$1),
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 300 + items.indexOf(item) * 40),
            curve: Curves.easeOutCubic,
            builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: child)),
            child: _editorCard(
            icon: item.$2,
            color: item.$4,
            title: _categoryTitle(item.$1),
            subtitle: item.$3,
            where: '',
            onTap: () {
              Navigator.of(context).push(
                PageRouteBuilder<void>(
                  transitionDuration: const Duration(milliseconds: 380),
                  reverseTransitionDuration:
                      const Duration(milliseconds: 300),
                  pageBuilder: (_, __, ___) =>
                      SettingsScreen(category: item.$1),
                  transitionsBuilder: (context, anim, secondary, child) {
                    // iOS 27 spring: mass~1, stiffness~380, damping~28
                    final curved = CurvedAnimation(
                      parent: anim,
                      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
                      reverseCurve: const Cubic(0.32, 0.72, 0.0, 1.0),
                    );
                    return FadeTransition(
                      opacity: curved,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.08, 0.0),
                          end: Offset.zero,
                        ).animate(curved),
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.94, end: 1.0)
                              .animate(curved),
                          child: child,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          )),
      ]),
        ],
      ),
    );
  }

  Widget _incompleteNote(String message) => Container(
    margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white.withOpacity(0.035), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white12)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.info_outline_rounded, color: Colors.white54, size: 19), const SizedBox(width: 10), Expanded(child: Text(message, style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.4)))]),
  );

  Future<void> _setListeningVisibility(bool value) async {
    final old = _showListening; setState(() => _showListening = value);
    try { await SupabaseService.updateListeningVisibility(value); }
    catch (error) { if (mounted) setState(() => _showListening = old); if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error'))); }
  }

  Future<void> _confirmAccountDeletion() async {
    final user = SupabaseService.currentUser;
    if (user == null || user.email == null) return;
    final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(t('Eliminar cuenta permanentemente', 'Delete account permanently')),
      content: Text(t('Esta acción no se puede deshacer. Se verificará tu contraseña y el servidor procesará la eliminación. Si la función no está desplegada, no se eliminará nada.', 'This cannot be undone. Your password will be verified and the server will process deletion. If the function is not deployed, nothing will be deleted.')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('Cancelar', 'Cancel'))), TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('Continuar', 'Continue')))],
    ));
    if (confirm != true || !mounted) return;
    final password = TextEditingController();
    final pin = TextEditingController();
    final entered = await showDialog<List<String>>(context: context, builder: (ctx) => AlertDialog(
      title: Text(t('Verificar identidad', 'Verify identity')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: password, obscureText: true, decoration: InputDecoration(labelText: t('Contraseña actual', 'Current password'))),
        if (user.email!.toLowerCase() == SupabaseService.reservedEmail) TextField(controller: pin, obscureText: true, decoration: InputDecoration(labelText: t('PIN de seguridad', 'Security PIN'))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('Cancelar', 'Cancel'))), TextButton(onPressed: () => Navigator.pop(ctx, [password.text, pin.text]), child: Text(t('Verificar', 'Verify')))],
    ));
    password.dispose();
    pin.dispose();
    if (entered == null || entered[0].isEmpty) return;
    try {
      await SupabaseService.signIn(email: user.email!, password: entered[0], pin: entered.length > 1 && entered[1].isNotEmpty ? entered[1] : null);
      await SupabaseService.deleteCurrentAccount();
      await AccountSessionsService.instance.clear();
      if (mounted) Navigator.of(context).pushNamedAndRemoveUntil('/welcome', (_) => false);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo completar la eliminación: $e'))); }
  }


  Future<void> _showPasswordRecovery() async {
    final controller = TextEditingController(text: SupabaseService.currentUser?.email ?? '');
    final email = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xff19191e),
      title: Text(t('Restablecer contraseña', 'Reset password'), style: const TextStyle(color: Colors.white)),
      content: TextField(controller: controller, keyboardType: TextInputType.emailAddress, autofocus: true, style: const TextStyle(color: Colors.white), decoration: InputDecoration(labelText: t('Correo electrónico', 'Email address'), labelStyle: const TextStyle(color: Colors.white60))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('Cancelar', 'Cancel'))), TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(t('Enviar enlace', 'Send link')))],
    ));
    controller.dispose(); if (email == null || email.isEmpty) return;
    try { await SupabaseService.sendPasswordRecovery(email); if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Si la cuenta existe, recibirás un correo con el enlace seguro. No compartas ese enlace.', 'If the account exists, you will receive a secure recovery link. Do not share it.')))); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error'))); }
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xff19191e), title: Text(t('Cerrar sesión', 'Sign out'), style: const TextStyle(color: Colors.white)),
      content: Text(t('¿Quieres cerrar la sesión de esta cuenta en este dispositivo?', 'Do you want to sign out of this account on this device?'), style: const TextStyle(color: Colors.white70)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('Cancelar', 'Cancel'))), TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('Cerrar sesión', 'Sign out'), style: const TextStyle(color: Color(0xffff7777))))],
    ));
    if (confirmed != true) return;
    try { await SupabaseService.signOut(); if (mounted) Navigator.of(context).pushNamedAndRemoveUntil('/welcome', (route) => false); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error'))); }
  }

  void _openPlaylistDefaults() {
    Navigator.pushNamed(context, '/playlist_defaults');
  }

  Widget _editorCard({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String where,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF141418),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: Icon(icon, color: Colors.white70, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15)),
                      const SizedBox(height: 3),
                      Text(subtitle,
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.55),
                              fontSize: 12,
                              height: 1.3)),
                      const SizedBox(height: 4),
                      Text(where,
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.35),
                              fontSize: 11,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_ios_rounded,
                    size: 16, color: Colors.white.withOpacity(0.35)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Text(title,
          style: TextStyle(
            color: Colors.white.withOpacity(0.5),
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          )),
    );
  }
}


class _DjSettingsPanel extends StatefulWidget {
  const _DjSettingsPanel();
  @override
  State<_DjSettingsPanel> createState() => _DjSettingsPanelState();
}

class _DjSettingsPanelState extends State<_DjSettingsPanel> {
  bool _ready = false;
  bool _enabled = false;
  String _active = 'nugget_dj';
  String _placement = 'none';
  List<String> _djs = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = DjService.instance;
    await d.init();
    if (!mounted) return;
    setState(() {
      _enabled = d.enabled;
      _active = d.activeId;
      _placement = d.placement;
      _djs = d.availableDjs;
      _ready = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator(color: Color(0xfffc3c44))),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text('Activar voz de radio', style: TextStyle(color: Colors.white)),
          subtitle: const Text('Clips al pausar, saltar, aleatorio…',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
          value: _enabled,
          activeColor: const Color(0xfffc3c44),
          onChanged: (v) async {
            await DjService.instance.setEnabled(v);
            setState(() => _enabled = v);
          },
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('Dónde mostrar Radio',
              style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
        ),
        RadioListTile<String>(
          value: 'none',
          groupValue: _placement,
          activeColor: const Color(0xfffc3c44),
          title: const Text('Solo desde Ajustes', style: TextStyle(color: Colors.white)),
          subtitle: const Text('Abrir con el botón de abajo', style: TextStyle(color: Colors.white54, fontSize: 12)),
          onChanged: (v) async {
            if (v == null) return;
            await DjService.instance.setPlacement(v);
            setState(() => _placement = v);
          },
        ),
        RadioListTile<String>(
          value: 'home',
          groupValue: _placement,
          activeColor: const Color(0xfffc3c44),
          title: const Text('Como tarjeta en Home', style: TextStyle(color: Colors.white)),
          subtitle: const Text('Aparece como una “canción” / atajo', style: TextStyle(color: Colors.white54, fontSize: 12)),
          onChanged: (v) async {
            if (v == null) return;
            await DjService.instance.setPlacement(v);
            setState(() => _placement = v);
          },
        ),
        RadioListTile<String>(
          value: 'nav',
          groupValue: _placement,
          activeColor: const Color(0xfffc3c44),
          title: const Text('En el nav inferior', style: TextStyle(color: Colors.white)),
          subtitle: const Text('Añade Radio en la barra inferior', style: TextStyle(color: Colors.white54, fontSize: 12)),
          onChanged: (v) async {
            if (v == null) return;
            await DjService.instance.setPlacement(v);
            setState(() => _placement = v);
          },
        ),
        if (_djs.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Voice pack', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          ),
          ..._djs.map((id) => RadioListTile<String>(
                value: id,
                groupValue: _active,
                activeColor: const Color(0xfffc3c44),
                title: Text(id.replaceAll('_', ' '),
                    style: const TextStyle(color: Colors.white)),
                onChanged: (v) async {
                  if (v == null) return;
                  await DjService.instance.setActiveDj(v);
                  setState(() => _active = v);
                },
              )),
        ],
      ],
    );
  }
}


class _LyraSettingsAssistantDialog extends StatefulWidget {
  const _LyraSettingsAssistantDialog();
  @override
  State<_LyraSettingsAssistantDialog> createState() => _LyraSettingsAssistantDialogState();
}

class _LyraSettingsAssistantDialogState extends State<_LyraSettingsAssistantDialog> {
  bool busy = false;
  String status = 'Empieza a cantar';
  String? error;
  Map<String, dynamic>? result;
  Future<void> start() async {
    setState(() { busy = true; status = 'Escuchando…'; error = null; result = null; });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final value = await LyraDynamicService.instance.recognizeAndPlay(onStatus: (value) { if (mounted) setState(() => status = value); });
      if (mounted) setState(() { result = value; status = 'Identificada y enviada a BitChord'; });
    } catch (e) { if (mounted) setState(() { error = e.toString().replaceFirst('Bad state: ', ''); status = 'No se encontró una coincidencia'; }); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: const Color(0xff17171c),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    title: const Text('Lyra Assistant', style: TextStyle(color: Colors.white)),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(busy ? Icons.graphic_eq_rounded : Icons.mic_none_rounded, size: 46, color: const Color(0xfffc3c44)),
      const SizedBox(height: 14),
      Text(status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
      if (busy) ...[const SizedBox(height: 14), const LinearProgressIndicator(color: Color(0xfffc3c44))],
      if (result != null) ...[if ((result!['cover'] ?? '').toString().startsWith('http')) Padding(padding: const EdgeInsets.only(top: 10), child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(result!['cover'].toString(), width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()))), Padding(padding: const EdgeInsets.only(top: 10), child: Text('${result!['title']}\n${result!['artist']} · ${result!['provider']}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)))],
      if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12))),
      const SizedBox(height: 10),
      const Text('El micrófono se activa solo después de tocar Empezar y conceder el permiso de Android.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 11)),
    ]),
    actions: [TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Cerrar')), FilledButton.icon(onPressed: busy ? null : start, icon: const Icon(Icons.mic), label: Text(result == null ? 'Empezar' : 'Reintentar'), style: FilledButton.styleFrom(backgroundColor: const Color(0xfffc3c44)))],
  );
}
