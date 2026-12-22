import 'package:flutter/widgets.dart';
import 'package:nali/services/native_player_bridge.dart';

/// Starts the Android Compose player with a native shared-element cover handoff.
/// The source bounds are measured from the real Flutter cover, not guessed.
class NativeCoverTransition {
  NativeCoverTransition._();

  static Future<bool> open(
    BuildContext context, {
    required GlobalKey originKey,
    required Map<String, dynamic> song,
  }) async {
    final renderObject = originKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    final origin = renderObject.localToGlobal(Offset.zero);
    final size = renderObject.size;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cover = (song['cover_url'] ??
            song['animated_cover_url'] ??
            song['artwork_url'] ??
            song['thumbnail_url'])
        ?.toString();
    final result = await NativePlayerBridge.instance.invoke<bool>(
      'openNativePlayer',
      {
        'coverUrl': cover,
        'sourceRect': {
          'left': origin.dx * dpr,
          'top': origin.dy * dpr,
          'width': size.width * dpr,
          'height': size.height * dpr,
        },
      },
    );
    return result == true;
  }
}
