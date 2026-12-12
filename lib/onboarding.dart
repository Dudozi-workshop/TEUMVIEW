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

/// Four-step first-run flow: template, dock guidance, optional calendar
/// connection, screen/theme. Ends with a completion preview. No sign-up,
/// no fake values: unconnected calendar shows an honest empty state.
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
  });
  final SharedPreferences prefs;
  final AccentTheme initialAccent;
  final SkinMode initialMode;
  final bool initialAwake;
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
  int? batteryLevel;

  @override
  void initState() {
    super.initState();
    Battery().batteryLevel.then((level) {
      if (mounted && level >= 0 && level <= 100) setState(() => batteryLevel = level);
    }).catchError((Object _) {});
  }

  bool get calendarConnected =>
      CalendarService.instance.selected(widget.prefs).isNotEmpty;

  String get timeLabel {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  void finish() {
    final result = OnboardingResult(template: template, dock: dock, awake: awake, accent: accent, mode: mode);
    if (widget.onFinished != null) {
      widget.onFinished!(result);
    } else {
      Navigator.pop(context, result);
    }
  }

  Widget _choice(String title, String subtitle, IconData icon, bool selected, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: selected ? scheme.primary.withValues(alpha: 0.14) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
      ),
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: selected ? Icon(Icons.check_circle, color: scheme.primary) : null,
        onTap: onTap,
      ),
    );
  }

  List<Widget> _stepBody() {
    final theme = Theme.of(context);
    switch (step) {
      case 0:
        return [
          Text('어떤 틈으로 시작할까요?', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('가입 없이 바로 시작해요. 지금 $timeLabel${batteryLevel == null ? '' : ' · 배터리 $batteryLevel%'}예요.'),
          const SizedBox(height: 20),
          _choice('일상', '시계와 날씨, 다음 일정 중심', Icons.schedule, template == 'daily',
              () => setState(() => template = 'daily')),
          _choice('작업', '다음 일정과 할 일 중심', Icons.event_note, template == 'work',
              () => setState(() => template = 'work')),
        ];
      case 1:
        return [
          Text('옆으로 눕혀 거치하세요', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('충전 중에도 시계가 계속 보여요. 나중에 바꿀 수 있어요.'),
          const SizedBox(height: 20),
          _choice('가로 거치', '기본 배치', Icons.stay_current_landscape, dock == 'landscape',
              () => setState(() => dock = 'landscape')),
          _choice('세로 거치', '좁은 자리용 배치', Icons.stay_current_portrait, dock == 'portrait',
              () => setState(() => dock = 'portrait')),
        ];
      case 2:
        return [
          Text('일정을 보여줄까요?', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('선택한 캘린더만 읽어요. 내용은 기기에 저장하지 않아요.'),
          const SizedBox(height: 20),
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
          Text('화면과 테마', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('화면 켜두기'),
            subtitle: const Text('앱이 앞에 있을 때만 적용돼요. 기본은 꺼짐이에요.'),
            value: awake,
            onChanged: (v) => setState(() => awake = v),
          ),
          const SizedBox(height: 12),
          Text('포인트 색상', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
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
          const SizedBox(height: 16),
          Text('화면 모드', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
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
          Text('준비됐어요', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('옆으로 넘기면 Planner와 Focus가 나와요.'),
          const SizedBox(height: 20),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(timeLabel,
                    style: theme.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w300)),
                const SizedBox(height: 8),
                Text(batteryLevel == null ? '배터리 확인 중' : '배터리 $batteryLevel%'),
                const SizedBox(height: 4),
                Text(calendarConnected ? '다음 일정이 여기에 표시돼요' : '일정 · 연결하기'),
              ]),
            ),
          ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = step == 4;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: Container(
                    height: 4,
                    margin: EdgeInsets.only(right: i == 3 ? 0 : 6),
                    decoration: BoxDecoration(
                      color: i <= step
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 28),
            Expanded(child: SingleChildScrollView(child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _stepBody(),
            ))),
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
    );
  }
}
