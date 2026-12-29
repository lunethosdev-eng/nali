import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';

class CallStyle {
  CallStyle({this.layout = 'poster', this.answer = 'slide'});
  String layout; // poster | rings | minimal
  String answer; // slide | buttons

  static Future<CallStyle> load() async {
    final p = await SharedPreferences.getInstance();
    return CallStyle(
      layout: p.getString('call_layout') ?? 'poster',
      answer: p.getString('call_answer') ?? 'slide',
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('call_layout', layout);
    await p.setString('call_answer', answer);
  }
}

/// Parte visual de la llamada entrante. La usan la pantalla real y la vista previa.
class IncomingCallView extends StatefulWidget {
  const IncomingCallView({
    super.key,
    required this.style,
    required this.name,
    required this.status,
    required this.video,
    required this.onAccept,
    required this.onDecline,
    required this.onRemind,
    required this.onMessage,
    this.avatar,
    this.heroTag,
  });
  final CallStyle style;
  final String name, status;
  final String? avatar, heroTag;
  final bool video;
  final VoidCallback onAccept, onDecline, onRemind, onMessage;

  @override
  State<IncomingCallView> createState() => _IncomingCallViewState();
}

class _IncomingCallViewState extends State<IncomingCallView> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  double _slide = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    if (!SettingsService.instance.effectiveReduceAnimations) _pulse.repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  bool get _hasAvatar => widget.avatar?.startsWith('http') ?? false;

  Widget _avatar(double radius) {
    final circle = CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xff2c2c2e),
      backgroundImage: _hasAvatar ? NetworkImage(widget.avatar!) : null,
      child: _hasAvatar ? null : Icon(Icons.person_rounded, size: radius, color: Colors.white54),
    );
    return widget.heroTag == null ? circle : Hero(tag: widget.heroTag!, child: circle);
  }

  Widget _rings() => SizedBox.square(
        dimension: 280,
        child: AnimatedBuilder(
          animation: _pulse,
          child: _avatar(68),
          builder: (_, child) => Stack(alignment: Alignment.center, children: [
            for (var i = 0; i < 3; i++)
              Builder(builder: (_) {
                final v = (_pulse.value + i / 3) % 1;
                return Container(
                  width: 136 + 144 * v,
                  height: 136 + 144 * v,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withOpacity(.28 * (1 - v)), width: 1.5)),
                );
              }),
            child!,
          ]),
        ),
      );

  Widget _utility(IconData icon, String label, VoidCallback onTap) => Column(children: [
        LiquidGlass(
          borderRadius: BorderRadius.circular(32),
          child: IconButton(tooltip: label, iconSize: 26, padding: const EdgeInsets.all(16), onPressed: onTap, icon: Icon(icon, color: Colors.white)),
        ),
        const SizedBox(height: 7),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]);

  Widget _round(IconData icon, String label, Color color, VoidCallback onTap) => Column(children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () { HapticFeedback.mediumImpact(); onTap(); },
            child: SizedBox.square(dimension: 74, child: Icon(icon, color: Colors.white, size: 32)),
          ),
        ),
        const SizedBox(height: 9),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
      ]);

  Widget _slider() => LayoutBuilder(builder: (context, box) {
        final max = box.maxWidth - 76;
        return LiquidGlass(
          borderRadius: BorderRadius.circular(40),
          child: SizedBox(
            height: 76,
            child: Stack(children: [
              Center(
                child: Opacity(
                  opacity: (1 - _slide * 2).clamp(0.0, 1.0),
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (_, child) => ShaderMask(
                      shaderCallback: (r) => LinearGradient(
                        begin: Alignment(-3 + _pulse.value * 6, 0),
                        end: Alignment(-2 + _pulse.value * 6, 0),
                        colors: const [Colors.white38, Colors.white, Colors.white38],
                      ).createShader(r),
                      child: child,
                    ),
                    child: const Text('Desliza para contestar', style: TextStyle(color: Colors.white, fontSize: 16)),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: _dragging ? Duration.zero : const Duration(milliseconds: 420),
                curve: Curves.easeOutBack,
                left: 6 + _slide * max,
                top: 6,
                child: GestureDetector(
                  onHorizontalDragUpdate: (d) => setState(() {
                    _dragging = true;
                    _slide = (_slide + d.delta.dx / max).clamp(0.0, 1.0);
                  }),
                  onHorizontalDragEnd: (_) {
                    final accept = _slide > .82;
                    setState(() { _dragging = false; _slide = 0; });
                    if (accept) {
                      HapticFeedback.heavyImpact();
                      widget.onAccept();
                    }
                  },
                  child: Semantics(
                    button: true,
                    label: 'Contestar',
                    onTap: widget.onAccept,
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: Icon(widget.video ? Icons.videocam_rounded : Icons.call_rounded, color: const Color(0xff30b158), size: 30),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      });

  @override
  Widget build(BuildContext context) {
    final layout = widget.style.layout;
    final rich = _hasAvatar && layout == 'poster';
    final title = Column(children: [
      Text(widget.name, textAlign: TextAlign.center, maxLines: 2,
          style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -.6)),
      const SizedBox(height: 6),
      Text(widget.status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 16)),
    ]);
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: Color(0xff101012)),
      if (rich) Image.network(widget.avatar!, fit: BoxFit.cover),
      if (_hasAvatar && layout == 'rings')
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 50, sigmaY: 50, tileMode: TileMode.clamp),
          child: Image.network(widget.avatar!, fit: BoxFit.cover, cacheWidth: 100),
        ),
      if (layout != 'minimal')
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x99000000), Color(0x22000000), Color(0xdd000000)],
            ),
          ),
        ),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 36, 28, 30),
          child: Column(children: [
            title,
            Expanded(
              child: Center(
                child: rich
                    ? const SizedBox.shrink()
                    : FittedBox(fit: BoxFit.scaleDown, child: layout == 'rings' ? _rings() : _avatar(layout == 'minimal' ? 54 : 68)),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _utility(Icons.alarm_rounded, 'Recordarme', widget.onRemind),
              _utility(Icons.chat_bubble_rounded, 'Mensaje', widget.onMessage),
            ]),
            const SizedBox(height: 30),
            if (widget.style.answer == 'slide') ...[
              _slider(),
              const SizedBox(height: 14),
              TextButton(onPressed: widget.onDecline, child: const Text('Rechazar', style: TextStyle(color: Color(0xffff6961), fontSize: 16))),
            ] else
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _round(Icons.call_end_rounded, 'Rechazar', const Color(0xffff453a), widget.onDecline),
                _round(widget.video ? Icons.videocam_rounded : Icons.call_rounded, 'Aceptar', const Color(0xff30b158), widget.onAccept),
              ]),
          ]),
        ),
      ),
    ]);
  }
}

class CallStyleScreen extends StatefulWidget {
  const CallStyleScreen({super.key});
  @override
  State<CallStyleScreen> createState() => _CallStyleScreenState();
}

class _CallStyleScreenState extends State<CallStyleScreen> {
  CallStyle? _style;

  @override
  void initState() {
    super.initState();
    CallStyle.load().then((v) { if (mounted) setState(() => _style = v); });
  }

  Widget _chips(Map<String, String> options, String selected, ValueChanged<String> pick) => Wrap(spacing: 8, children: [
        for (final e in options.entries)
          ChoiceChip(
            label: Text(e.value),
            selected: selected == e.key,
            onSelected: (_) {
              setState(() => pick(e.key));
              _style!.save();
            },
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final style = _style;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Llamada entrante')),
      body: style == null
          ? const SizedBox.shrink()
          : SafeArea(
              child: Column(children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 9 / 18,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(30),
                        child: FittedBox(
                          child: SizedBox(
                            width: 390,
                            height: 780,
                            child: IncomingCallView(
                              style: style, name: 'Nombre', status: 'Vista previa', video: false,
                              onAccept: () {}, onDecline: () {}, onRemind: () {}, onMessage: () {},
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _chips({'poster': 'Póster', 'rings': 'Ondas', 'minimal': 'Mínima'}, style.layout, (v) => style.layout = v),
                _chips({'slide': 'Deslizar', 'buttons': 'Botones'}, style.answer, (v) => style.answer = v),
                const SizedBox(height: 16),
              ]),
            ),
    );
  }
}
