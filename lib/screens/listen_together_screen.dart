import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:nali/services/listen_together_service.dart';
import 'package:nali/services/voice_peer_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';

/// Escuchar juntos — UI rediseñada (sala, peers, chat local, mic opt-in).
class ListenTogetherScreen extends StatefulWidget {
  const ListenTogetherScreen({super.key});

  @override
  State<ListenTogetherScreen> createState() => _ListenTogetherScreenState();
}

class _ListenTogetherScreenState extends State<ListenTogetherScreen> {
  final _codeCtrl = TextEditingController();
  final _chatCtrl = TextEditingController();
  final List<_ChatLine> _chat = [];
  bool _micOn = false;
  bool _speaking = false;
  Color _speakColor = const Color(0xfffc3c44);

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void dispose() {
    _codeCtrl.dispose();
    _chatCtrl.dispose();
    super.dispose();
  }

  void _sendChat() {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    final svc = ListenTogetherService.instance;
    svc.sendChat(text);
    setState(() {
      _chat.add(_ChatLine(me: true, text: text, at: DateTime.now()));
      _chatCtrl.clear();
    });
  }

  @override
  void initState() {
    super.initState();
    final svc = ListenTogetherService.instance;
    svc.onChatMessage = (data) {
      if (!mounted) return;
      final text = (data['text'] ?? '').toString();
      if (text.isEmpty) return;
      setState(() {
        _chat.add(_ChatLine(me: false, text: text, at: DateTime.now()));
      });
    };
  }

  @override
  Widget build(BuildContext context) {
    final svc = ListenTogetherService.instance;
    final pc = PlayerController.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([svc, pc]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: const Color(0xFF0C0C0E),
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.arrow_back_rounded,
                            color: Colors.white),
                      ),
                      Expanded(
                        child: Text(
                          t('Escuchar juntos', 'Listen together'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (svc.active)
                        TextButton(
                          onPressed: () async {
                            await svc.leave();
                            if (mounted) setState(() => _chat.clear());
                          },
                          child: Text(t('Salir', 'Leave'),
                              style: const TextStyle(color: Color(0xfffc3c44))),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      if (!svc.active) ...[
                        LiquidGlass(
                          borderRadius: BorderRadius.circular(22),
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                t(
                                  'Crea una sala y comparte el código. Quien se una sigue tu canción y posición en tiempo real.',
                                  'Create a room and share the code. Guests follow your track and position in realtime.',
                                ),
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.62),
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 18),
                              FilledButton.icon(
                                onPressed: () async {
                                  HapticFeedback.mediumImpact();
                                  final code = await svc.host();
                                  if (code != null && mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(t(
                                              'Sala $code lista',
                                              'Room $code ready'))),
                                    );
                                  }
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xfffc3c44),
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14)),
                                ),
                                icon: const Icon(Icons.podcasts_rounded),
                                label: Text(t('Crear sala (host)', 'Create room (host)'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                              ),
                              const SizedBox(height: 18),
                              Text(t('O únete con código', 'Or join with a code'),
                                  style: TextStyle(
                                      color: Colors.white.withOpacity(0.5),
                                      fontSize: 13)),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _codeCtrl,
                                      textCapitalization:
                                          TextCapitalization.characters,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          letterSpacing: 2,
                                          fontWeight: FontWeight.w700),
                                      decoration: InputDecoration(
                                        hintText: 'ABC123',
                                        hintStyle: TextStyle(
                                            color:
                                                Colors.white.withOpacity(0.25)),
                                        filled: true,
                                        fillColor:
                                            Colors.white.withOpacity(0.06),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          borderSide: BorderSide.none,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  FilledButton(
                                    onPressed: () async {
                                      HapticFeedback.selectionClick();
                                      final ok =
                                          await svc.join(_codeCtrl.text);
                                      if (!ok && mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(SnackBar(
                                                content: Text(svc.lastError ??
                                                    'Error')));
                                      }
                                    },
                                    style: FilledButton.styleFrom(
                                      backgroundColor:
                                          Colors.white.withOpacity(0.12),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 18, vertical: 14),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14)),
                                    ),
                                    child: Text(t('Entrar', 'Join')),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        // Active room card
                        LiquidGlass(
                          borderRadius: BorderRadius.circular(22),
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              Text(
                                t('Código de sala', 'Room code'),
                                style: TextStyle(
                                    color: Colors.white.withOpacity(0.45),
                                    fontSize: 12,
                                    letterSpacing: 1.2),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    svc.roomCode ?? '------',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 34,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 4,
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: () {
                                      Clipboard.setData(ClipboardData(
                                          text: svc.roomCode ?? ''));
                                      HapticFeedback.lightImpact();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text(t('Copiado',
                                                  'Copied'))));
                                    },
                                    icon: const Icon(Icons.copy_rounded,
                                        color: Colors.white70, size: 20),
                                  ),
                                ],
                              ),
                              Text(
                                svc.isHost
                                    ? t('Eres el host', 'You are the host')
                                    : t('Eres invitado', 'You are a guest'),
                                style: const TextStyle(
                                  color: Color(0xfffc3c44),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 16),
                              // Now playing
                              if (pc.current != null)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 280),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.06),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: (_micOn && _speaking)
                                          ? _speakColor
                                          : Colors.white.withOpacity(0.06),
                                      width: (_micOn && _speaking) ? 2 : 1,
                                    ),
                                    boxShadow: (_micOn && _speaking)
                                        ? [
                                            BoxShadow(
                                              color: _speakColor.withOpacity(0.45),
                                              blurRadius: 18,
                                              spreadRadius: 1,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: SizedBox(
                                          width: 48,
                                          height: 48,
                                          child: (pc.current?['cover_url']
                                                          ?.toString() ??
                                                      '')
                                                  .startsWith('http')
                                              ? Image.network(
                                                  pc.current!['cover_url']
                                                      .toString(),
                                                  fit: BoxFit.cover,
                                                )
                                              : const ColoredBox(
                                                  color: Color(0xFF2A2A2E)),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              (pc.current?['title'] ?? '')
                                                  .toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700),
                                            ),
                                            Text(
                                              (pc.current?['artist'] ?? '')
                                                  .toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  color: Colors.white
                                                      .withOpacity(0.55),
                                                  fontSize: 12),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        pc.isPlaying
                                            ? Icons.equalizer_rounded
                                            : Icons.pause_rounded,
                                        color: const Color(0xfffc3c44),
                                      ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 14),
                              ...svc.peers.map(
                                (p) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.headphones_rounded,
                                      color: Colors.white70),
                                  title: Text(p,
                                      style:
                                          const TextStyle(color: Colors.white)),
                                ),
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(t('Sesión dual (beta)', 'Dual session (beta)'),
                                    style: const TextStyle(color: Colors.white)),
                                subtitle: Text(
                                  t(
                                    'Marca la sesión para dos pares de audífonos / amigos en el mismo dispositivo.',
                                    'Mark the session for two headphone pairs / friends on the same device.',
                                  ),
                                  style: TextStyle(
                                      color: Colors.white.withOpacity(0.5),
                                      fontSize: 12),
                                ),
                                value: svc.dualSession,
                                activeColor: const Color(0xfffc3c44),
                                onChanged: svc.setDualSession,
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(t('Micrófono (voz)', 'Microphone (voice)'),
                                    style: const TextStyle(color: Colors.white)),
                                subtitle: Text(
                                  t(
                                    'Prepárate para hablar en la sala. Requiere permiso del sistema (Android / navegador).',
                                    'Ready to talk in the room. Needs system permission (Android / browser).',
                                  ),
                                  style: TextStyle(
                                      color: Colors.white.withOpacity(0.5),
                                      fontSize: 12),
                                ),
                                value: _micOn,
                                activeColor: const Color(0xfffc3c44),
                                onChanged: (v) async {
                                  final voice = VoicePeerService.instance;
                                  if (v) {
                                    await voice.start(
                                      asHost: ListenTogetherService.instance.isHost,
                                    );
                                    if (voice.lastError != null) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text(voice.lastError!)),
                                        );
                                      }
                                      setState(() {
                                      _micOn = false;
                                      _speaking = false;
                                    });
                                      return;
                                    }
                                    setState(() {
                                      _micOn = true;
                                      _speaking = true;
                                      final hues = [0xfffc3c44, 0xff5B8CFF, 0xff7ED9A0, 0xffE5C17A, 0xffC77DFF];
                                      _speakColor = Color(hues[DateTime.now().millisecond % hues.length]);
                                    });
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(t(
                                            'Voz WebRTC activa. El otro dispositivo debe activar el mic en la misma sala.',
                                            'WebRTC voice on. The other device must enable mic in the same room.',
                                          )),
                                        ),
                                      );
                                    }
                                  } else {
                                    await voice.stop();
                                    setState(() {
                                      _micOn = false;
                                      _speaking = false;
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(t('Chat de la sala', 'Room chat'),
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 16)),
                        const SizedBox(height: 8),
                        LiquidGlass(
                          borderRadius: BorderRadius.circular(18),
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              SizedBox(
                                height: 180,
                                child: _chat.isEmpty
                                    ? Center(
                                        child: Text(
                                          t(
                                            'Aún no hay mensajes. Di hola 👋',
                                            'No messages yet. Say hi 👋',
                                          ),
                                          style: TextStyle(
                                              color:
                                                  Colors.white.withOpacity(0.4)),
                                        ),
                                      )
                                    : ListView.builder(
                                        itemCount: _chat.length,
                                        itemBuilder: (_, i) {
                                          final m = _chat[i];
                                          return Align(
                                            alignment: m.me
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                            child: Container(
                                              margin: const EdgeInsets.symmetric(
                                                  vertical: 4),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 8),
                                              decoration: BoxDecoration(
                                                color: m.me
                                                    ? const Color(0xfffc3c44)
                                                        .withOpacity(0.85)
                                                    : Colors.white
                                                        .withOpacity(0.08),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Text(m.text,
                                                  style: const TextStyle(
                                                      color: Colors.white)),
                                            ),
                                          );
                                        },
                                      ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _chatCtrl,
                                      style:
                                          const TextStyle(color: Colors.white),
                                      onSubmitted: (_) => _sendChat(),
                                      decoration: InputDecoration(
                                        hintText: t('Mensaje…', 'Message…'),
                                        hintStyle: TextStyle(
                                            color:
                                                Colors.white.withOpacity(0.3)),
                                        filled: true,
                                        fillColor:
                                            Colors.white.withOpacity(0.06),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          borderSide: BorderSide.none,
                                        ),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filled(
                                    onPressed: _sendChat,
                                    style: IconButton.styleFrom(
                                      backgroundColor:
                                          const Color(0xfffc3c44),
                                    ),
                                    icon: const Icon(Icons.send_rounded,
                                        color: Colors.white, size: 20),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (svc.lastError != null) ...[
                        const SizedBox(height: 12),
                        Text(svc.lastError!,
                            style: const TextStyle(color: Colors.orangeAccent)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ChatLine {
  final bool me;
  final String text;
  final DateTime at;
  _ChatLine({required this.me, required this.text, required this.at});
}
