import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const musicChannel = MethodChannel('com.dudozi.teumview/music');

class MusicCard extends StatefulWidget {
  const MusicCard({super.key, required this.active, this.design = 'minimal'});
  final bool active;
  final String design;
  @override
  State<MusicCard> createState() => _MusicCardState();
}

class _MusicCardState extends State<MusicCard> with WidgetsBindingObserver {
  Map snapshot = const {};
  Timer? timer;
  int generation = 0;
  bool visible = false, resumed = true;
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    resumed = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TickerMode.of(context);
    if (visible != next) {
      visible = next;
      restart();
    }
  }

  @override
  void didUpdateWidget(MusicCard old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    resumed = state == AppLifecycleState.resumed;
    setState(restart);
  }

  void restart() {
    timer?.cancel();
    final epoch = ++generation;
    snapshot = const {};
    if (widget.active && android && visible && resumed)
      unawaited(refresh(epoch));
  }

  Future<void> refresh(int epoch) async {
    Map data;
    try {
      data = await musicChannel.invokeMapMethod('snapshot') ?? {};
    } on PlatformException {
      data = {'status': 'unavailable'};
    } on MissingPluginException {
      data = {'status': 'unavailable'};
    }
    if (!mounted || epoch != generation) return;
    setState(() => snapshot = data);
    timer = Timer(const Duration(seconds: 5), () => refresh(epoch));
  }

  Future<void> command(String action) async {
    final epoch = generation;
    try {
      if (action == 'settings') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('음악 앱 연결'),
            content: const Text(
              'Android의 알림 접근을 허용하면 현재 곡과 재생 버튼을 표시할 수 있어요. 음악 카드는 곡 정보를 기기에 저장하지 않아요.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('설정 열기'),
              ),
            ],
          ),
        );
        if (ok == true && mounted && epoch == generation)
          await musicChannel.invokeMethod('settings');
      } else {
        await musicChannel.invokeMethod('command', {
          'app': snapshot['app'],
          'action': action,
        });
      }
    } on PlatformException {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('음악 앱과 연결할 수 없어요.')));
    }
    if (mounted && epoch == generation) restart();
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _disc(BuildContext context, {required bool playing}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colors.onSurface.withValues(alpha: .35)),
      ),
      child: Center(
          child: Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: colors.onSurface.withValues(alpha: .2)),
        ),
        child: Center(
            child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: playing
                ? colors.primary
                : colors.onSurface.withValues(alpha: .35),
          ),
        )),
      )),
    );
  }

  Widget _bars(BuildContext context, {required bool playing}) {
    final colors = Theme.of(context).colorScheme;
    const heights = [14.0, 28.0, 42.0, 24.0, 36.0, 18.0, 30.0];
    return SizedBox(
      height: 46,
      child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < heights.length; i++)
              Container(
                width: 4,
                height: playing ? heights[i] : 10,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: i == 2 && playing
                      ? colors.primary
                      : colors.onSurface.withValues(alpha: playing ? .75 : .3),
                ),
              ),
          ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = snapshot['status'];
    final playing = snapshot['playing'] == true;
    final title = snapshot['title'];
    Widget control(String action, String label, IconData icon) => action ==
            'toggle'
        ? IconButton.filled(
            tooltip: label,
            style: IconButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.surface,
            ),
            icon: Icon(icon),
            onPressed: snapshot[action] == true ? () => command(action) : null,
          )
        : IconButton(
            tooltip: label,
            icon: Icon(icon),
            onPressed: snapshot[action] == true ? () => command(action) : null,
          );
    final message = !widget.active
        ? '음악'
        : !android
            ? 'Android에서 사용 가능'
            : switch (status) {
                'permission' => '음악 앱 연결',
                'empty' => '음악 앱에서 재생해 주세요',
                'locked' => '잠금 중',
                'unavailable' => '음악 앱 확인 불가',
                _ => '음악 확인 중',
              };
    if (status != 'ready')
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.design == 'disc') ...[
              _disc(context, playing: false),
              const SizedBox(height: 14),
            ] else if (widget.design == 'bars') ...[
              _bars(context, playing: false),
              const SizedBox(height: 14),
            ],
            status == 'permission'
                ? TextButton.icon(
                    onPressed: () => command('settings'),
                    icon: const Icon(Icons.music_note),
                    label: Text(message),
                  )
                : Text(message,
                    style: TextStyle(
                        fontSize: widget.design == 'minimal' ? 30 : 16,
                        fontWeight: FontWeight.w300)),
          ]),
        ),
      );
    return LayoutBuilder(
      builder: (context, box) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: box.maxWidth.clamp(156.0, 420.0).toDouble(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.primary),
                  ),
                  const SizedBox(width: 7),
                  Icon(Icons.music_note_outlined,
                      size: 15,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Text('음악',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
                const SizedBox(height: 10),
                if (widget.design == 'disc') ...[
                  Center(child: _disc(context, playing: playing)),
                  const SizedBox(height: 14),
                ] else if (widget.design == 'bars') ...[
                  Center(child: _bars(context, playing: playing)),
                  const SizedBox(height: 10),
                ],
                Text(
                  title is String && title.isNotEmpty ? title : '재생 정보 없음',
                  textAlign: widget.design == 'minimal'
                      ? TextAlign.start
                      : TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: widget.design == 'minimal' ? 31 : 22,
                      height: 1.15,
                      letterSpacing: -0.4,
                      fontWeight: FontWeight.w300,
                      color: Theme.of(context).colorScheme.onSurface),
                ),
                if (snapshot['artist'] is String)
                  Text(
                    snapshot['artist'],
                    textAlign: widget.design == 'minimal'
                        ? TextAlign.start
                        : TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: widget.design == 'minimal'
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    control('previous', '이전 곡', Icons.skip_previous),
                    control(
                      'toggle',
                      playing ? '일시정지' : '재생',
                      playing ? Icons.pause : Icons.play_arrow,
                    ),
                    control('next', '다음 곡', Icons.skip_next),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
