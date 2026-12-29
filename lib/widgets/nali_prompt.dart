import 'dart:ui';
import 'package:flutter/material.dart';

/// Diálogo de texto propio de Nali (vidrio), en lugar de AlertDialog.
Future<String?> naliPrompt(
  BuildContext context, {
  required String title,
  String initial = '',
  required String cancel,
  required String save,
}) {
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: cancel,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 320),
    transitionBuilder: (_, a, __, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: 0.88, end: 1.0).animate(
            CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
        child: child,
      ),
    ),
    pageBuilder: (ctx, _, __) {
      void submit() => Navigator.pop(ctx, controller.text.trim());
      Widget button(String label, Color color, VoidCallback onTap) => Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(99)),
                child: Text(label,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ),
          );
      return AnimatedPadding(
        duration: const Duration(milliseconds: 200),
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Material(
                    color: const Color(0xCC1C1C20),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(32),
                      side: const BorderSide(color: Color(0x33FFFFFF)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(title,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(height: 16),
                        TextField(
                          controller: controller,
                          autofocus: true,
                          textAlign: TextAlign.center,
                          cursorColor: const Color(0xFFFC3C44),
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.white10,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: (_) => submit(),
                        ),
                        const SizedBox(height: 18),
                        Row(children: [
                          button(cancel, Colors.white12, () => Navigator.pop(ctx)),
                          const SizedBox(width: 10),
                          button(save, const Color(0xFFFC3C44), submit),
                        ]),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
