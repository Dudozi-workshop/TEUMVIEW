import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'calendar_widgets.dart';
import 'google_calendar_service.dart';
import 'skin.dart';

/// Choices collected by onboarding. Applied by the caller; reopening
/// onboarding from settings never resets existing boards or data.
class OnboardingResult {
  const OnboardingResult({required this.template, required this.dock, required this.awake, required this.accent, required this.mode});
  final String template; // 'daily' | 'work'
  final String dock; // 'landscape' | 'portrait'
  final bool awake;
  final AccentTheme accent;
  final SkinMode mode;
}

/// Four-step first-run flow with a live preview: every choice (template,
/// dock orientation, calendar connection, accent, light/dark/auto,
/// screen-on) is reflected in the miniature panel above the choices
/// immediately, so the result is visible before finishing.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.prefs,
    required this.initialAccent,
    required this.initialMode,
    required this.initialAwake,
    this.onAccentChanged,
    this.onModeChanged,
    this.onFinished,
    this.now,
    this.initialBatteryLevel,
  });
  final SharedPreferences prefs;
  final AccentTheme initialAccent;
  final SkinMode initialMode;
  final bool initialAwake;

  /// Fixed clock for tests/previews; null uses the real current time.
  /// Without this the preview text (and its layout) depends on the
  /// host timezone and the moment the test happens to run.
  final DateTime? now;

  /// Fixed battery level for tests/previews; null reads the device.
  /// Without this the preview depends on the host platform plugin
  /// (e.g. UPower over DBus on Linux CI) answering at all.
  final int? initialBatteryLevel;
  final ValueChanged<AccentTheme>? onAccentChanged;
  final ValueChanged<SkinMode>? onModeChanged;
  /// When set (first-run home route), called instead of popping a result.
  final ValueChanged<OnboardingResult>? onFinished;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  int step = 0; // 0..3 steps, 4 completion
  String template = 'daily';
  String dock = 'landscape';
  late bool awake = widget.initialAwake;
  late AccentTheme accent = widget.initialAccent;
  late SkinMode mode = widget.initialMode;
  late int? batteryLevel = widget.initialBatteryLevel;

  @override
  void initState() {
    super.initState();
    if (widget.initialBatteryLevel == null) {
      Battery().batteryLevel.then((level) {
        if (mounted && level >= 0 && level <= 100) setState(() => batteryLevel = level);
      }).catchError((Object _) {});
    }
  }

  bool get calendarConnected =>
      CalendarService.instance.selected(widget.prefs).isNotEmpty;

  DateTime get now => widget.now ?? DateTime.now();
  String get timeLabel {
    final n = now;
    return '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  String get dateLabel {
    const days = ['월', '화', '수', '목', '금', '토', '일'];
    final n = now;
    return '${n.month}월 ${n.day}일 ${days[n.weekday - 1]}요일';
  }

  SkinStyle styleFor(BuildContext context) => SkinStyle.forMode(
        mode,
        accent,
        systemBrightness: MediaQuery.platformBrightnessOf(context),
      );

  void finish() {
    final result = OnboardingResult(template: template, dock: dock, awake: awake, accent: accent, mode: mode);
    if (widget.onFinished != null) {
      widget.onFinished!(result);
    } else {
      Navigator.pop(context, result);
    }
  }

  // ---- live preview -------------------------------------------------------

  Widget _previewCard(SkinStyle style, {required Widget child}) {
    final dark = style.brightness == Brightness.dark;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      // 2026-12-13: no card backgrounds, spacing and hairlines only.
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: (dark ? Colors.white : const Color(0xff14181f))
                .withValues(alpha: dark ? .12 : .10),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: child,
    );
  }

  Color _ink(SkinStyle style) =>
      style.brightness == Brightness.dark ? Colors.white : const Color(0xff14181f);
  Color _muted(SkinStyle style) => _ink(style).withValues(alpha: .55);

  Widget _clockText(SkinStyle style, double size) {
    final parts = timeLabel.split(':');
    final base = TextStyle(
      fontSize: size,
      height: 1.02,
      fontFamily: 'DeskLight',
      fontWeight: FontWeight.w300,
      letterSpacing: -size * .03,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return RichText(
      maxLines: 1,
      text: TextSpan(children: [
        TextSpan(text: parts[0], style: base.copyWith(color: _ink(style))),
        TextSpan(text: ':', style: base.copyWith(color: accent.color)),
        TextSpan(text: parts[1], style: base.copyWith(color: _ink(style))),
      ]),
    );
  }

  Widget _smallLabel(SkinStyle style, String text, {bool point = false}) => Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          height: 1.25,
          fontWeight: FontWeight.w500,
          color: point ? accent.color : _muted(style),
        ),
      );

  Widget _agendaLine(SkinStyle style) => Row(children: [
        Container(
          width: 3,
          height: 26,
          decoration: BoxDecoration(color: accent.color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            _smallLabel(style, '다음 일정', point: true),
            Text(
              calendarConnected ? '연결된 일정이 여기에 표시돼요' : '일정 · 연결하기',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _ink(style)),
            ),
          ]),
        ),
      ]);

  Widget _dailyPreview(SkinStyle style, bool wide) {
    final battery = batteryLevel == null ? '배터리 확인 중' : '배터리 $batteryLevel%';
    final clockBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _clockText(style, wide ? 64 : 58)),
        const SizedBox(height: 3),
        _smallLabel(style, '$dateLabel · $battery'),
      ],
    );
    final side = Column(children: [
      Expanded(child: _previewCard(style, child: Align(alignment: Alignment.centerLeft, child: _agendaLine(style)))),
      const SizedBox(height: 8),
      Expanded(
        child: Row(children: [
          Expanded(
            child: _previewCard(
              style,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.cloud_outlined, size: 15, color: accent.color),
                const SizedBox(height: 3),
                _smallLabel(style, '날씨 · 위치 설정'),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _previewCard(
              style,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                _smallLabel(style, '집중 타이머', point: true),
                Text('25:00', maxLines: 1, softWrap: false,
                    style: TextStyle(
                        fontSize: 19, height: 1.05, fontFamily: 'DeskLight', fontWeight: FontWeight.w300, color: _ink(style))),
              ]),
            ),
          ),
        ]),
      ),
    ]);
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(flex: 11, child: Padding(padding: const EdgeInsets.only(left: 4), child: clockBlock)),
        const SizedBox(width: 12),
        Expanded(flex: 10, child: side),
      ]);
    }
    return Column(children: [
      Align(alignment: Alignment.centerLeft, child: clockBlock),
      const SizedBox(height: 12),
      Expanded(child: side),
    ]);
  }

  Widget _workPreview(SkinStyle style, bool wide) {
    final agenda = _previewCard(
      style,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        _smallLabel(style, '다음 일정', point: true),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            calendarConnected ? '연결된 일정' : '일정 · 연결하기',
            style: TextStyle(fontSize: 22, height: 1.08, fontWeight: FontWeight.w300, color: _ink(style)),
          ),
        ),
        const SizedBox(height: 2),
        _smallLabel(style, '$dateLabel · ${batteryLevel == null ? '배터리 확인 중' : '배터리 $batteryLevel%'}'),
      ]),
    );
    final memo = _previewCard(
      style,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        _smallLabel(style, '메모', point: true),
        const SizedBox(height: 1),
        Text('메모 없음', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: _muted(style))),
      ]),
    );
    final tasks = _previewCard(
      style,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _smallLabel(style, '할 일 0/0', point: true),
        const SizedBox(height: 7),
        Row(children: [
          Icon(Icons.check_box_outline_blank, size: 16, color: _muted(style)),
          const SizedBox(width: 7),
          Expanded(child: Text('할 일 없음', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: _muted(style)))),
        ]),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: 0,
            minHeight: 3,
            color: accent.color,
            backgroundColor: _ink(style).withValues(alpha: .14),
          ),
        ),
      ]),
    );
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          flex: 12,
          child: Column(children: [
            Expanded(flex: 3, child: agenda),
            const SizedBox(height: 8),
            Expanded(flex: 2, child: memo),
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(flex: 9, child: tasks),
      ]);
    }
    return Column(children: [
      Expanded(flex: 4, child: agenda),
      const SizedBox(height: 8),
      Expanded(flex: 3, child: memo),
      const SizedBox(height: 8),
      Expanded(flex: 4, child: tasks),
    ]);
  }

  /// The miniature panel. Rebuilds on every choice; colors animate,
  /// layout switches between the daily Desk and work Planner arrangements
  /// and between landscape/portrait proportions.
  Widget _preview(BuildContext context, {required bool completion}) {
    final style = styleFor(context);
    final wide = dock == 'landscape';
    final resolvedMode = mode == SkinMode.auto
        ? '자동 · ${style.brightness == Brightness.dark ? '다크' : '라이트'}'
        : mode.label;
    final semantics = '미리보기: ${template == 'daily' ? '일상' : '작업'} 템플릿, '
        '${wide ? '가로' : '세로'} 거치, ${accent.label} 포인트, $resolvedMode 모드, '
        '화면 켜두기 ${awake ? '켜짐' : '꺼짐'}, 캘린더 ${calendarConnected ? '연결됨' : '연결 안 됨'}';
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: semantics,
      child: LayoutBuilder(builder: (context, constraints) {
        final targetWidth = wide ? constraints.maxWidth : 240.0;
        final screenHeight = MediaQuery.sizeOf(context).height;
        final designHeight = completion ? (wide ? 232.0 : 360.0) : (wide ? 196.0 : 300.0);
        final targetHeight = designHeight
            .clamp(150.0, screenHeight * (completion ? .46 : .40))
            .toDouble();
        final designWidth = wide ? targetWidth.clamp(360.0, 640.0).toDouble() : 240.0;
        return Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween(begin: .97, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: AnimatedContainer(
          key: ValueKey('onboarding-preview-$dock-$completion'),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          width: targetWidth,
          height: targetHeight,
          decoration: BoxDecoration(
            color: style.background,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: awake ? accent.color.withValues(alpha: .75) : _ink(style).withValues(alpha: .10),
              width: awake ? 1.6 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: awake
                    ? accent.color.withValues(alpha: .22)
                    : Colors.black.withValues(alpha: style.brightness == Brightness.dark ? .35 : .10),
                blurRadius: awake ? 22 : 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          // The miniature is laid out at a fixed design size and scaled
          // to fit, so it never overflows on short screens.
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: designWidth,
              height: designHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(children: [
            Row(children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: accent.color, shape: BoxShape.circle)),
              const SizedBox(width: 7),
              Text(
                template == 'daily' ? 'DESK' : 'PLANNER',
                style: TextStyle(fontSize: 10, letterSpacing: 2.2, fontWeight: FontWeight.w600, color: _muted(style)),
              ),
              const Spacer(),
              Icon(awake ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  size: 14, color: awake ? accent.color : _muted(style)),
              const SizedBox(width: 4),
              Text(
                awake ? '화면 유지 중' : resolvedMode,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: awake ? accent.color : _muted(style)),
              ),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, if (current != null) current],
                ),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(.015, 0), end: Offset.zero).animate(animation),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey('$template-$dock'),
                  child: template == 'daily' ? _dailyPreview(style, wide) : _workPreview(style, wide),
                ),
              ),
            ),
                ]),
              ),
            ),
          ),
          ),
        ),
        );
      }),
    );
  }

  // ---- choices ------------------------------------------------------------

  Widget _choice(String title, String subtitle, IconData icon, bool selected, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: .10) : scheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: .10),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: selected ? .18 : .08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 20, color: selected ? scheme.primary : scheme.onSurfaceVariant),
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle),
          trailing: selected ? Icon(Icons.check_circle, color: scheme.primary) : null,
          onTap: onTap,
          ),
        ),
      ),
    );
  }

  Widget _heading(String title, String subtitle) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.4)),
      const SizedBox(height: 6),
      Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45)),
      const SizedBox(height: 18),
    ]);
  }

  List<Widget> _stepBody() {
    final theme = Theme.of(context);
    switch (step) {
      case 0:
        return [
          _heading('어떤 틈으로 시작할까요?',
              '가입 없이 바로 시작해요. 고르면 위 미리보기가 바로 바뀌어요. 지금 $timeLabel${batteryLevel == null ? '' : ' · 배터리 $batteryLevel%'}예요.'),
          _choice('일상', '시계와 날씨, 다음 일정 중심', Icons.schedule, template == 'daily',
              () => setState(() => template = 'daily')),
          _choice('작업', '다음 일정과 할 일 중심', Icons.event_note, template == 'work',
              () => setState(() => template = 'work')),
        ];
      case 1:
        return [
          _heading('옆으로 눕혀 거치하세요', '거치해두면 시계로 쓰기 좋아요. 화면 켜두기는 마지막 단계에서 고를 수 있어요. 나중에 바꿀 수 있어요.'),
          _choice('가로 거치', '기본 배치', Icons.stay_current_landscape, dock == 'landscape',
              () => setState(() => dock = 'landscape')),
          _choice('세로 거치', '좁은 자리용 배치', Icons.stay_current_portrait, dock == 'portrait',
              () => setState(() => dock = 'portrait')),
        ];
      case 2:
        return [
          _heading('일정을 보여줄까요?', '선택한 캘린더만 읽어요. 일정은 이 기기에만 캐시되고, 연결을 해제하면 삭제돼요. 연결하면 미리보기 일정 칸이 바로 바뀌어요.'),
          if (calendarConnected)
            const ListTile(leading: Icon(Icons.check_circle_outline), title: Text('캘린더 연결됨'))
          else ...[
            const ListTile(leading: Icon(Icons.event_busy_outlined), title: Text('아직 연결 안 됨')),
            FilledButton.icon(
              icon: const Icon(Icons.calendar_today_outlined),
              label: const Text('Google Calendar 연결'),
              onPressed: () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => CalendarSettingsPage(prefs: widget.prefs)));
                if (mounted) setState(() {});
              },
            ),
          ],
        ];
      case 3:
        return [
          _heading('화면과 테마', '색상과 모드를 고르면 미리보기와 이 화면이 함께 바로 바뀌어요.'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('화면 켜두기', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('앱이 앞에 있을 때만 적용돼요. 기본은 꺼짐이에요.'),
            value: awake,
            onChanged: (v) => setState(() => awake = v),
          ),
          const SizedBox(height: 14),
          Text('포인트 색상', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final option in AccentTheme.values)
              ChoiceChip(
                avatar: CircleAvatar(radius: 8, backgroundColor: option.color),
                label: Text(option.label),
                selected: accent == option,
                onSelected: (_) {
                  setState(() => accent = option);
                  widget.onAccentChanged?.call(option);
                },
              ),
          ]),
          const SizedBox(height: 18),
          Text('화면 모드', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final option in SkinMode.values)
              ChoiceChip(
                label: Text(option.label),
                selected: mode == option,
                onSelected: (_) {
                  setState(() => mode = option);
                  widget.onModeChanged?.call(option);
                },
              ),
          ]),
        ];
      default:
        return [
          _heading('준비됐어요', '고른 그대로 시작해요. 옆으로 넘기면 Planner와 Focus가 나와요.'),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = step == 4;
    final style = styleFor(context);
    // The whole page follows the chosen accent/mode live, not just the
    // preview, so step 4 choices are visible everywhere at once.
    return AnimatedTheme(
      data: style.theme(),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                for (var i = 0; i < 4; i++)
                  Expanded(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      height: 4,
                      margin: EdgeInsets.only(right: i == 3 ? 0 : 6),
                      decoration: BoxDecoration(
                        color: i <= step
                            ? accent.color
                            : _ink(style).withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 20),
              _preview(context, completion: last),
              const SizedBox(height: 22),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _stepBody(),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                if (step > 0)
                  TextButton(onPressed: () => setState(() => step--), child: const Text('이전')),
                if (step == 2 && !calendarConnected)
                  TextButton(onPressed: () => setState(() => step++), child: const Text('건너뛰기')),
                const Spacer(),
                FilledButton(
                  onPressed: last ? finish : () => setState(() => step++),
                  child: Text(last ? '시작하기' : '다음'),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
