import 'package:flutter/material.dart';

import '../services/call_capsule_controller.dart';

class CallMessageToastOverlay extends StatefulWidget {
  const CallMessageToastOverlay({super.key});

  @override
  State<CallMessageToastOverlay> createState() => _CallMessageToastOverlayState();
}

class _CallMessageToastOverlayState extends State<CallMessageToastOverlay> {
  final TextEditingController _reply = TextEditingController();
  bool _replyOpen = false;

  @override
  void initState() {
    super.initState();
    CallCapsuleController.instance.addListener(_refresh);
  }

  void _refresh() {
    if (!mounted) return;
    if (CallCapsuleController.instance.messagePreview == null) {
      _replyOpen = false;
      _reply.clear();
    }
    setState(() {});
  }

  @override
  void dispose() {
    CallCapsuleController.instance.removeListener(_refresh);
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _reply.text;
    if (text.trim().isEmpty) return;
    try {
      await CallCapsuleController.instance.sendQuickReply(text);
      _reply.clear();
      if (mounted) setState(() => _replyOpen = false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo responder: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = CallCapsuleController.instance.messagePreview;
    if (message == null) return const SizedBox.shrink();
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 62,
      left: 12,
      right: 12,
      child: SafeArea(
        bottom: false,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, -.18), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          child: Material(
            key: ValueKey('${message.conversationId}-${message.senderId}-${message.body}'),
            color: const Color(0xff20232b),
            elevation: 14,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withOpacity(.12)),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: const Color(0xff353945),
                    backgroundImage: message.avatarUrl == null || message.avatarUrl!.isEmpty
                        ? null : NetworkImage(message.avatarUrl!),
                    child: message.avatarUrl == null || message.avatarUrl!.isEmpty
                        ? const Icon(Icons.chat_bubble_rounded, color: Colors.white70, size: 17)
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(message.senderName, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                      Text(message.body, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  )),
                  IconButton(
                    tooltip: 'Cerrar',
                    visualDensity: VisualDensity.compact,
                    onPressed: CallCapsuleController.instance.dismissMessage,
                    icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 18),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _replyOpen = !_replyOpen;
                      if (_replyOpen) CallCapsuleController.instance.holdMessageVisible();
                      else CallCapsuleController.instance.resumeMessageExpiry();
                    }),
                    child: Text(_replyOpen ? 'Ocultar' : 'Responder',
                      style: const TextStyle(color: Color(0xffa9b7ff), fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ]),
                if (_replyOpen) Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Expanded(child: TextField(
                      controller: _reply,
                      autofocus: true,
                      minLines: 1,
                      maxLines: 3,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Escribe una respuesta…',
                        hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                        filled: true,
                        fillColor: Colors.white.withOpacity(.06),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                      ),
                      onSubmitted: (_) => _send(),
                    )),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: CallCapsuleController.instance.replySending ? null : _send,
                      icon: CallCapsuleController.instance.replySending
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send_rounded, size: 18),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}


