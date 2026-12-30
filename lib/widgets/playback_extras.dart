import 'package:flutter/material.dart';
import 'package:nali/services/player_controller.dart';

/// Velocidad y temporizador de apagado.
class NaliPlaybackExtras extends StatelessWidget {
  const NaliPlaybackExtras({super.key});

  Widget _row<T>(String title, List<(T, String)> options, T selected, ValueChanged<T> onPick) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 16)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (value, label) in options)
              ChoiceChip(
                label: Text(label),
                selected: selected == value,
                showCheckmark: false,
                selectedColor: const Color(0xfffc3c44),
                backgroundColor: Colors.white10,
                side: BorderSide.none,
                labelStyle: const TextStyle(color: Colors.white),
                onSelected: (_) => onPick(value),
              ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final pc = PlayerController.instance;
    return AnimatedBuilder(
      animation: pc,
      builder: (context, _) {
        final end = pc.sleepAt;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _row<double>('Velocidad', const [(0.75, '0.75x'), (1.0, 'Normal'), (1.25, '1.25x'), (1.5, '1.5x')], pc.speed, pc.setSpeed),
          _row<int>(
            end == null ? 'Temporizador de apagado' : 'Se pausa a las ${TimeOfDay.fromDateTime(end).format(context)}',
            const [(0, 'No'), (15, '15 min'), (30, '30 min'), (60, '1 h')],
            pc.sleepMinutes,
            pc.setSleepTimer,
          ),
        ]);
      },
    );
  }
}
