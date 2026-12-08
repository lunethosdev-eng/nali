import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;

/// Renders branded share cards (profile / song / playlist) and shares as PNG.
class NaliShareCards {
  NaliShareCards._();

  static Future<void> shareProfile({
    required String displayName,
    required String handle,
    required String link,
    String? avatarUrl,
    String? bannerUrl,
    int? songsHeard,
  }) async {
    final bytes = await _paintProfile(
      displayName: displayName,
      handle: handle,
      avatarUrl: avatarUrl,
      bannerUrl: bannerUrl,
      songsHeard: songsHeard,
    );
    await _sharePng(bytes, text: '🎵 $displayName · Nali\n$link');
  }

  static Future<void> shareSong({
    required String title,
    required String artist,
    required String link,
    String? coverUrl,
    String? lyricLine,
  }) async {
    final bytes = await _paintSong(
      title: title,
      artist: artist,
      coverUrl: coverUrl,
      lyricLine: lyricLine,
    );
    final extra = lyricLine == null || lyricLine.isEmpty
        ? ''
        : '\n“$lyricLine”';
    await _sharePng(bytes, text: '♪ $title — $artist$extra\n$link');
  }

  static Future<void> sharePlaylist({
    required String name,
    required String link,
    String? coverUrl,
    int trackCount = 0,
  }) async {
    final bytes = await _paintPlaylist(
      name: name,
      coverUrl: coverUrl,
      trackCount: trackCount,
    );
    await _sharePng(bytes, text: '📃 $name · $trackCount canciones\n$link');
  }

  static Future<void> _sharePng(Uint8List bytes, {required String text}) async {
    final dir = await getTemporaryDirectory();
    final f = File(
        '${dir.path}/nali_share_${DateTime.now().millisecondsSinceEpoch}.png');
    await f.writeAsBytes(bytes);
    await Share.shareXFiles([XFile(f.path)], text: text);
  }

  static Future<ui.Image?> _loadNet(String? url) async {
    if (url == null || !url.startsWith('http')) return null;
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200) return null;
      final codec = await ui.instantiateImageCodec(res.bodyBytes,
          targetWidth: 720);
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> _paintProfile({
    required String displayName,
    required String handle,
    String? avatarUrl,
    String? bannerUrl,
    int? songsHeard,
  }) async {
    const w = 1080.0;
    const h = 1080.0;
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));

    // Background
    c.drawRect(
      const Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF0C0C0E),
    );

    final banner = await _loadNet(bannerUrl);
    if (banner != null) {
      paintImage(
        canvas: c,
        rect: const Rect.fromLTWH(0, 0, w, 420),
        image: banner,
        fit: BoxFit.cover,
      );
      c.drawRect(
        const Rect.fromLTWH(0, 0, w, 420),
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(0, 200),
            const Offset(0, 420),
            [const Color(0x000C0C0E), const Color(0xFF0C0C0E)],
          ),
      );
    } else {
      c.drawRect(
        const Rect.fromLTWH(0, 0, w, 420),
        Paint()..color = const Color(0xFF1A1A1E),
      );
    }

    // Avatar circle
    final avatar = await _loadNet(avatarUrl);
    const ar = 160.0;
    final center = const Offset(w / 2, 380);
    final path = Path()
      ..addOval(Rect.fromCircle(center: center, radius: ar));
    c.save();
    c.clipPath(path);
    if (avatar != null) {
      paintImage(
        canvas: c,
        rect: Rect.fromCircle(center: center, radius: ar),
        image: avatar,
        fit: BoxFit.cover,
      );
    } else {
      c.drawCircle(center, ar, Paint()..color = const Color(0xFF2A2A2E));
    }
    c.restore();
    c.drawCircle(
      center,
      ar,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xfffc3c44),
    );

    // Texts
    final nameTp = TextPainter(
      text: TextSpan(
        text: displayName.isEmpty ? 'Nali' : displayName,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 52,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w - 80);
    nameTp.paint(c, Offset((w - nameTp.width) / 2, 580));

    final handleTp = TextPainter(
      text: TextSpan(
        text: handle.startsWith('@') ? handle : '@$handle',
        style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 32),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w - 80);
    handleTp.paint(c, Offset((w - handleTp.width) / 2, 650));

    if (songsHeard != null && songsHeard > 0) {
      final sTp = TextPainter(
        text: TextSpan(
          text: '$songsHeard canciones escuchadas',
          style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 28),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w - 80);
      sTp.paint(c, Offset((w - sTp.width) / 2, 720));
    }

    // Brand footer
    final brand = TextPainter(
      text: const TextSpan(
        text: 'Nali',
        style: TextStyle(
          color: Color(0xfffc3c44),
          fontSize: 36,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    brand.paint(c, Offset((w - brand.width) / 2, 980));

    final picture = recorder.endRecording();
    final img = await picture.toImage(w.toInt(), h.toInt());
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    return bd!.buffer.asUint8List();
  }

  static Future<Uint8List> _paintSong({
    required String title,
    required String artist,
    String? coverUrl,
    String? lyricLine,
  }) async {
    const w = 1080.0;
    const h = 1080.0;
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));

    final cover = await _loadNet(coverUrl);
    // Blurred full-bleed cover background
    c.drawRect(
      const Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF0C0C0E),
    );
    if (cover != null) {
      paintImage(
        canvas: c,
        rect: const Rect.fromLTWH(0, 0, w, h),
        image: cover,
        fit: BoxFit.cover,
      );
      c.drawRect(
        const Rect.fromLTWH(0, 0, w, h),
        Paint()..color = const Color(0xCC0C0C0E),
      );
    }

    // Center cover
    const size = 480.0;
    final rect =
        Rect.fromCenter(center: const Offset(w / 2, 420), width: size, height: size);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(24));
    c.save();
    c.clipRRect(rrect);
    if (cover != null) {
      paintImage(canvas: c, rect: rect, image: cover, fit: BoxFit.cover);
    } else {
      c.drawRRect(rrect, Paint()..color = const Color(0xFF2A2A2E));
    }
    c.restore();

    final titleTp = TextPainter(
      text: TextSpan(
        text: title,
        style: const TextStyle(
            color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: w - 100);
    titleTp.paint(c, Offset((w - titleTp.width) / 2, 700));

    final artTp = TextPainter(
      text: TextSpan(
        text: artist,
        style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 30),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w - 100);
    artTp.paint(c, Offset((w - artTp.width) / 2, 770));

    if (lyricLine != null && lyricLine.isNotEmpty) {
      final lTp = TextPainter(
        text: TextSpan(
          text: '“$lyricLine”',
          style: const TextStyle(
              color: Color(0xE6FFFFFF),
              fontSize: 28,
              fontStyle: FontStyle.italic),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 3,
      )..layout(maxWidth: w - 120);
      lTp.paint(c, Offset((w - lTp.width) / 2, 840));
    }

    final brand = TextPainter(
      text: const TextSpan(
        text: 'Nali',
        style: TextStyle(
            color: Color(0xfffc3c44),
            fontSize: 28,
            fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    brand.paint(c, Offset((w - brand.width) / 2, 1000));

    final picture = recorder.endRecording();
    final img = await picture.toImage(w.toInt(), h.toInt());
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    return bd!.buffer.asUint8List();
  }

  static Future<Uint8List> _paintPlaylist({
    required String name,
    String? coverUrl,
    int trackCount = 0,
  }) async {
    const w = 1080.0;
    const h = 1080.0;
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));
    c.drawRect(
      const Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF0C0C0E),
    );
    final cover = await _loadNet(coverUrl);
    const size = 520.0;
    final rect =
        Rect.fromCenter(center: const Offset(w / 2, 400), width: size, height: size);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(28));
    c.save();
    c.clipRRect(rrect);
    if (cover != null) {
      paintImage(canvas: c, rect: rect, image: cover, fit: BoxFit.cover);
    } else {
      c.drawRRect(rrect, Paint()..color = const Color(0xFF2A2A2E));
    }
    c.restore();

    final nameTp = TextPainter(
      text: TextSpan(
        text: name,
        style: const TextStyle(
            color: Colors.white, fontSize: 48, fontWeight: FontWeight.w800),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 2,
    )..layout(maxWidth: w - 100);
    nameTp.paint(c, Offset((w - nameTp.width) / 2, 720));

    final countTp = TextPainter(
      text: TextSpan(
        text: '$trackCount canciones · Playlist Nali',
        style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 28),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    countTp.paint(c, Offset((w - countTp.width) / 2, 800));

    final picture = recorder.endRecording();
    final img = await picture.toImage(w.toInt(), h.toInt());
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    return bd!.buffer.asUint8List();
  }
}
