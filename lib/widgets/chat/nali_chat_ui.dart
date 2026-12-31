import 'dart:math' as math;
import 'dart:ui' show FontFeature;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';
import 'package:nali/widgets/liquid_glass.dart';

const chatBlue = Color(0xff3478f6);
const chatPeer = Color(0xff262628);

bool get _still => SettingsService.instance.effectiveReduceAnimations;
Duration _ms(int v) => _still ? Duration.zero : Duration(milliseconds: v);

/// Burbuja con entrada animada, deslizar para responder y doble toque.
class NaliBubble extends StatefulWidget {
  const NaliBubble({
    super.key,
    required this.mine,
    required this.child,
    required this.color,
    this.gradient = false,
    this.style = 'rounded',
    this.firstOfGroup = true,
    this.lastOfGroup = true,
    this.bare = false,
    this.animate = false,
    this.entrance = 'pop',
    this.reactions,
    this.onLongPress,
    this.onReply,
    this.onDoubleTap,
  });

  final bool mine, gradient, firstOfGroup, lastOfGroup, bare, animate;
  final Widget child;
  final Color color;
  final String style, entrance;
  final String? reactions;
  final VoidCallback? onLongPress, onReply, onDoubleTap;

  @override
  State<NaliBubble> createState() => _NaliBubbleState();
}

class _NaliBubbleState extends State<NaliBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: _ms(420),
    value: widget.animate && !_still ? 0 : 1,
  );
  double _drag = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    if (_enter.value == 0) _enter.forward();
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  BorderRadius get _radius {
    final big = Radius.circular(widget.style == 'pill' ? 26 : widget.style == 'soft' ? 12 : 20);
    const small = Radius.circular(6);
    return BorderRadius.only(
      topLeft: !widget.mine && !widget.firstOfGroup ? small : big,
      bottomLeft: !widget.mine && !widget.lastOfGroup ? small : big,
      topRight: widget.mine && !widget.firstOfGroup ? small : big,
      bottomRight: widget.mine && !widget.lastOfGroup ? small : big,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.mine;
    final outline = widget.style == 'outline';
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: math.min(MediaQuery.sizeOf(context).width * .76, 480.0)),
      padding: widget.bare ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: widget.bare
          ? null
          : BoxDecoration(
              borderRadius: _radius,
              color: outline ? Colors.transparent : widget.color,
              gradient: widget.gradient && mine && !outline
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color.lerp(widget.color, Colors.white, .14)!, widget.color],
                    )
                  : null,
              border: outline ? Border.all(color: mine ? widget.color : Colors.white30, width: 1.3) : null,
            ),
      child: widget.child,
    );

    return FadeTransition(
      opacity: CurvedAnimation(parent: _enter, curve: const Interval(0, .4)),
      child: AnimatedBuilder(
        animation: _enter,
        builder: (context, child) {
          final v = NaliMotion.liquid.transform(_enter.value);
          return switch (widget.entrance) {
            'slide' => Transform.translate(offset: Offset((mine ? 40 : -40) * (1 - v), 0), child: child),
            'fade' => child!,
            _ => Transform.scale(
                scale: .6 + .4 * v,
                alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft,
                child: child),
          };
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: widget.onLongPress == null
              ? null
              : () {
                  HapticFeedback.mediumImpact();
                  widget.onLongPress!();
                },
          onDoubleTap: widget.onDoubleTap,
          onHorizontalDragUpdate: widget.onReply == null
              ? null
              : (d) => setState(() {
                    _dragging = true;
                    _drag = (_drag + d.delta.dx).clamp(mine ? -72.0 : 0.0, mine ? 0.0 : 72.0);
                  }),
          onHorizontalDragEnd: (_) {
            if (_drag.abs() > 52) {
              HapticFeedback.lightImpact();
              widget.onReply?.call();
            }
            setState(() {
              _drag = 0;
              _dragging = false;
            });
          },
          child: Padding(
            padding: EdgeInsets.only(top: widget.firstOfGroup ? 7 : 1, bottom: widget.reactions == null ? 1 : 12),
            child: Stack(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, children: [
              if (_drag != 0)
                Opacity(
                  opacity: (_drag.abs() / 52).clamp(0.0, 1.0),
                  child: const Icon(Icons.reply_rounded, color: Colors.white70, size: 22),
                ),
              AnimatedContainer(
                duration: _dragging ? Duration.zero : _ms(320),
                curve: Curves.easeOutBack,
                transform: Matrix4.translationValues(_drag, 0, 0),
                width: double.infinity,
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Stack(clipBehavior: Clip.none, children: [
                  bubble,
                  if (widget.reactions != null)
                    Positioned(
                      bottom: -11,
                      right: mine ? 8 : null,
                      left: mine ? null : 8,
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(widget.reactions),
                        tween: Tween(begin: .3, end: 1),
                        duration: _ms(380),
                        curve: Curves.easeOutBack,
                        builder: (_, v, c) => Transform.scale(scale: v, child: c),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xff2c2c2e),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.black, width: 2),
                          ),
                          child: Text(widget.reactions!, style: const TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Indicador de escritura con tres puntos en ola.
class NaliTypingDots extends StatefulWidget {
  const NaliTypingDots({super.key});
  @override
  State<NaliTypingDots> createState() => _NaliTypingDotsState();
}

class _NaliTypingDotsState extends State<NaliTypingDots> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    if (!_still) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        decoration: BoxDecoration(color: chatPeer, borderRadius: BorderRadius.circular(20)),
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++)
              Transform.translate(
                offset: Offset(0, -4 * math.max(0.0, math.sin((_c.value * 2 - i * .3) * math.pi))),
                child: Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: const BoxDecoration(color: Colors.white54, shape: BoxShape.circle),
                ),
              ),
          ]),
        ),
      );
}

/// Barra de entrada. El micrófono se transforma en enviar al escribir, y al
/// grabar toda la barra pasa a mostrar la onda real del micrófono.
class NaliComposer extends StatelessWidget {
  const NaliComposer({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.recording,
    required this.sending,
    required this.samples,
    required this.elapsed,
    required this.accent,
    required this.onCamera,
    required this.onAttach,
    required this.onGif,
    required this.onMic,
    required this.onCancelRecording,
    required this.onSend,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool recording, sending;
  final List<double> samples;
  final Duration elapsed;
  final Color accent;
  final VoidCallback onCamera, onAttach, onGif, onMic, onCancelRecording, onSend;

  Widget _icon(IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        icon: Icon(icon, color: Colors.white.withOpacity(onTap == null ? .3 : .85)),
      );

  Widget _round(IconData icon, String tip, VoidCallback? onTap, Color color) => Tooltip(
          message: tip,
          child: Material(
            color: color,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox.square(
                dimension: 40,
                child: AnimatedSwitcher(
                  duration: _ms(220),
                  transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                  child: Icon(icon, key: ValueKey(icon), color: Colors.white, size: 22),
                ),
              ),
            ),
          ),
      );

  @override
  Widget build(BuildContext context) {
    final time =
        '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(28),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: AnimatedSwitcher(
          duration: _ms(300),
          switchInCurve: Curves.easeOutBack,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0, .5), end: Offset.zero).animate(a), child: c),
          ),
          child: recording
              ? Row(key: const ValueKey('rec'), children: [
                  _icon(Icons.delete_outline_rounded, 'Cancelar grabación', onCancelRecording),
                  TweenAnimationBuilder<double>(
                    key: ValueKey(elapsed.inSeconds),
                    tween: Tween(begin: 1.5, end: 1),
                    duration: _ms(500),
                    builder: (_, v, c) => Transform.scale(scale: v, child: c),
                    child: const Icon(Icons.circle, size: 10, color: Color(0xffff453a)),
                  ),
                  const SizedBox(width: 8),
                  Text(time, style: const TextStyle(color: Colors.white, fontFeatures: [FontFeature.tabularFigures()])),
                  const SizedBox(width: 10),
                  Expanded(child: SizedBox(height: 30, child: CustomPaint(painter: _WavePainter(List.of(samples))))),
                  const SizedBox(width: 6),
                  _round(Icons.arrow_upward_rounded, 'Enviar nota de voz', onMic, accent),
                ])
              : ValueListenableBuilder<TextEditingValue>(
                  key: const ValueKey('text'),
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final typing = value.text.trim().isNotEmpty;
                    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      _round(Icons.camera_alt_rounded, 'Tomar foto', sending ? null : onCamera, accent),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          onChanged: onChanged,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          style: const TextStyle(color: Colors.white),
                          strutStyle: const StrutStyle(fontSize: 16, height: 1.25, forceStrutHeight: true),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: 'Mensaje',
                            hintStyle: TextStyle(color: Colors.white38),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          ),
                        ),
                      ),
                      AnimatedSize(
                        duration: _ms(240),
                        curve: Curves.easeOutCubic,
                        child: typing
                            ? const SizedBox.shrink()
                            : Row(mainAxisSize: MainAxisSize.min, children: [
                                _icon(Icons.gif_box_outlined, 'GIF', sending ? null : onGif),
                                _icon(Icons.add_circle_outline_rounded, 'Adjuntar', sending ? null : onAttach),
                              ]),
                      ),
                      _round(
                        typing ? Icons.arrow_upward_rounded : Icons.mic_rounded,
                        typing ? 'Enviar' : 'Grabar voz',
                        sending ? null : (typing ? onSend : onMic),
                        typing ? accent : Colors.white10,
                      ),
                    ]);
                  },
                ),
          ),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.samples);
  final List<double> samples;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    var x = size.width;
    for (var i = samples.length - 1; i >= 0 && x > 0; i--, x -= 5) {
      final h = 2 + samples[i] * (size.height - 4);
      canvas.drawLine(Offset(x, (size.height - h) / 2), Offset(x, (size.height + h) / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}

/// Nota de voz: onda, toque para adelantar y velocidad.
class NaliVoiceMessage extends StatefulWidget {
  const NaliVoiceMessage({
    super.key,
    required this.player,
    required this.url,
    required this.active,
    required this.onActivate,
  });
  final AudioPlayer player;
  final String? url;
  final ValueNotifier<String?> active;
  final VoidCallback onActivate;

  /// Velocidad compartida por todas las notas.
  static double speed = 1;

  @override
  State<NaliVoiceMessage> createState() => _NaliVoiceMessageState();
}

class _NaliVoiceMessageState extends State<NaliVoiceMessage> {
  String _time(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
        valueListenable: widget.active,
        builder: (context, current, _) {
          final isActive = widget.url != null && current == widget.url;
          return StreamBuilder<PlayerState>(
            stream: widget.player.onPlayerStateChanged,
            builder: (context, _) => StreamBuilder<Duration>(
              stream: widget.player.onPositionChanged,
              builder: (context, pos) => FutureBuilder<Duration?>(
                future: isActive ? widget.player.getDuration() : null,
                builder: (context, dur) {
                  final playing = isActive && widget.player.state == PlayerState.playing;
                  final total = isActive ? (dur.data?.inMilliseconds ?? 0) : 0;
                  final at = isActive ? (pos.data?.inMilliseconds ?? 0) : 0;
                  final progress = total > 0 ? (at / total).clamp(0.0, 1.0) : 0.0;
                  // Onda decorativa, fija para cada nota.
                  final seed = (widget.url ?? '').split('?').first.hashCode;
                  return SizedBox(
                    width: 230,
                    child: Row(children: [
                      GestureDetector(
                        onTap: widget.url == null ? null : widget.onActivate,
                        child: Icon(playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
                            color: Colors.white, size: 36),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: total <= 0
                                ? null
                                : (d) => widget.player.seek(Duration(
                                    milliseconds: (total * (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0)).round())),
                            child: SizedBox(
                              height: 32,
                              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                for (var i = 0; i < 28; i++)
                                  Container(
                                    width: 2.5,
                                    height: 6.0 + ((seed >> (i % 24)) + i * 7) % 22,
                                    decoration: BoxDecoration(
                                      color: i / 28 < progress ? Colors.white : Colors.white30,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                              ]),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          setState(() => NaliVoiceMessage.speed =
                              NaliVoiceMessage.speed == 1 ? 1.5 : (NaliVoiceMessage.speed == 1.5 ? 2 : 1));
                          if (isActive) widget.player.setPlaybackRate(NaliVoiceMessage.speed);
                        },
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text('${NaliVoiceMessage.speed}x'.replaceAll('.0x', 'x'),
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                          Text(isActive ? _time(Duration(milliseconds: at)) : 'Voz',
                              style: const TextStyle(color: Colors.white70, fontSize: 10)),
                        ]),
                      ),
                    ]),
                  );
                },
              ),
            ),
          );
        },
      );
}

/// Fila de la bandeja, limpia y con presión animada.
class NaliInboxTile extends StatefulWidget {
  const NaliInboxTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.time,
    required this.group,
    required this.onTap,
    this.avatarUrl,
  });
  final String title, subtitle, time;
  final bool group;
  final String? avatarUrl;
  final VoidCallback onTap;

  @override
  State<NaliInboxTile> createState() => _NaliInboxTileState();
}

class _NaliInboxTileState extends State<NaliInboxTile> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final avatar = widget.avatarUrl ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? .975 : 1,
        duration: _ms(140),
        child: AnimatedContainer(
          duration: _ms(140),
          color: _down ? Colors.white10 : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          child: Row(children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: chatPeer,
              backgroundImage: avatar.startsWith('http') ? NetworkImage(avatar) : null,
              child: avatar.startsWith('http')
                  ? null
                  : Icon(widget.group ? Icons.group_rounded : Icons.person_rounded, color: Colors.white54),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 13.5)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(widget.time, style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}

String chatTime(Object? iso, {bool withDay = false}) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  final hm = '${d.hour}:${d.minute.toString().padLeft(2, '0')}';
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inHours ~/ 23;
  final day = days == 0 ? 'Hoy' : days == 1 ? 'Ayer' : '${d.day}/${d.month}/${d.year}';
  if (withDay) return '$day $hm';
  return days == 0 ? hm : day;
}



/// Encabezado flotante: atrás, persona y acciones en cápsulas separadas.
class NaliChatHeader extends StatelessWidget implements PreferredSizeWidget {
  const NaliChatHeader({
    super.key,
    required this.avatar,
    required this.title,
    required this.typing,
    required this.onInfo,
    required this.onMore,
    this.onCall,
    this.onVideo,
  });

  final Widget avatar;
  final String title;
  final bool typing;
  final VoidCallback onInfo, onMore;
  final VoidCallback? onCall, onVideo;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  Widget _glass(Widget child) => LiquidGlass(
        borderRadius: BorderRadius.circular(24),
        child: Material(type: MaterialType.transparency, child: SizedBox(height: 48, child: child)),
      );

  Widget _button(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 42, height: 48),
        icon: Icon(icon, color: Colors.white, size: 22),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        child: Row(children: [
          _glass(SizedBox(
            width: 48,
            child: _button(Icons.arrow_back_ios_new_rounded, 'Atrás', () => Navigator.maybePop(context)),
          )),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _glass(InkWell(
                onTap: onInfo,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    avatar,
                    const SizedBox(width: 9),
                    Flexible(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                          if (typing)
                            const Text('escribiendo…', style: TextStyle(color: Colors.white60, fontSize: 11)),
                        ],
                      ),
                    ),
                  ]),
                ),
              )),
            ),
          ),
          const SizedBox(width: 8),
          _glass(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (onCall != null) _button(Icons.call_rounded, 'Llamada de voz', onCall!),
              if (onVideo != null) _button(Icons.videocam_rounded, 'Videollamada', onVideo!),
              _button(Icons.more_horiz_rounded, 'Más opciones', onMore),
            ]),
          )),
        ]),
      ),
    );
  }
}

String naliReactionSummary(Iterable<String> emojis) {
  final count = <String, int>{};
  for (final e in emojis) {
    count[e] = (count[e] ?? 0) + 1;
  }
  return count.entries.map((e) => e.value > 1 ? '${e.key} ${e.value}' : e.key).join('  ');
}

Widget _sheet(Widget child) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Material(
          color: const Color(0xf21c1c1e),
          borderRadius: BorderRadius.circular(30),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: const EdgeInsets.all(14), child: child),
        ),
      ),
    );

class NaliMessageActions extends StatefulWidget {
  const NaliMessageActions({super.key, required this.stamp, required this.selected,
      required this.onReact, this.onReply, this.onCopy, this.onDeleteMe, this.onDeleteAll});
  final String stamp;
  final String? selected;
  final ValueChanged<String> onReact;
  final VoidCallback? onReply, onCopy;
  final VoidCallback? onDeleteMe;
  final VoidCallback? onDeleteAll;

  @override
  State<NaliMessageActions> createState() => _NaliMessageActionsState();
}

class _NaliMessageActionsState extends State<NaliMessageActions> {
  static const _quick = ['❤️', '😂', '😮', '😢', '😡', '👍'];
  static const _more = ['🔥', '👏', '🙏', '💀', '😭', '🥺', '😍', '🥰', '😘', '😎', '🤔', '🙄',
      '😴', '🤯', '🥳', '😅', '🤣', '😳', '👀', '💯', '✨', '🎉', '🎶', '🎧',
      '💔', '🖤', '💜', '💙', '👎', '🤝', '🫶', '🤡'];
  bool _expanded = false;

  Widget _emoji(String e) => InkResponse(
        onTap: () => widget.onReact(e),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle,
              color: widget.selected == e ? Colors.white24 : Colors.transparent),
          child: Text(e, style: const TextStyle(fontSize: 26)),
        ),
      );

  Widget _action(IconData icon, String label, VoidCallback onTap) => ListTile(
        leading: Icon(icon, color: Colors.white),
        title: Text(label, style: const TextStyle(color: Colors.white)),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => _sheet(Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.stamp, style: const TextStyle(color: Colors.white38, fontSize: 12)),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(children: [
            for (final e in _quick) _emoji(e),
            IconButton(
              tooltip: 'Más emojis',
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(_expanded ? Icons.remove_rounded : Icons.add_rounded, color: Colors.white),
            ),
          ]),
        ),
        if (_expanded)
          SizedBox(
            height: 180,
            child: SingleChildScrollView(
              child: Wrap(alignment: WrapAlignment.center, children: [for (final e in _more) _emoji(e)]),
            ),
          ),
        if (widget.onReply != null) _action(Icons.reply_rounded, 'Responder', widget.onReply!),
        if (widget.onCopy != null) _action(Icons.copy_rounded, 'Copiar texto', widget.onCopy!),
        if (widget.onDeleteMe != null) _action(Icons.delete_outline_rounded, 'Eliminar para mí', widget.onDeleteMe!),
        if (widget.onDeleteAll != null) _action(Icons.delete_forever_rounded, 'Eliminar para todos', widget.onDeleteAll!),
      ]));
}

class NaliAttachSheet extends StatelessWidget {
  const NaliAttachSheet({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tile(String id, String label, IconData icon, Color color) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => Navigator.pop(context, id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 28, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 26)),
                const SizedBox(height: 8),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ]),
            ),
          ),
        );
    return _sheet(Row(children: [
      tile('image', 'Foto', Icons.photo_rounded, const Color(0xff0a84ff)),
      tile('video', 'Video', Icons.videocam_rounded, const Color(0xffbf5af2)),
      tile('file', 'Archivo', Icons.description_rounded, const Color(0xffff9f0a)),
      tile('gif', 'GIF', Icons.gif_box_rounded, const Color(0xffff375f)),
    ]));
  }
}
