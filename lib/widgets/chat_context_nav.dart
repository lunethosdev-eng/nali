import 'dart:async';
import 'package:nali/widgets/weather_fx.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/ai_service.dart';
import 'package:nali/services/chat_weather_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/private_call_service.dart';
import 'package:nali/services/call_capsule_controller.dart';
import 'package:nali/screens/private_call_screen.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/pages/music_player.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/native_cover_transition.dart';
import 'package:nali/utils/nali_motion.dart';
import 'package:nali/widgets/liquid_glass.dart';

/// Contextual adaptation of Nali's existing bottom navigation. It deliberately
/// uses the app's existing player controller and AI router; it owns no player
/// or AI backend instance.
class ChatContextNav extends StatefulWidget {
  final VoidCallback onHome;
  final VoidCallback onMap;
  final bool collapsed;

  const ChatContextNav({super.key, required this.onHome, required this.onMap, this.collapsed = false});

  @override
  State<ChatContextNav> createState() => _ChatContextNavState();
}

class _ChatContextNavState extends State<ChatContextNav> with TickerProviderStateMixin {
  final GlobalKey _nativeCoverKey = GlobalKey(debugLabel: 'nali-context-mini-player-cover');
  Duration get _motionDuration => SettingsService.instance.effectiveReduceAnimations ? Duration.zero : NaliMotion.standardDuration;

  String _panel = 'chats'; // chats | player | weather | clock | lyra
  bool _menuOpen = false;
  bool _playerExpanded = false;
  bool _playerMenuOpen = false;
  bool _weatherLoading = false;
  ChatWeather? _weather;
  String? _weatherError;
  String? _pointerDirection;
  Offset? _pointerStart;
  Offset _drag = Offset.zero;
  Offset _pointerVelocity = Offset.zero;
  Duration? _lastPointerTime;
  late final AnimationController _mapFusionCtrl;
  late final AnimationController _callPulseCtrl;
  Timer? _velocityResetTimer;
  String? _lyricsText;
  String? _lyricsSongKey;
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _lyraInput = TextEditingController();
  final ScrollController _lyraScroll = ScrollController();
  final FocusNode _lyraFocus = FocusNode();
  final List<Map<String, String>> _lyraMessages = [];
  final List<Map<String, dynamic>> _lyraConversations = [];
  String _activeConversationId = '';
  bool _lyraSending = false;

  @override
  void initState() {
    super.initState();
    _mapFusionCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
    _callPulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 760));
    PlayerController.instance.addListener(_onPlayerChanged);
    CallCapsuleController.instance.addListener(_onCallUiChanged);
    PrivateCallService.instance.addListener(_onCallUiChanged);
    SettingsService.instance.addListener(_onSettingsChanged);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _panel == 'clock') setState(() => _now = DateTime.now());
    });
    unawaited(_restoreLyra());
    _onPlayerChanged();
    _onCallUiChanged();
  }

  @override
  void didUpdateWidget(covariant ChatContextNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.collapsed && !oldWidget.collapsed) _menuOpen = false;
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    PlayerController.instance.removeListener(_onPlayerChanged);
    CallCapsuleController.instance.removeListener(_onCallUiChanged);
    PrivateCallService.instance.removeListener(_onCallUiChanged);
    SettingsService.instance.removeListener(_onSettingsChanged);
    _mapFusionCtrl.dispose();
    _callPulseCtrl.dispose();
    _velocityResetTimer?.cancel();
    _cityController.dispose();
    _lyraInput.dispose();
    _lyraScroll.dispose();
    _lyraFocus.dispose();
    super.dispose();
  }

  void _onCallUiChanged() {
    if (CallCapsuleController.instance.hasIncoming) {
      if (!_callPulseCtrl.isAnimating) _callPulseCtrl.repeat(reverse: true);
    } else {
      _callPulseCtrl.stop();
      _callPulseCtrl.value = 0;
    }
    if (mounted) setState(() {});
  }

  Future<void> _acceptCapsuleCall() async {
    final call = CallCapsuleController.instance.incoming;
    if (call == null) return;
    HapticFeedback.mediumImpact();
    try {
      await PrivateCallService.instance.answerIncoming(callId: call.callId);
      CallCapsuleController.instance.setActive(call);
      if (!mounted) return;
      await Navigator.of(context, rootNavigator: true).push(privateCallRoute(
        peerName: call.displayName,
        peerAvatar: call.avatarUrl,
        video: call.video,
      ));
    } catch (e) {
      CallCapsuleController.instance.clearIncoming(call.callId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo responder la llamada: $e')),
      );
    }
  }

  Future<void> _rejectCapsuleCall() async {
    final call = CallCapsuleController.instance.incoming;
    if (call == null) return;
    HapticFeedback.lightImpact();
    try {
      await PrivateCallService.instance.declineIncoming(callId: call.callId);
    } catch (_) {}
    CallCapsuleController.instance.clearIncoming(call.callId);
  }

  Future<void> _openActiveCall() async {
    final call = CallCapsuleController.instance.active;
    if (call == null || PrivateCallService.instance.callId == null) return;
    await Navigator.of(context, rootNavigator: true).push(privateCallRoute(
      peerName: call.displayName,
      peerAvatar: call.avatarUrl,
      video: call.video,
    ));
  }

  Widget _callCapsule({bool compact = false}) {
    final controller = CallCapsuleController.instance;
    final incoming = controller.incoming;
    final active = controller.active;
    if (incoming == null && active == null) return _chatsCapsule();
    final isIncoming = incoming != null;
    final peer = incoming ?? active!;
    final avatar = peer.avatarUrl;
    final avatarWidget = Hero(
      tag: callPeerHeroTag(peer.callId),
      child: CircleAvatar(
        radius: compact ? 16 : 18,
        backgroundColor: const Color(0xff343640),
        backgroundImage: avatar == null || avatar.isEmpty ? null : NetworkImage(avatar),
        child: avatar == null || avatar.isEmpty
            ? Icon(Icons.person_rounded, color: Colors.white70, size: compact ? 18 : 21)
            : null,
      ),
    );
    return AnimatedSwitcher(
      duration: _motionDuration,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey('call-${peer.callId}-${isIncoming ? 'incoming' : 'active'}'),
        child: _glass(
        radius: BorderRadius.circular(30),
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 8, vertical: compact ? 7 : 9),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (!isIncoming)
            GestureDetector(
              onTap: _openActiveCall,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                avatarWidget,
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 68 : 72),
                    child: Text(peer.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                  Text(PrivateCallService.instance.isConnected ? controller.elapsedLabel : 'Conectando…',
                    style: const TextStyle(color: Colors.white70, fontSize: 10)),
                ]),
              ]),
            )
          else ...[
            avatarWidget,
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compact ? 68 : 72),
                child: Text(peer.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
              ),
              Text('@${peer.username}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 10)),
            ]),
          ],
          const SizedBox(width: 9),
          if (isIncoming) ...[
            _callActionButton(Icons.call_end_rounded, const Color(0xffe94357), 'Rechazar', _rejectCapsuleCall),
            const SizedBox(width: 6),
            AnimatedBuilder(
              animation: _callPulseCtrl,
              builder: (_, child) => Transform.scale(
                scale: 1 + _callPulseCtrl.value * .075,
                child: child,
              ),
              child: _callActionButton(peer.video ? Icons.videocam_rounded : Icons.call_rounded,
                const Color(0xff25b86a), 'Aceptar', _acceptCapsuleCall),
            ),
          ] else
            _callActionButton(Icons.call_end_rounded, const Color(0xffe94357), 'Finalizar llamada', () async {
              await PrivateCallService.instance.endCall();
            }),
        ]),
      )),
    );
  }

  Widget _callActionButton(IconData icon, Color color, String label, VoidCallback onTap) =>
      Semantics(button: true, label: label, child: Material(
        color: color,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 32, height: 32, child: Icon(icon, color: Colors.white, size: 17)),
        ),
      ));

  void _onSettingsChanged() {
    final song = PlayerController.instance.current;
    if (SettingsService.instance.miniPlayerShowLyrics && song != null && _lyricsText == null) {
      final key = (song['id'] ?? song['title'] ?? '').toString();
      if (key.isNotEmpty) unawaited(_loadContextLyrics(song, key));
    }
    if (mounted) setState(() {});
  }

  void _onPlayerChanged() {
    final song = PlayerController.instance.current;
    final key = (song?['id'] ?? song?['title'] ?? '').toString();
    if (song != null && key.isNotEmpty && key != _lyricsSongKey) {
      unawaited(_loadContextLyrics(song, key));
    }
  }

  Future<void> _loadContextLyrics(Map<String, dynamic> song, String key) async {
    _lyricsSongKey = key;
    if (mounted) setState(() => _lyricsText = null);
    if (!SettingsService.instance.miniPlayerShowLyrics) return;
    final durationValue = song['duration_seconds'] ?? song['duration'];
    final text = await LyricsService.resolve(
      localText: song['lyrics_text']?.toString(),
      title: song['title']?.toString() ?? '',
      artist: song['artist']?.toString() ?? '',
      album: song['album']?.toString(),
      durationSeconds: durationValue is num ? durationValue.round() : null,
      videoId: song['video_id']?.toString() ?? song['videoId']?.toString(),
    );
    if (!mounted || _lyricsSongKey != key) return;
    setState(() => _lyricsText = text);
  }

  String? _lyricAt(Duration position) {
    final raw = _lyricsText;
    if (raw == null || raw.isEmpty) return null;
    final lines = <MapEntry<int, String>>[];
    final expression = RegExp(r'^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)$');
    for (final sourceLine in raw.split('\n')) {
      final match = expression.firstMatch(sourceLine.trim());
      if (match == null) continue;
      final fraction = (match.group(3) ?? '0').padRight(3, '0').substring(0, 3);
      final milliseconds = (int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!)) * 1000 + int.parse(fraction);
      lines.add(MapEntry(milliseconds, match.group(4)!.trim()));
    }
    lines.sort((a, b) => a.key.compareTo(b.key));
    String? active;
    for (final line in lines) {
      if (line.key > position.inMilliseconds) break;
      active = line.value;
    }
    return active == null || active.isEmpty ? null : active;
  }

  Future<void> _openFullPlayer(Map<String, dynamic> song) async {
    if (NativePlayerBridge.instance.supported) {
      try {
        final opened = await NativeCoverTransition.open(context, originKey: _nativeCoverKey, song: song);
        if (opened == true || !mounted) return;
      } catch (error) {
        debugPrint('Native player open from contextual mini player: $error');
      }
    }
    if (!mounted) return;
    Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
      transitionDuration: SettingsService.instance.effectiveReduceAnimations ? Duration.zero : const Duration(milliseconds: 460),
      reverseTransitionDuration: SettingsService.instance.effectiveReduceAnimations ? Duration.zero : const Duration(milliseconds: 360),
      pageBuilder: (_, __, ___) => MusicPlayer(),
      transitionsBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return SlideTransition(position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(curved), child: FadeTransition(opacity: Tween<double>(begin: 0, end: 1).animate(CurvedAnimation(parent: animation, curve: const Interval(0, .65))), child: child));
      },
      settings: RouteSettings(name: '/player', arguments: song),
    ));
  }

  Future<void> _launchMapFusion() async {
    HapticFeedback.mediumImpact();
    if (!SettingsService.instance.effectiveReduceAnimations) {
      await _mapFusionCtrl.forward(from: 0);
    }
    if (!mounted) return;
    widget.onMap();
    _mapFusionCtrl.reset();
  }

  Future<void> _restoreLyra() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('nali_lyra_context_nav_conversations');
    if (!mounted) return;
    try {
      if (raw != null) {
        final decoded = jsonDecode(raw) as List;
        _lyraConversations
          ..clear()
          ..addAll(decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
      }
      _activeConversationId = prefs.getString('nali_lyra_context_nav_active') ?? '';
      Map<String, dynamic>? active;
      for (final conversation in _lyraConversations) {
        if (conversation['id'] == _activeConversationId) { active = conversation; break; }
      }
      if (active != null && active['messages'] is List) {
        _lyraMessages
          ..clear()
          ..addAll((active['messages'] as List).whereType<Map>().map((e) => Map<String, String>.from(e)));
      } else {
        // Migrate the earlier single-thread preference without losing it.
        final legacy = prefs.getString('nali_lyra_context_nav_messages');
        if (legacy != null) {
          final decoded = jsonDecode(legacy) as List;
          _lyraMessages.addAll(decoded.whereType<Map>().map((e) => Map<String, String>.from(e)));
        }
        _activeConversationId = DateTime.now().microsecondsSinceEpoch.toString();
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _persistLyra() async {
    final prefs = await SharedPreferences.getInstance();
    if (_activeConversationId.isEmpty) _activeConversationId = DateTime.now().microsecondsSinceEpoch.toString();
    if (_lyraMessages.isNotEmpty) {
      final firstUser = _lyraMessages.firstWhere((m) => m['role'] == 'user', orElse: () => const {'content': 'Nueva conversación'});
      final index = _lyraConversations.indexWhere((c) => c['id'] == _activeConversationId);
      final item = <String, dynamic>{
        'id': _activeConversationId,
        'title': (firstUser['content'] ?? 'Nueva conversación').toString(),
        'updatedAt': DateTime.now().toIso8601String(),
        'messages': _lyraMessages,
      };
      if (index >= 0) {
        _lyraConversations[index] = item;
      } else {
        _lyraConversations.insert(0, item);
      }
      _lyraConversations.sort((a, b) => (b['updatedAt'] ?? '').toString().compareTo((a['updatedAt'] ?? '').toString()));
      if (_lyraConversations.length > 30) _lyraConversations.removeRange(30, _lyraConversations.length);
    }
    await prefs.setString('nali_lyra_context_nav_conversations', jsonEncode(_lyraConversations));
    await prefs.setString('nali_lyra_context_nav_active', _activeConversationId);
  }

  Future<void> _showLyraHistory() async {
    await _persistLyra();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xff17191e),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (sheetContext) => SafeArea(child: SizedBox(height: MediaQuery.sizeOf(sheetContext).height * .48, child: Column(children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('Conversaciones anteriores', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800))),
        Expanded(child: _lyraConversations.isEmpty
          ? const Center(child: Text('Todavía no hay conversaciones guardadas.', style: TextStyle(color: Colors.white54)))
          : ListView.builder(itemCount: _lyraConversations.length, itemBuilder: (_, i) {
              final item = _lyraConversations[i];
              return ListTile(leading: const Icon(Icons.auto_awesome_rounded, color: Color(0xffc9baff)), title: Text((item['title'] ?? 'Conversación').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)), subtitle: Text('${(item['messages'] as List? ?? const []).length} mensajes', style: const TextStyle(color: Colors.white54, fontSize: 11)), onTap: () {
                setState(() {
                  _activeConversationId = item['id'].toString();
                  _lyraMessages..clear()..addAll((item['messages'] as List? ?? const []).whereType<Map>().map((e) => Map<String, String>.from(e)));
                  _panel = 'lyra';
                });
                Navigator.pop(sheetContext);
              });
            })),
      ]))),
    );
  }

  void _openPanel(String panel) {
    if (panel == 'player') { setState(() { _playerExpanded = true; _playerMenuOpen = false; }); return; }
    HapticFeedback.selectionClick();
    setState(() {
      _panel = panel;
      _menuOpen = false;
      _drag = Offset.zero;
      _weatherError = null;
    });
    if (panel == 'weather' && _weather == null) _loadWeather();
    if (panel == 'clock') _now = DateTime.now();
  }

  void _closePanel() {
    HapticFeedback.selectionClick();
    _lyraFocus.unfocus();
    setState(() {
      _panel = 'chats';
      _playerExpanded = false;
      _playerMenuOpen = false;
      _drag = Offset.zero;
      _menuOpen = false;
    });
  }

  void _pointerDown(PointerDownEvent event) {
    _pointerStart = event.localPosition;
    _pointerDirection = null;
    _lastPointerTime = event.timeStamp;
    _pointerVelocity = Offset.zero;
    _drag = Offset.zero;
  }

  void _pointerMove(PointerMoveEvent event) {
    final start = _pointerStart;
    if (start == null) return;
    final delta = event.localPosition - start;
    final previousTime = _lastPointerTime;
    if (previousTime != null) {
      final elapsedMs = (event.timeStamp - previousTime).inMicroseconds / 1000.0;
      if (elapsedMs > 0) {
        final instantaneous = delta * (1000.0 / elapsedMs);
        _pointerVelocity = Offset(
          (_pointerVelocity.dx * .42 + instantaneous.dx * .58).clamp(-2400.0, 2400.0).toDouble(),
          (_pointerVelocity.dy * .42 + instantaneous.dy * .58).clamp(-2400.0, 2400.0).toDouble(),
        );
      }
    }
    _lastPointerTime = event.timeStamp;
    if (_pointerDirection == null && (delta.dx.abs() > 9 || delta.dy.abs() > 9)) {
      _pointerDirection = delta.dx.abs() > delta.dy.abs() ? 'horizontal' : 'vertical';
    }
    if (_pointerDirection == 'horizontal' || _pointerDirection == 'vertical') {
      setState(() => _drag = Offset(delta.dx.clamp(-100.0, 100.0).toDouble(), delta.dy.clamp(-100.0, 100.0).toDouble()));
    }
  }

  void _pointerUp(PointerEvent event) {
    final start = _pointerStart;
    if (start == null) return;
    final delta = event.localPosition - start;
    _pointerStart = null;
    _lastPointerTime = null;
    if (mounted) setState(() => _drag = Offset.zero);
    _velocityResetTimer?.cancel();
    _velocityResetTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _pointerVelocity = Offset.zero);
    });
    if (_panel != 'chats') {
      if (delta.dy > 55) _closePanel();
      return;
    }
    if (_pointerDirection == 'vertical' && delta.dy.abs() > 52) {
      if (delta.dy < 0) {
        HapticFeedback.selectionClick();
        setState(() { _playerExpanded = true; _playerMenuOpen = false; });
      } else if (_playerExpanded) {
        HapticFeedback.selectionClick();
        setState(() { _playerExpanded = false; _playerMenuOpen = false; });
      } else {
        _openPanel('weather'); // swipe down: live weather
      }
    } else if (_pointerDirection == 'horizontal' && delta.dx.abs() > 52) {
      if (delta.dx > 0) {
        _openPanel('clock');
      } else {
        _openPanel('lyra');
      }
    }
  }

  Future<void> _loadWeather() async {
    setState(() { _weatherLoading = true; _weatherError = null; });
    try {
      final result = await ChatWeatherService.currentLocation();
      if (mounted) setState(() => _weather = result);
    } catch (e) {
      if (mounted) setState(() => _weatherError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _weatherLoading = false);
    }
  }

  Future<void> _loadCityWeather() async {
    setState(() { _weatherLoading = true; _weatherError = null; });
    try {
      final result = await ChatWeatherService.forCity(_cityController.text);
      if (mounted) setState(() { _weather = result; _cityController.clear(); });
    } catch (e) {
      if (mounted) setState(() => _weatherError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _weatherLoading = false);
    }
  }

  Future<void> _sendLyra() async {
    final text = _lyraInput.text.trim();
    if (text.isEmpty || _lyraSending) return;
    _lyraInput.clear();
    setState(() {
      _lyraMessages.add({'role': 'user', 'content': text});
      _lyraSending = true;
    });
    await _persistLyra();
    final history = _lyraMessages.take(24).map((m) => '${m['role'] == 'user' ? 'Usuario' : 'Lyra'}: ${m['content']}').join('\n\n');
    final response = await AiService.instance.openRouterChat(
      'Eres Lyra AI, la asistente integrada de Nali. Responde en el idioma del usuario, de forma natural, útil y concisa. Continúa la conversación usando el historial proporcionado.',
      history,
    );
    if (!mounted) return;
    setState(() {
      _lyraMessages.add({'role': 'assistant', 'content': response ?? 'No pude obtener una respuesta. Comprueba tu conexión y los proveedores de IA configurados en Nali.'});
      _lyraSending = false;
    });
    await _persistLyra();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_lyraScroll.hasClients) _lyraScroll.animateTo(_lyraScroll.position.maxScrollExtent, duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
    });
  }

  Future<void> _newLyraConversation() async {
    await _persistLyra();
    setState(() {
      _activeConversationId = DateTime.now().microsecondsSinceEpoch.toString();
      _lyraMessages.clear();
    });
    await _persistLyra();
  }

  Widget _glass({required Widget child, BorderRadius? radius, EdgeInsetsGeometry? padding}) {
    final glass = SettingsService.instance.liquidGlassEnabled && SettingsService.instance.flag('ui_liquid_glass', def: true);
    return LiquidGlass(
      blur: glass ? 24 : 0,
      opacity: glass ? 0.16 : 0.92,
      borderRadius: radius ?? BorderRadius.circular(27),
      borderWidth: glass ? 0.8 : 0.5,
      enableSpecular: glass,
      elevation: 12,
      padding: padding,
      child: child,
    );
  }

  Widget _navButton(IconData icon, String tooltip, VoidCallback onTap, {double size = 48, String? heroTag}) => Tooltip(
    message: tooltip,
    child: GestureDetector(
    onTap: onTap,
    child: _glass(
      radius: BorderRadius.circular(size / 2),
      child: SizedBox(width: size, height: size, child: heroTag == null
          ? Icon(icon, color: Colors.white.withOpacity(.92), size: 21)
          : Hero(tag: heroTag, child: Icon(icon, color: Colors.white.withOpacity(.92), size: 21))),
    ),
  ));

  Widget _playerCapsule() => AnimatedSize(
    duration: _motionDuration,
    curve: NaliMotion.settle,
    child: AnimatedBuilder(
      animation: PlayerController.instance,
      builder: (context, _) {
        final pc = PlayerController.instance;
        final song = pc.current;
        final cover = (song?['cover_url'] ?? song?['animated_cover_url'] ?? song?['artwork_url'])?.toString();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _playerMenuOpen = !_playerMenuOpen),
          child: _glass(
            radius: BorderRadius.circular(27),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (cover != null && cover.isNotEmpty)
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(cover, width: 34, height: 34, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded, color: Colors.white70)))
                else const Icon(Icons.music_note_rounded, color: Color(0xfffc3c44), size: 22),
                const SizedBox(width: 9),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(song?['title']?.toString() ?? 'Mini Player', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                    Text(song?['artist']?.toString() ?? 'Reproducción de Nali', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 10)),
                  ]),
                ),
                const SizedBox(width: 8),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                  onPressed: song == null ? null : pc.toggle,
                  icon: Icon(pc.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                  onPressed: song == null ? null : pc.playNextInQueue,
                  icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 22),
                ),
                Icon(Icons.expand_less_rounded, color: Colors.white70, size: 19),
              ]),
              if (_playerMenuOpen) Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _menuItem(Icons.open_in_full_rounded, 'Abrir reproductor', () { setState(() => _playerMenuOpen = false); if (song != null) _openFullPlayer(song); }),
                  const SizedBox(width: 4),
                  _menuItem(Icons.keyboard_arrow_down_rounded, 'Contraer', () => setState(() { _playerExpanded = false; _playerMenuOpen = false; })),
                ]),
              ),
            ]),
          ),
        );
      },
    ),
  );

  Widget _chatsCapsule() => Listener(
    onPointerDown: _pointerDown,
    onPointerMove: _pointerMove,
    onPointerUp: _pointerUp,
    onPointerCancel: (_) { _pointerStart = null; _lastPointerTime = null; setState(() { _drag = Offset.zero; _pointerVelocity = Offset.zero; }); },
    child: Transform.translate(
      offset: Offset(_drag.dx * .12, _drag.dy * .10),
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(0, 1, (_pointerVelocity.dx / 18000).clamp(-.14, .14))
          ..setEntry(1, 0, (_pointerVelocity.dy / 18000).clamp(-.14, .14))
          ..scale(
            1 + (_pointerVelocity.dx.abs() / 42000).clamp(0.0, .055),
            1 + (_pointerVelocity.dy.abs() / 42000).clamp(0.0, .055),
          ),
        child: _glass(
          radius: BorderRadius.circular(30),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(mainAxisSize: MainAxisSize.min, children: const [
            Icon(Icons.forum_rounded, size: 20, color: Color(0xfffc3c44)),
            SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Chats', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
              Text('Conversaciones y grupos', style: TextStyle(color: Colors.white70, fontSize: 10)),
            ]),
          ]),
        ),
      ),
    ),
  );

  Widget _compactMenu() => AnimatedSize(
    duration: _motionDuration, curve: NaliMotion.settle,
    child: _menuOpen ? Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: _glass(radius: BorderRadius.circular(25), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), child: Column(mainAxisSize: MainAxisSize.min, children: [
        _menuItem(Icons.home_rounded, 'Volver a Home', widget.onHome),
        _menuItem(Icons.forum_rounded, 'Chats', () => setState(() => _menuOpen = false)),
        _menuItem(Icons.map_rounded, 'Mapa', _launchMapFusion),
      ])),
    ) : const SizedBox.shrink(),
  );

  Widget _menuItem(IconData icon, String label, VoidCallback action) => InkWell(
    borderRadius: BorderRadius.circular(18), onTap: action,
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Row(children: [Icon(icon, size: 18, color: Colors.white70), const SizedBox(width: 12), Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))])),
  );

  Widget _playerPanel() => AnimatedBuilder(
    animation: Listenable.merge([PlayerController.instance, SettingsService.instance]),
    builder: (context, _) {
      final pc = PlayerController.instance;
      final song = pc.current;
      if (song == null) return _panelCard(title: 'Mini Player', subtitle: 'No hay música en reproducción', icon: Icons.music_off_rounded, body: const SizedBox(height: 20));
      final durationMs = pc.duration.inMilliseconds;
      final positionMs = pc.position.inMilliseconds.clamp(0, durationMs > 0 ? durationMs : 1);
      final cover = (song['cover_url'] ?? song['animated_cover_url'] ?? song['artwork_url'])?.toString();
      return _panelCard(title: 'Mini Player', subtitle: 'Reproducción de Nali', icon: Icons.music_note_rounded, body: Column(children: [
        Row(children: [
          GestureDetector(
            onTap: () => _openFullPlayer(song),
            child: Hero(
              key: _nativeCoverKey,
              tag: 'player_cover_${song['cover_url']?.toString() ?? 'none'}',
              child: Material(
                color: Colors.transparent,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: cover != null && cover.isNotEmpty
                      ? Image.network(cover, width: 54, height: 54, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _coverFallback())
                      : _coverFallback(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text((song['title'] ?? 'Sin título').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)), const SizedBox(height: 4), Text((song['artist'] ?? 'Artista desconocido').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12))])),
          IconButton(onPressed: pc.toggle, icon: Icon(pc.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 28)),
          IconButton(onPressed: pc.playNextInQueue, icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 27)),
        ]),
        SliderTheme(data: SliderTheme.of(context).copyWith(trackHeight: 2, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5), overlayShape: SliderComponentShape.noOverlay), child: Slider(value: positionMs.toDouble(), max: (durationMs > 0 ? durationMs : 1).toDouble(), onChanged: (v) => pc.seekTo(Duration(milliseconds: v.round())), activeColor: const Color(0xfffc3c44), inactiveColor: Colors.white24)),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_time(pc.position), style: const TextStyle(color: Colors.white54, fontSize: 10)), Text(_time(pc.duration), style: const TextStyle(color: Colors.white54, fontSize: 10))]),
        if (SettingsService.instance.miniPlayerShowLyrics) ...[
          const SizedBox(height: 8),
          AnimatedSwitcher(
            duration: SettingsService.instance.effectiveReduceAnimations ? Duration.zero : const Duration(milliseconds: 260),
            child: Text(
              _lyricAt(pc.position) ?? (_lyricsText == null ? 'Buscando letras sincronizadas…' : '♪'),
              key: ValueKey('${_lyricsSongKey}_${_lyricAt(pc.position)}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withOpacity(.88), fontSize: 12, fontWeight: FontWeight.w600, height: 1.25),
            ),
          ),
        ],
      ]));
    },
  );

  Widget _coverFallback() => Container(width: 54, height: 54, decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(13)), child: const Icon(Icons.music_note_rounded, color: Colors.white70));
  String _time(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget _weatherPanel() => Stack(children: [
        _weatherCard(),
        if (_weather != null && !_weatherLoading)
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: WeatherFx(code: _weather!.weatherCode, windKmh: _weather!.windKmh),
              ),
            ),
          ),
      ]);

  Widget _weatherCard() => _panelCard(title: 'Clima', subtitle: 'Información meteorológica actual', icon: Icons.cloud_rounded, body: _weatherLoading
      ? const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)))
      : _weather != null ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_weather!.city, style: const TextStyle(color: Colors.white70, fontSize: 13)), Text('${_weather!.temperature.round()}°', style: const TextStyle(color: Colors.white, fontSize: 42, fontWeight: FontWeight.w300)), Text(_weather!.condition, style: const TextStyle(color: Colors.white70, fontSize: 13))])), Icon(_weatherIcon(_weather!.weatherCode), size: 52, color: Colors.white.withOpacity(.88))]),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: _weatherMetric(Icons.thermostat_rounded, 'Sensación', '${_weather!.feelsLike.round()}°')), Expanded(child: _weatherMetric(Icons.water_drop_outlined, 'Humedad', '${_weather!.humidity}%')), Expanded(child: _weatherMetric(Icons.air_rounded, 'Viento', '${_weather!.windKmh.round()} km/h'))]),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _loadWeather, icon: const Icon(Icons.refresh_rounded, size: 16), label: const Text('Actualizar'), style: TextButton.styleFrom(foregroundColor: Colors.white70))),
        ])
      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_weatherError != null) Text(_weatherError!, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          Row(children: [Expanded(child: TextField(controller: _cityController, style: const TextStyle(color: Colors.white, fontSize: 13), decoration: InputDecoration(hintText: 'Seleccionar ciudad', hintStyle: const TextStyle(color: Colors.white38), filled: true, fillColor: Colors.white.withOpacity(.07), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10)))), const SizedBox(width: 8), IconButton(onPressed: _loadCityWeather, icon: const Icon(Icons.search_rounded, color: Colors.white))]),
          TextButton.icon(onPressed: _loadWeather, icon: const Icon(Icons.my_location_rounded, size: 16), label: const Text('Intentar con mi ubicación'), style: TextButton.styleFrom(foregroundColor: Colors.white70)),
        ]));

  IconData _weatherIcon(int code) {
    if (code == 0) return Icons.wb_sunny_rounded;
    if ([1, 2].contains(code)) return Icons.wb_cloudy_rounded;
    if ([45, 48].contains(code)) return Icons.cloud_rounded;
    if ([51, 53, 55, 61, 63, 65, 80, 81, 82].contains(code)) return Icons.water_drop_rounded;
    if ([95, 96, 99].contains(code)) return Icons.thunderstorm_rounded;
    return Icons.cloud_rounded;
  }

  Widget _weatherMetric(IconData icon, String label, String value) => Row(children: [Icon(icon, size: 16, color: Colors.white54), const SizedBox(width: 5), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(color: Colors.white54, fontSize: 9)), Text(value, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))]))]);

  Widget _clockPanel() => _panelCard(title: 'Hora local', subtitle: '${_weather?.city ?? 'Zona horaria del dispositivo'} · ${_now.timeZoneName} · ${_utcOffset(_now.timeZoneOffset)}', icon: Icons.schedule_rounded, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Center(child: Text('${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white, fontSize: 48, fontWeight: FontWeight.w300, letterSpacing: 2))),
    Center(child: Text(_now.second.toString().padLeft(2, '0'), style: const TextStyle(color: Colors.white54, fontSize: 16))),
    const SizedBox(height: 8),
    Center(child: Text('${_weekday(_now.weekday)}, ${_now.day} ${_month(_now.month)} ${_now.year}', style: const TextStyle(color: Colors.white70, fontSize: 13))),
    const SizedBox(height: 8),
  ]));

  String _weekday(int n) => const ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'][n - 1];
  String _month(int n) => const ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'][n - 1];
  String _utcOffset(Duration offset) {
    final sign = offset.isNegative ? '-' : '+';
    final totalMinutes = offset.inMinutes.abs();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return 'UTC$sign${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }

  Widget _lyraPanel(double maxHeight) => _panelCard(title: 'Lyra AI', subtitle: 'Tu asistente de Nali', icon: Icons.auto_awesome_rounded, body: SizedBox(height: maxHeight - 128, child: Column(children: [
    Expanded(child: _lyraMessages.isEmpty ? const Center(child: Text('¡Hola! Soy Lyra. ¿Qué hacemos hoy?', style: TextStyle(color: Colors.white70, fontSize: 13))) : ListView.builder(controller: _lyraScroll, itemCount: _lyraMessages.length, itemBuilder: (context, i) {
      final message = _lyraMessages[i];
      final user = message['role'] == 'user';
      return Align(alignment: user ? Alignment.centerRight : Alignment.centerLeft, child: Container(margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), constraints: const BoxConstraints(maxWidth: 290), decoration: BoxDecoration(color: user ? const Color(0xfffc3c44).withOpacity(.22) : Colors.white.withOpacity(.08), borderRadius: BorderRadius.circular(16)), child: Text(message['content'] ?? '', style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.35))));
    })),
    if (_lyraSending) const Padding(padding: EdgeInsets.only(bottom: 6), child: Align(alignment: Alignment.centerLeft, child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)))),
    Row(children: [Expanded(child: TextField(controller: _lyraInput, focusNode: _lyraFocus, minLines: 1, maxLines: 3, style: const TextStyle(color: Colors.white, fontSize: 13), onSubmitted: (_) => _sendLyra(), decoration: InputDecoration(hintText: 'Escribe a Lyra…', hintStyle: const TextStyle(color: Colors.white38), filled: true, fillColor: Colors.white.withOpacity(.07), border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10)))), const SizedBox(width: 7), IconButton(onPressed: _lyraSending ? null : _sendLyra, icon: const Icon(Icons.send_rounded, color: Colors.white))]),
  ])));

  Widget _panelCard({required String title, required String subtitle, required IconData icon, required Widget body}) => _glass(
    radius: BorderRadius.circular(28),
    padding: const EdgeInsets.fromLTRB(17, 14, 17, 12),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      GestureDetector(onVerticalDragEnd: (details) { if ((details.primaryVelocity ?? 0) > 120) _closePanel(); }, child: Padding(padding: const EdgeInsets.only(bottom: 9), child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(4))))),
      Row(children: [Icon(icon, size: 18, color: const Color(0xfffc3c44)), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)), Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 10))])),
        if (title == 'Lyra AI') ...[
          IconButton(tooltip: 'Historial', visualDensity: VisualDensity.compact, onPressed: _showLyraHistory, icon: const Icon(Icons.history_rounded, color: Colors.white70, size: 19)),
          IconButton(tooltip: 'Nueva conversación', visualDensity: VisualDensity.compact, onPressed: _newLyraConversation, icon: const Icon(Icons.add_comment_outlined, color: Colors.white70, size: 19)),
        ],
        IconButton(tooltip: 'Cerrar', visualDensity: VisualDensity.compact, onPressed: _closePanel, icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 19)),
      ]),
      const SizedBox(height: 10),
      Flexible(child: body),
    ]),
  );

  Widget _expandedPanel(double screenHeight) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final height = (screenHeight * .48 - keyboard * .65).clamp(220.0, screenHeight * .58).toDouble();
    return SizedBox(height: height, child: AnimatedSwitcher(duration: _motionDuration, switchInCurve: NaliMotion.entrance, switchOutCurve: NaliMotion.dismiss, child: KeyedSubtree(key: ValueKey(_panel), child: _panel == 'player' ? _playerPanel() : _panel == 'weather' ? _weatherPanel() : _panel == 'clock' ? _clockPanel() : _lyraPanel(height))));
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final isExpanded = _panel != 'chats';
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return WillPopScope(
      onWillPop: () async {
        if (_panel != 'chats') { _closePanel(); return false; }
        if (_menuOpen) { setState(() => _menuOpen = false); return false; }
        return true;
      },
      child: AnimatedContainer(
      duration: _motionDuration,
      curve: NaliMotion.entrance,
      height: (isExpanded ? ((screenHeight * .48 - keyboard * .65).clamp(220.0, screenHeight * .58).toDouble() + 87) : (_playerExpanded ? (_playerMenuOpen ? 124.0 : 76.0) : (widget.collapsed ? 64.0 : 70.0))) + (_menuOpen ? 144 : 0),
      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
        if (isExpanded) Padding(padding: const EdgeInsets.only(bottom: 9), child: _expandedPanel(screenHeight)),
        if (widget.collapsed && !isExpanded) _compactMenu(),
        AnimatedBuilder(
          animation: _mapFusionCtrl,
          builder: (context, _) {
            final fusion = Curves.easeInOutCubic.transform(_mapFusionCtrl.value);
            return CustomPaint(
              painter: _MapFusionPainter(progress: fusion),
              child: Transform.scale(
                scale: 1 - fusion * .04,
                child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(0, 1, (_pointerVelocity.dx / 22000).clamp(-.12, .12))
                      ..setEntry(1, 0, (_pointerVelocity.dy / 22000).clamp(-.12, .12))
                      ..scale(
                        1 + (_pointerVelocity.dx.abs() / 50000).clamp(0.0, .045),
                        1 + (_pointerVelocity.dy.abs() / 50000).clamp(0.0, .045),
                      ),
                    child: AnimatedSwitcher(
                    duration: _motionDuration,
                    switchInCurve: NaliMotion.settle,
                    switchOutCurve: NaliMotion.dismiss,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(scale: Tween<double>(begin: .88, end: 1).animate(animation), child: child),
                    ),
                    child: Row(
                      key: ValueKey('${widget.collapsed && !isExpanded}-${_panel}'),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: widget.collapsed && !isExpanded ? [
                        CallCapsuleController.instance.hasCall
                            ? _callCapsule(compact: true)
                            : GestureDetector(onTap: () => setState(() => _menuOpen = !_menuOpen), child: _glass(radius: BorderRadius.circular(28), child: SizedBox(width: 58, height: 52, child: Icon(_menuOpen ? Icons.close_rounded : Icons.apps_rounded, color: Colors.white, size: 22)))),
                      ] : [
                        Opacity(opacity: 1 - fusion, child: _navButton(Icons.arrow_back_rounded, 'Volver a Home', widget.onHome, size: 48)),
                        const SizedBox(width: 10),
                        Opacity(opacity: 1 - fusion, child: CallCapsuleController.instance.hasCall
                          ? _callCapsule()
                          : isExpanded ? GestureDetector(onTap: _closePanel, child: _glass(radius: BorderRadius.circular(28), padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15), child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.forum_rounded, color: Color(0xfffc3c44), size: 18), const SizedBox(width: 8), Text(_panel == 'weather' ? 'Clima' : _panel == 'clock' ? 'Hora' : 'Lyra AI', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700))])) ) : _playerExpanded ? _playerCapsule() : _chatsCapsule()),
                        const SizedBox(width: 10),
                        Transform.scale(scale: 1 + fusion * .24, child: _navButton(Icons.map_rounded, 'Mapa', _launchMapFusion, size: 48, heroTag: 'nali_chat_map_button')),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ]),
      ),
    );
  }
}


class _MapFusionPainter extends CustomPainter {
  final double progress;
  const _MapFusionPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || size.isEmpty) return;
    final target = Offset(size.width * .88, size.height / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.8 + progress * 8
      ..color = const Color(0xffe2deec).withOpacity(.10 + progress * .42)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.5 + progress * 5);
    final starts = [size.width * .12, size.width * .50, size.width * .88];
    for (var i = 0; i < starts.length; i++) {
      final source = Offset(starts[i], size.height / 2 + (i - 1) * 1.5);
      final path = Path()..moveTo(source.dx, source.dy);
      final bend = (i - 1) * 22 * progress;
      path.cubicTo(
        source.dx + (target.dx - source.dx) * .24, source.dy - bend,
        target.dx - (target.dx - source.dx) * .22, target.dy + bend,
        target.dx, target.dy,
      );
      canvas.drawPath(path, paint);
      canvas.drawCircle(
        Offset.lerp(source, target, progress)!,
        2.5 + progress * 4,
        Paint()..color = const Color(0xffe9e5f2).withOpacity(.10 + progress * .24),
      );
    }
    final radius = (5 + progress * math.min(size.width, size.height) * .25).toDouble();
    canvas.drawCircle(target, radius, Paint()..color = const Color(0xffe7e2f2).withOpacity(.06 + progress * .24));
    canvas.drawCircle(target, radius * .62, Paint()..color = const Color(0xfffc3c44).withOpacity(progress * .12));
  }

  @override
  bool shouldRepaint(covariant _MapFusionPainter oldDelegate) => oldDelegate.progress != progress;
}
