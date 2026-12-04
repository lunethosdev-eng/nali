import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:nali/services/canvas_service.dart';
import 'package:nali/services/settings_service.dart';

/// Full-bleed Canvas / animated cover behind the player UI.
/// Resolves media from [CanvasService] flags and plays MP4/WebM or shows GIF.
class CanvasBackdrop extends StatefulWidget {
  final Map<String, dynamic>? song;
  final BoxFit fit;
  final Widget? fallback;

  const CanvasBackdrop({
    super.key,
    required this.song,
    this.fit = BoxFit.cover,
    this.fallback,
  });

  @override
  State<CanvasBackdrop> createState() => _CanvasBackdropState();
}

class _CanvasBackdropState extends State<CanvasBackdrop> {
  VideoPlayerController? _vc;
  String? _activeUrl;
  bool _ready = false;
  bool _isGif = false;

  @override
  void initState() {
    super.initState();
    CanvasService.instance.load().then((_) {
      if (mounted) _resolveAndPlay();
    });
  }

  @override
  void didUpdateWidget(covariant CanvasBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldId = '${oldWidget.song?['id']}|${oldWidget.song?['title']}';
    final newId = '${widget.song?['id']}|${widget.song?['title']}';
    if (oldId != newId) {
      _resolveAndPlay();
    }
  }

  Future<void> _resolveAndPlay() async {
    final url = CanvasService.instance.resolveMediaUrl(widget.song);
    if (url == null || url.isEmpty) {
      await _disposeVc();
      if (mounted) {
        setState(() {
          _activeUrl = null;
          _ready = false;
          _isGif = false;
        });
      }
      return;
    }
    if (url == _activeUrl && (_ready || _isGif)) return;

    final lower = url.toLowerCase();
    final gif = lower.contains('.gif') || lower.contains('format=gif');
    if (gif) {
      await _disposeVc();
      if (mounted) {
        setState(() {
          _activeUrl = url;
          _isGif = true;
          _ready = false;
        });
      }
      return;
    }

    // Video
    await _disposeVc();
    _activeUrl = url;
    _isGif = false;
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(url));
      _vc = c;
      await c.initialize().timeout(const Duration(seconds: 12));
      c.setLooping(CanvasService.instance.repeat);
      c.setVolume(0); // visual only
      await c.play();
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      debugPrint('CanvasBackdrop video: $e');
      await _disposeVc();
      if (mounted) {
        setState(() {
          _ready = false;
          // fall back to still cover via parent
        });
      }
    }
  }

  Future<void> _disposeVc() async {
    final c = _vc;
    _vc = null;
    _ready = false;
    try {
      await c?.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposeVc();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = (widget.song?['cover_url'] ??
            widget.song?['animated_cover_url'] ??
            '')
        .toString();

    // Respect performance: ultra_low skips video
    final profile = SettingsService.instance.performanceProfile;
    final allowVideo =
        profile != 'ultra_low' && profile != 'low' && CanvasService.instance.anyEnabled;

    if (!allowVideo || (_activeUrl == null && !_isGif)) {
      return widget.fallback ??
          (cover.startsWith('http')
              ? Image.network(cover, fit: widget.fit, gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF121214)))
              : const ColoredBox(color: Color(0xFF121214)));
    }

    if (_isGif && _activeUrl != null) {
      return Image.network(
        _activeUrl!,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => cover.startsWith('http')
            ? Image.network(cover, fit: widget.fit)
            : const ColoredBox(color: Color(0xFF121214)),
      );
    }

    if (_ready && _vc != null && _vc!.value.isInitialized) {
      final size = _vc!.value.size;
      return FittedBox(
        fit: widget.fit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: VideoPlayer(_vc!),
        ),
      );
    }

    // Loading / fallback still
    return widget.fallback ??
        (cover.startsWith('http')
            ? Image.network(cover, fit: widget.fit, gaplessPlayback: true)
            : const ColoredBox(color: Color(0xFF121214)));
  }
}
