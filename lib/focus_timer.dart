import 'package:flutter/material.dart';

class FocusClock {
  const FocusClock(this.value);
  final String value;
  static const duration = 25 * 60;
  int get end =>
      value.startsWith('end:') ? int.tryParse(value.substring(4)) ?? 0 : 0;
  int seconds(DateTime now) => end > 0
      ? ((end - now.millisecondsSinceEpoch) / 1000)
            .ceil()
            .clamp(0, duration)
            .toInt()
      : value.startsWith('left:')
      ? (int.tryParse(value.substring(5)) ?? duration)
            .clamp(0, duration)
            .toInt()
      : duration;
  String toggle(DateTime now) {
    final left = seconds(now);
    if (end > 0 && left > 0) return 'left:$left';
    return 'end:${now.millisecondsSinceEpoch + (left == 0 ? duration : left) * 1000}';
  }
}

class FocusFace extends StatelessWidget {
  const FocusFace({
    super.key,
    required this.clock,
    required this.now,
    required this.design,
    required this.save,
  });
  final FocusClock clock;
  final DateTime now;
  final String design;
  final void Function(String)? save;
  @override
  Widget build(BuildContext context) {
    final left = clock.seconds(now), running = clock.end > 0 && left > 0;
    final digits = Text(
      "${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}",
      style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w300),
    );
    final ratio = left / FocusClock.duration;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (design == 'ring')
            SizedBox.square(
              dimension: 128,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(value: ratio),
                  Center(child: digits),
                ],
              ),
            )
          else
            digits,
          if (design == 'track')
            SizedBox(width: 128, child: LinearProgressIndicator(value: ratio)),
          if (save != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: running ? '일시정지' : '시작',
                  icon: Icon(running ? Icons.pause : Icons.play_arrow),
                  onPressed: () => save!(clock.toggle(DateTime.now())),
                ),
                IconButton(
                  tooltip: '25분으로 초기화',
                  icon: const Icon(Icons.replay),
                  onPressed: () => save!(''),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
