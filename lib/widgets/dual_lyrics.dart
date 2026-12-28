import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Letras estilo Apple Music: sincronía LRC, seguimiento automático y toque para saltar.
class DualLyrics extends StatefulWidget {
  final String original;
  final String? translation;
  final Duration position;
  final bool showTranslation;
  final ValueChanged<Duration>? onSeek;

  const DualLyrics({
    super.key,
    required this.original,
    this.translation,
    required this.position,
    this.showTranslation = false,
    this.onSeek,
  });

  @override
  State<DualLyrics> createState() => _DualLyricsState();
}

typedef _Line = ({Duration? time, String text, String? tr});

class _DualLyricsState extends State<DualLyrics> {
  static final _stamp = RegExp(r'^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
  static final _allStamps = RegExp(r'\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]');

  List<_Line> _lines = [];
  List<GlobalKey> _keys = [];
  int _active = -1;
  bool _userScrolling = false;
  Timer? _resume;

  @override
  void initState() {
    super.initState();
    _parse();
    _sync();
  }

  @override
  void didUpdateWidget(DualLyrics old) {
    super.didUpdateWidget(old);
    final changed = old.original != widget.original ||
        old.translation != widget.translation ||
        old.showTranslation != widget.showTranslation;
    if (changed) {
      _parse();
      _active = -1;
    }
    _sync();
  }

  @override
  void dispose() {
    _resume?.cancel();
    super.dispose();
  }

  String _clean(String s) => s.replaceAll(_allStamps, '').trim();

  /// Traducciones: líneas "· texto" o, si no las hay, un bloque paralelo.
  List<String> _translations() {
    final all = (widget.translation ?? '').split('\n').map(_clean).where((e) => e.isNotEmpty).toList();
    final marked = all.where((e) => e.startsWith('·')).map((e) => e.substring(1).trim()).toList();
    return marked.isNotEmpty ? marked : all;
  }

  void _parse() {
    final out = <_Line>[];
    final tr = widget.showTranslation ? _translations() : const <String>[];
    var n = 0;
    for (final raw in widget.original.split('\n')) {
      final line = raw.trim();
      final text = _clean(line);
      if (text.isEmpty || text.startsWith('·')) continue;
      final m = _stamp.firstMatch(line);
      final time = m == null
          ? null
          : Duration(
              minutes: int.parse(m[1]!),
              seconds: int.parse(m[2]!),
              milliseconds: int.parse((m[3] ?? '0').padRight(3, '0')));
      out.add((time: time, text: text, tr: n < tr.length ? tr[n] : null));
      n++;
    }
    _lines = out;
    _keys = List.generate(out.length, (_) => GlobalKey());
  }

  void _sync() {
    var next = -1;
    for (var i = 0; i < _lines.length; i++) {
      final time = _lines[i].time;
      if (time != null && time <= widget.position) next = i;
    }
    if (next == _active) return;
    _active = next;
    _follow();
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userScrolling || _active < 0) return;
      final ctx = _keys[_active].currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(ctx,
          alignment: .28,
          duration: const Duration(milliseconds: 650),
          curve: Curves.easeOutQuint);
    });
  }

  bool _onScroll(UserScrollNotification n) {
    if (n.direction != ScrollDirection.idle) {
      _resume?.cancel();
      setState(() => _userScrolling = true);
    } else {
      _resume?.cancel();
      _resume = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() => _userScrolling = false);
        _follow();
      });
    }
    return false;
  }

  Widget _line(int i) {
    final l = _lines[i];
    final synced = l.time != null;
    final active = i == _active;
    final sharp = !synced || active || _userScrolling;
    final blur = sharp ? 0.0 : ((i - _active).abs() * .9).clamp(0.0, 3.5);
    return GestureDetector(
      key: _keys[i],
      behavior: HitTestBehavior.opaque,
      onTap: synced && widget.onSeek != null
          ? () {
              setState(() => _userScrolling = false);
              widget.onSeek!(l.time!);
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: blur),
          duration: const Duration(milliseconds: 400),
          builder: (_, v, child) => v < .05
              ? child!
              : ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: v, sigmaY: v), child: child),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 300),
            opacity: active || !synced ? 1 : .4,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutBack,
              alignment: Alignment.centerLeft,
              scale: active || !synced ? 1 : .9,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.text,
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, height: 1.2)),
                  if (l.tr != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(l.tr!, style: const TextStyle(color: Colors.white70, fontSize: 16)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_lines.isEmpty) {
      return const Center(child: Text('Sin letra', style: TextStyle(color: Colors.white54)));
    }
    return NotificationListener<UserScrollNotification>(
      onNotification: _onScroll,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
          stops: [0, .07, .86, 1],
        ).createShader(r),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var i = 0; i < _lines.length; i++) _line(i)],
          ),
        ),
      ),
    );
  }
}
