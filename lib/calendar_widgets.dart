import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'google_calendar_service.dart';

class AgendaPanel extends StatefulWidget {
  const AgendaPanel(
      {super.key,
      required this.prefs,
      required this.editing,
      this.design = "agenda",
      this.expanded = false});
  final SharedPreferences prefs;
  final bool editing;
  final String design;
  final bool expanded;
  @override
  State<AgendaPanel> createState() => _AgendaPanelState();
}

class _AgendaPanelState extends State<AgendaPanel> {
  final service = CalendarService.instance;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    service.changes.addListener(changed);
  }

  @override
  void dispose() {
    service.changes.removeListener(changed);
    super.dispose();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  Future<void> update() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await service.refresh(widget.prefs);
    } catch (_) {
      if (mounted) setState(() => error = '갱신 실패 · 저장된 일정을 표시합니다');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final studio = widget.design == 'studio';
    final todayOnly = studio || widget.design == 'today';
    final end = DateTime(now.year, now.month, now.day + (todayOnly ? 1 : 2));
    final events = service
        .cached(widget.prefs)
        .where((e) => e.start.isBefore(end) && e.end.isAfter(now))
        .take(widget.design == 'agenda'
            ? 6
            : widget.design == 'timeline'
                ? 4
                : 1)
        .toList();
    final connected = service.device(widget.prefs) || service.account != null;
    final selected = service.selected(widget.prefs).isNotEmpty;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final emptyText = !connected
        ? '캘린더 연결'
        : !selected
            ? '캘린더 선택'
            : todayOnly
                ? '오늘 남은 일정 없음'
                : '예정된 일정 없음';
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    String timeLabel(CalendarEvent event) {
      final start = event.displayStart;
      final day = DateTime(start.year, start.month, start.day);
      final date = day == today
          ? '오늘'
          : day == tomorrow
              ? '내일'
              : '${start.month}/${start.day}';
      final time = event.allDay
          ? '종일'
          : '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
      return '$date · $time';
    }

    void openSettings() {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CalendarSettingsPage(prefs: widget.prefs),
      ));
    }

    return LayoutBuilder(builder: (context, size) {
      if (widget.design == 'timeline' &&
          (widget.expanded || (size.maxHeight >= 88 && size.maxWidth >= 180))) {
        final accent = colors.primary;
        return ListView(padding: EdgeInsets.zero, children: [
          Row(children: [
            Expanded(
                child: Text('일정 · 타임라인',
                    style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                        letterSpacing: 1.2))),
            if (busy)
              const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 12),
          if (error != null) Text(error!, style: theme.textTheme.bodySmall),
          if (events.isEmpty)
            Align(
                alignment: Alignment.centerLeft,
                child: !widget.editing && (!connected || !selected)
                    ? TextButton(
                        onPressed: openSettings,
                        style: TextButton.styleFrom(foregroundColor: accent),
                        child: Text(emptyText))
                    : Text(emptyText, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w300)))
          else
            for (var i = 0; i < events.length; i++)
              IntrinsicHeight(
                  child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                      width: 74,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(timeLabel(events[i]),
                            maxLines: 2,
                            style: theme.textTheme.titleSmall?.copyWith(
                                fontSize: 15,
                                color:
                                    i == 0 ? accent : colors.onSurfaceVariant,
                                fontWeight: i == 0
                                    ? FontWeight.w600
                                    : FontWeight.w400)),
                      )),
                  SizedBox(
                      width: 18,
                      child: Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          Positioned(
                              top: 8,
                              bottom: i == events.length - 1 ? null : 0,
                              height: i == events.length - 1 ? 0 : null,
                              child: Container(
                                  width: 1,
                                  color:
                                      colors.onSurface.withValues(alpha: .2))),
                          Container(
                              margin: const EdgeInsets.only(top: 4),
                              width: i == 0 ? 11 : 8,
                              height: i == 0 ? 11 : 8,
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: i == 0
                                      ? accent
                                      : colors.onSurface
                                          .withValues(alpha: .45))),
                        ],
                      )),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Padding(
                    padding: EdgeInsets.only(
                        bottom: i == events.length - 1 ? 2 : 16),
                    child: Text(events[i].title,
                        maxLines: widget.expanded ? null : 2,
                        overflow:
                            widget.expanded ? null : TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: i == 0 ? 25 : 19,
                            fontWeight:
                                i == 0 ? FontWeight.w500 : FontWeight.w300,
                            height: 1.25,
                            letterSpacing: -.3)),
                  )),
                ],
              )),
        ]);
      }
      if (studio && size.maxHeight >= 98 && size.maxWidth >= 163) {
        final accent = colors.primary;
        return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            children: [
              Row(children: [
                Icon(Icons.calendar_today_outlined, size: 15, color: accent),
                const SizedBox(width: 8),
                Expanded(
                    child: Text('오늘 일정', style: theme.textTheme.labelLarge)),
                if (busy)
                  const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2)),
              ]),
              Divider(height: 1, color: colors.onSurface.withAlpha(36)),
              SizedBox(height: size.maxHeight >= 109 ? 9 : 0),
              if (error != null) Text(error!, style: theme.textTheme.bodySmall),
              if (events.isEmpty)
                if (!widget.editing && (!connected || !selected))
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: openSettings,
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(emptyText),
                        style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(0, 48)),
                      ))
                else
                  Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(emptyText)),
              if (events.isNotEmpty)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                      margin: const EdgeInsets.only(top: 3),
                      width: 3,
                      height: 54,
                      decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(timeLabel(events.first).split(' · ').last,
                            style: theme.textTheme.labelLarge
                                ?.copyWith(color: accent)),
                        const SizedBox(height: 3),
                        Text(events.first.title,
                            maxLines: widget.expanded ? null : 2,
                            overflow:
                                widget.expanded ? null : TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 29,
                                fontWeight: FontWeight.w500,
                                height: 1.22,
                                letterSpacing: -.4)),
                      ])),
                ]),
            ]);
      }
      if (!widget.expanded && (size.maxHeight < 88 || size.maxWidth < 146)) {
        final summary = Align(
            alignment: Alignment.centerLeft,
            child: Text(
              events.isEmpty
                  ? emptyText
                  : '${timeLabel(events.first)}  ${events.first.title}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ));
        if (widget.editing) return summary;
        return Semantics(
            button: true,
            label: '일정 펼치기',
            child: InkWell(
                child: summary,
                onTap: () {
                  showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (ctx) => SafeArea(
                          child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: SizedBox(
                                  height: MediaQuery.sizeOf(ctx).height * .65,
                                  child: AgendaPanel(
                                      prefs: widget.prefs,
                                      editing: false,
                                      design: widget.design,
                                      expanded: true)))));
                }));
      }
      return ListView(padding: EdgeInsets.zero, children: [
        Row(children: [
          Expanded(
              child: Text(todayOnly ? '오늘 일정' : '일정',
                  style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSurfaceVariant, letterSpacing: 1.2))),
          if (busy)
            const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (error != null) Text(error!, style: theme.textTheme.bodySmall),
        if (events.isEmpty)
          Align(
              alignment: Alignment.centerLeft,
              child: !widget.editing && (!connected || !selected)
                  ? TextButton(
                      onPressed: openSettings,
                      style:
                          TextButton.styleFrom(foregroundColor: colors.primary),
                      child: Text(emptyText))
                  : Text(emptyText, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w300)))
        else
          for (var i = 0; i < events.length; i++)
            Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        widget.design == 'countdown' && !events[i].allDay
                            ? (events[i].start.isAfter(now)
                                ? '${events[i].start.difference(now).inMinutes}분 후'
                                : '진행 중')
                            : timeLabel(events[i]),
                        style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 5),
                    Text(events[i].title,
                        maxLines: widget.expanded ? null : 2,
                        overflow:
                            widget.expanded ? null : TextOverflow.ellipsis,
                        style: i == 0
                            ? theme.textTheme.headlineSmall?.copyWith(
                                fontSize: (size.maxWidth * .09)
                                    .clamp(22.0, 38.0)
                                    .toDouble(),
                                fontWeight: FontWeight.w500,
                                height: 1.22,
                                letterSpacing: -.4)
                            : const TextStyle(fontSize: 19, fontWeight: FontWeight.w300, height: 1.3)),
                  ],
                )),
      ]);
    });
  }
}

class CalendarSettingsPage extends StatefulWidget {
  const CalendarSettingsPage({super.key, required this.prefs});
  final SharedPreferences prefs;
  @override
  State<CalendarSettingsPage> createState() => _CalendarSettingsPageState();
}

class _CalendarSettingsPageState extends State<CalendarSettingsPage> {
  final service = CalendarService.instance;
  List<CalendarChoice> calendars = [];
  bool busy = false;
  String? message;
  @override
  void initState() {
    super.initState();
    service.changes.addListener(updateView);
    if (service.device(widget.prefs) || service.account != null)
      loadCalendars();
  }

  @override
  void dispose() {
    service.changes.removeListener(updateView);
    super.dispose();
  }

  void updateView() {
    if (mounted) setState(() {});
  }

  Future<void> task(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } on PlatformException catch (e) {
      if (mounted)
        setState(() => message = e.code == 'permission'
            ? '기기 일정을 읽으려면 캘린더 접근을 허용해 주세요.'
            : '기기의 캘린더를 열지 못했어요.');
    } on GoogleSignInException catch (e) {
      if (mounted)
        setState(() => message = switch (e.code) {
              GoogleSignInExceptionCode.canceled => null,
              GoogleSignInExceptionCode.clientConfigurationError =>
                '이 설치본에는 Google 계정 직접 연결 설정이 필요해요.',
              _ => 'Google 계정 연결을 완료하지 못했어요. 잠시 후 다시 시도해 주세요.'
            });
    } catch (e) {
      if (mounted)
        setState(() => message = '일정을 불러오지 못했어요. 연결과 접근 권한을 확인해 주세요.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadCalendars() async => task(() async {
        final result = service.device(widget.prefs)
            ? await service.deviceList()
            : await service.listCalendars();
        if (mounted) setState(() => calendars = result);
      });
  Future<void> connectDevice() async => task(() async {
        final result = await service.connectDevice(widget.prefs);
        if (mounted) setState(() => calendars = result);
      });
  Future<void> connect() async => task(() async {
        await service.connect();
        final result = await service.listCalendars();
        if (mounted) setState(() => calendars = result);
      });
  Future<void> disconnect() async {
    final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Google Calendar 연결 해제'),
                content: const Text('기기에 저장된 일정 캐시와 선택 목록도 삭제됩니다.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('취소')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('연결 해제'))
                ]));
    if (confirm != true) return;
    await task(() async {
      await service.disconnect(widget.prefs);
      if (mounted) setState(() => calendars = []);
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = service.selected(widget.prefs);
    final account = service.account;
    final updated = service.lastUpdated(widget.prefs);
    return Scaffold(
        appBar: AppBar(title: const Text('Google Calendar')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('일정 읽기 전용 · 데이터는 이 기기에만 캐시됩니다.'),
          const SizedBox(height: 10),
          if (busy) const LinearProgressIndicator(),
          if (message != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(message!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error))),
          if (account == null && !service.device(widget.prefs)) ...[
            if (defaultTargetPlatform == TargetPlatform.android)
              FilledButton.icon(
                  onPressed: busy ? null : connectDevice,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: const Text('휴대폰의 Google 캘린더 선택')),
            if (defaultTargetPlatform != TargetPlatform.android ||
                CalendarService.webClient.isNotEmpty)
              OutlinedButton(
                  onPressed: busy ? null : connect,
                  child: const Text('Google 계정 직접 연결')),
          ] else ...[
            Text(
                service.device(widget.prefs)
                    ? '휴대폰에 동기화된 Google 캘린더'
                    : account!.email,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Row(children: [
              OutlinedButton(
                  onPressed: busy ? null : loadCalendars,
                  child: const Text('캘린더 목록 갱신')),
              const SizedBox(width: 8),
              TextButton(
                  onPressed: busy ? null : disconnect,
                  child: const Text('연결 해제'))
            ]),
            if (calendars.isEmpty)
              Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(service.device(widget.prefs)
                      ? '휴대폰에 동기화된 Google 캘린더가 있는지 확인해 주세요.'
                      : '캘린더 목록을 불러와 주세요.')),
            for (final cal in calendars)
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(cal.label),
                  subtitle: cal.primary ? const Text('기본 캘린더') : null,
                  value: selected.contains(cal.id),
                  onChanged: busy
                      ? null
                      : (v) async {
                          final next = selected.toSet();
                          if (v == true) {
                            next.add(cal.id);
                          } else {
                            next.remove(cal.id);
                          }
                          await service.saveSelected(
                              widget.prefs, next.toList());
                          if (next.isNotEmpty) {
                            await task(() =>
                                service.refresh(widget.prefs).then((_) {}));
                          } else if (!service.device(widget.prefs)) {
                            await widget.prefs.remove(CalendarService.cacheKey);
                            service.changes.value++;
                          }
                        }),
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: busy || selected.isEmpty
                    ? null
                    : () =>
                        task(() => service.refresh(widget.prefs).then((_) {})),
                icon: const Icon(Icons.sync),
                label: const Text('일정 새로고침')),
            if (updated != null)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('마지막 동기화: $updated',
                      style: Theme.of(context).textTheme.bodySmall)),
          ],
        ]));
  }
}
