import 'package:flutter/material.dart';

import 'timer_alert.dart';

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

class FocusFace extends StatefulWidget {
  const FocusFace({
    super.key,
    required this.clock,
    required this.now,
    required this.design,
    required this.save,
    this.onFinished,
  });
  final FocusClock clock;
  final DateTime now;
  final String design;
  final void Function(String)? save;

  /// Called once when a running timer completes on screen (focus
  /// stats recording); not called for already-finished timers.
  final VoidCallback? onFinished;
  @override
  State<FocusFace> createState() => _FocusFaceState();
}

class _FocusFaceState extends State<FocusFace> {
  final watcher = TimerFinishWatcher();

  @override
  Widget build(BuildContext context) {
    final clock = widget.clock, now = widget.now;
    final design = widget.design, save = widget.save;
    if (watcher.check(clock.end, now)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          fireTimerFinish(context, '집중 타이머');
          widget.onFinished?.call();
        }
      });
    }
    final left = clock.seconds(now), running = clock.end > 0 && left > 0;
    final finished = clock.end > 0 && left == 0;
    final time = "${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}";
    final ratio = left / FocusClock.duration;
    final digits = FittedBox(
        child: Text(time,
            maxLines: 1,
            style: TextStyle(
                color: finished ? Theme.of(context).colorScheme.primary : null,
                fontFamily: 'DeskLight',
                fontWeight: FontWeight.w300,
                fontSize: 80,
                height: 1.05,
                fontFeatures: [FontFeature.tabularFigures()])));
    void toggle() => save?.call(clock.toggle(DateTime.now()));
    Future<void> showControls() async {
      final choice = await showModalBottomSheet<bool>(
          context: context,
          builder: (ctx) => SafeArea(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                    leading: Icon(running ? Icons.pause : Icons.play_arrow),
                    title: Text(running ? '일시정지' : '시작'),
                    onTap: () => Navigator.pop(ctx, true)),
                ListTile(
                    leading: const Icon(Icons.replay),
                    title: const Text('25분으로 초기화'),
                    onTap: () => Navigator.pop(ctx, false)),
              ])));
      if (choice == null || !context.mounted) return;
      if (choice) {
        toggle();
      } else {
        save?.call('');
      }
    }

    return LayoutBuilder(builder: (context, space) {
      final compact = space.maxHeight < 92 || space.maxWidth < 100;
      final studio = design == 'studio';
      final deck = design == 'deck';
      final roomForTitle = space.maxHeight >= 98;
      if (studio &&
          space.maxHeight >= 66 &&
          space.maxWidth >= 196 &&
          MediaQuery.textScalerOf(context).scale(14) <= 19) {
        final theme = Theme.of(context);
        final ink = theme.colorScheme.onSurface;
        final accent = theme.colorScheme.primary;
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (roomForTitle)
                  Row(children: [
                    Icon(Icons.timelapse_outlined, size: 16, color: accent),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('집중 타이머',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge)),
                  ]),
                if (roomForTitle) const SizedBox(height: 3),
                Expanded(
                    child: Row(children: [
                  Expanded(
                      child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(time,
                                style: TextStyle(
                                    color: ink,
                                    fontSize: 52,
                                    height: 1.05,
                                    fontFamily: 'DeskLight',
                                    fontWeight: FontWeight.w300,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ])),
                          ))),
                  if (save != null) ...[
                    IconButton(
                        tooltip: '25분으로 초기화',
                        onPressed: () => save(''),
                        constraints: const BoxConstraints.tightFor(
                            width: 48, height: 48),
                        icon: Icon(Icons.replay,
                            size: 20, color: ink.withAlpha(180))),
                    IconButton.filled(
                        tooltip: running ? '일시정지' : '시작',
                        onPressed: toggle,
                        style: IconButton.styleFrom(
                            minimumSize: const Size.square(48),
                            backgroundColor: accent,
                            foregroundColor: theme.colorScheme.surface),
                        icon: Icon(running ? Icons.pause : Icons.play_arrow,
                            size: 22)),
                  ],
                ])),
                SizedBox(height: roomForTitle ? 6 : 4),
                ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                        minHeight: 4,
                        value: ratio,
                        color: accent,
                        backgroundColor: ink.withAlpha(38))),
                const SizedBox(height: 5),
              ],
            ));
      }
      final accent = Theme.of(context).colorScheme.primary;
      Widget flipLeaf(String digits) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Theme.of(context).colorScheme.surface,
                    Color.alphaBlend(Colors.black.withAlpha(50),
                        Theme.of(context).colorScheme.surface)
                  ],
                  stops: const [
                    0,
                    .502
                  ]),
              border: Border.all(color: accent.withAlpha(90)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(digits,
                maxLines: 1,
                style: TextStyle(
                    fontSize: 56,
                    height: 1.1,
                    fontWeight: FontWeight.w400,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          );
      final flipFace = FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            flipLeaf((left ~/ 60).toString().padLeft(2, '0')),
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(':',
                    style: TextStyle(
                        fontSize: 40,
                        height: 1,
                        color: accent,
                        fontWeight: FontWeight.w300))),
            flipLeaf((left % 60).toString().padLeft(2, '0')),
          ]));
      final face = design == 'flip'
          ? Center(child: flipFace)
          : design == 'ring'
              ? Padding(
                  padding: const EdgeInsets.all(3),
                  child: AspectRatio(
                      aspectRatio: 1,
                      child: Stack(fit: StackFit.expand, children: [
                        CircularProgressIndicator(
                            value: ratio,
                            color: Theme.of(context).colorScheme.primary,
                            strokeWidth: 5,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withAlpha(38)),
                        FractionallySizedBox(
                            widthFactor: .74, heightFactor: .55, child: digits),
                      ])))
              : digits;
      final body = Column(children: [
        if (finished)
          Text('완료',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600)),
        if (deck && !compact)
          Align(
            alignment: Alignment.centerLeft,
            child:
                Text('집중 타이머', style: Theme.of(context).textTheme.labelMedium),
          ),
        Expanded(
            child: Padding(
                padding: EdgeInsets.symmetric(horizontal: space.maxWidth * .04),
                child: FractionallySizedBox(
                    widthFactor: .92,
                    heightFactor: .86,
                    child: design == 'ring' || design == 'flip'
                        ? Center(child: face)
                        : face))),
        if (design == 'dots' && space.maxHeight >= 38)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < 12; i++)
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < (ratio * 12).ceil()
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurface.withAlpha(38),
                  ),
                ),
            ]),
          ),
        if ((design == 'track' || deck || studio) && space.maxHeight >= 38)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: LinearProgressIndicator(
                value: ratio,
                color: Theme.of(context).colorScheme.primary,
                backgroundColor:
                    Theme.of(context).colorScheme.onSurface.withAlpha(38),
              )),
        if (save != null && !compact)
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(
                constraints:
                    const BoxConstraints.tightFor(width: 48, height: 48),
                tooltip: running ? '일시정지' : '시작',
                icon: Icon(running ? Icons.pause : Icons.play_arrow),
                onPressed: toggle),
            IconButton(
                constraints:
                    const BoxConstraints.tightFor(width: 48, height: 48),
                tooltip: '25분으로 초기화',
                icon: const Icon(Icons.replay),
                onPressed: () => save('')),
          ]),
      ]);
      if (!compact || save == null) return body;
      return Stack(children: [
        Semantics(
            button: true,
            label: '타이머 조작',
            child: InkWell(onTap: showControls, child: body)),
        // Wide-but-short cards still get a real play/pause control.
        if (space.maxWidth > 110)
          Positioned(
            right: 0,
            bottom: 0,
            child: IconButton(
              tooltip: running ? '일시정지' : '시작',
              icon: Icon(running ? Icons.pause : Icons.play_arrow),
              onPressed: toggle,
            ),
          ),
      ]);
    });
  }
}
