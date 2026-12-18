import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../services/private_call_service.dart';

/// Instagram-inspired 1:1 call surface. Push this screen after startOutgoing
/// or answerIncoming; it deliberately contains no participant list/group UI.
class PrivateCallScreen extends StatefulWidget {
  const PrivateCallScreen({super.key, required this.peerName, this.peerAvatar, required this.video});
  final String peerName;
  final String? peerAvatar;
  final bool video;

  @override
  State<PrivateCallScreen> createState() => _PrivateCallScreenState();
}

class _PrivateCallScreenState extends State<PrivateCallScreen> {
  final _call = PrivateCallService.instance;
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  bool _renderersReady = false;

  @override
  void initState() {
    super.initState();
    _call.addListener(_refreshStreams);
    _initializeRenderers();
  }

  Future<void> _initializeRenderers() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    if (!mounted) return;
    _renderersReady = true;
    _refreshStreams();
  }

  void _refreshStreams() {
    if (!_renderersReady || !mounted) return;
    _localRenderer.srcObject = _call.localStream;
    _remoteRenderer.srcObject = _call.remoteStream;
    setState(() {});
  }

  @override
  void dispose() {
    _call.removeListener(_refreshStreams);
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF08090D),
      body: SafeArea(
        child: Stack(children: [
          Positioned.fill(
            child: widget.video && _renderersReady && _call.remoteStream != null
                ? RTCVideoView(_remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
                : Container(color: const Color(0xFF17191F), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    CircleAvatar(radius: 54, backgroundImage: widget.peerAvatar == null ? null : NetworkImage(widget.peerAvatar!), child: widget.peerAvatar == null ? const Icon(Icons.person, size: 54) : null),
                    const SizedBox(height: 20), Text(widget.peerName, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8), Text(_call.isConnected ? 'Conectado' : 'Llamando…', style: const TextStyle(color: Colors.white70)),
                  ]))),
          ),
          if (widget.video && _renderersReady && _call.localStream != null)
            Positioned(right: 18, top: 54, width: 112, height: 158, child: ClipRRect(borderRadius: BorderRadius.circular(18), child: RTCVideoView(_localRenderer, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))),
          Positioned(top: 12, left: 16, right: 16, child: Text(widget.peerName, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600))),
          Positioned(bottom: 36, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _Control(icon: _call.isMuted ? Icons.mic_off : Icons.mic, label: 'Micrófono', onTap: _call.toggleMicrophone),
            if (widget.video) ...[
              const SizedBox(width: 18),
              _Control(icon: _call.isCameraOff ? Icons.videocam_off : Icons.videocam, label: 'Cámara', onTap: _call.toggleCamera),
              const SizedBox(width: 18),
              _Control(icon: Icons.cameraswitch, label: 'Girar', onTap: _call.switchCamera),
            ],
            const SizedBox(width: 18),
            _Control(icon: _call.isSpeaker ? Icons.volume_up : Icons.hearing, label: 'Altavoz', onTap: _call.toggleSpeaker),
            const SizedBox(width: 18),
            _Control(icon: Icons.call_end, label: 'Finalizar', color: const Color(0xFFE94255), onTap: () async { await _call.endCall(); if (mounted) Navigator.of(context).maybePop(); }),
          ])),
        ]),
      ),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({required this.icon, required this.label, required this.onTap, this.color = const Color(0xFF292C34)});
  final IconData icon; final String label; final VoidCallback onTap; final Color color;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    Material(color: color, shape: const CircleBorder(), child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 58, height: 58, child: Icon(icon, color: Colors.white, size: 25)))),
    const SizedBox(height: 8), Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
  ]);
}
