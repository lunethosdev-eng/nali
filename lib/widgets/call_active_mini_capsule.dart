import 'package:flutter/material.dart';

import '../screens/private_call_screen.dart';
import '../services/call_capsule_controller.dart';
import '../services/private_call_service.dart';

class CallActiveMiniCapsule extends StatefulWidget {
  const CallActiveMiniCapsule({super.key});

  @override
  State<CallActiveMiniCapsule> createState() => _CallActiveMiniCapsuleState();
}

class _CallActiveMiniCapsuleState extends State<CallActiveMiniCapsule> {
  @override
  void initState() {
    super.initState();
    CallCapsuleController.instance.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    CallCapsuleController.instance.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = CallCapsuleController.instance;
    final incoming = controller.incoming;
    final active = controller.active;
    final call = incoming ?? active;
    final isIncoming = incoming != null;
    return Positioned(
      right: 12,
      bottom: 82,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(.12, .12), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: call == null
            ? const SizedBox.shrink(key: ValueKey('no-active-call'))
            : Material(
                key: ValueKey('call-${call.callId}-${isIncoming ? 'incoming' : 'active'}'),
                color: const Color(0xff17191f).withOpacity(.97),
                elevation: 12,
                borderRadius: BorderRadius.circular(28),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white.withOpacity(.13)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Hero(
                      tag: callPeerHeroTag(call.callId),
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: const Color(0xff353945),
                        backgroundImage: call.avatarUrl == null || call.avatarUrl!.isEmpty
                            ? null : NetworkImage(call.avatarUrl!),
                        child: call.avatarUrl == null || call.avatarUrl!.isEmpty
                            ? const Icon(Icons.person_rounded, color: Colors.white70, size: 18)
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 108),
                        child: Text(call.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                      Text(
                        isIncoming ? '@${call.username}' :
                            PrivateCallService.instance.isConnected ? controller.elapsedLabel : 'Conectando…',
                        style: const TextStyle(color: Colors.white70, fontSize: 10),
                      ),
                    ]),
                    const SizedBox(width: 8),
                    if (isIncoming) ...[
                      _roundAction(Icons.call_end_rounded, const Color(0xffe94357), () async {
                        try {
                          await PrivateCallService.instance.declineIncoming(callId: call.callId);
                        } finally {
                          CallCapsuleController.instance.clearIncoming(call.callId);
                        }
                      }),
                      const SizedBox(width: 6),
                      _roundAction(call.video ? Icons.videocam_rounded : Icons.call_rounded,
                        const Color(0xff25b86a), () async {
                          try {
                            await PrivateCallService.instance.answerIncoming(callId: call.callId);
                            CallCapsuleController.instance.setActive(call);
                            if (!context.mounted) return;
                            await Navigator.of(context).push(privateCallRoute(
                              peerName: call.displayName,
                              peerAvatar: call.avatarUrl,
                              video: call.video,
                            ));
                          } catch (e) {
                            CallCapsuleController.instance.clearIncoming(call.callId);
                          }
                        }),
                    ] else ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.of(context).push(privateCallRoute(
                          peerName: call.displayName,
                          peerAvatar: call.avatarUrl,
                          video: call.video,
                        )),
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(Icons.open_in_full_rounded, color: Colors.white70, size: 17),
                        ),
                      ),
                      _roundAction(Icons.call_end_rounded, const Color(0xffe94357),
                        () => PrivateCallService.instance.endCall()),
                    ],
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _roundAction(IconData icon, Color color, VoidCallback onTap) => Material(
    color: color,
    shape: const CircleBorder(),
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(width: 32, height: 32, child: Icon(icon, color: Colors.white, size: 17)),
    ),
  );
}
