import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const phoneChannel = MethodChannel('com.dudozi.teumview/phone');
bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class _AppIcon extends StatefulWidget {
  const _AppIcon(this.package);
  final String package;
  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  Future<Uint8List?> read() =>
      phoneChannel.invokeMethod<Uint8List>('icon', {'app': widget.package});
  late Future<Uint8List?> icon = read();
  @override
  void didUpdateWidget(_AppIcon old) {
    super.didUpdateWidget(old);
    if (old.package != widget.package) icon = read();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: icon,
    builder: (_, snapshot) => snapshot.hasData
        ? Image.memory(snapshot.data!, width: 40, height: 40)
        : const Icon(Icons.apps, size: 36),
  );
}

class ShortcutCard extends StatefulWidget {
  const ShortcutCard({
    super.key,
    required this.contact,
    required this.raw,
    required this.save,
    required this.editing,
  });
  final bool contact, editing;
  final String raw;
  final Future<void> Function(String) save;
  @override
  State<ShortcutCard> createState() => _ShortcutCardState();
}

class _ShortcutCardState extends State<ShortcutCard> {
  bool busy = false;
  Map get config {
    try {
      return jsonDecode(widget.raw) as Map;
    } catch (_) {
      return {};
    }
  }

  Future<Map?> pickApp() async {
    final rows = await phoneChannel.invokeListMethod('apps') ?? [];
    if (!mounted) return null;
    var query = '';
    return showModalBottomSheet<Map>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .75,
        child: StatefulBuilder(
          builder: (ctx, update) {
            final matches = rows
                .whereType<Map>()
                .where(
                  (r) =>
                      '${r['label']} ${r['app']}'.toLowerCase().contains(query),
                )
                .toList();
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    decoration: const InputDecoration(
                      labelText: '앱 검색',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) =>
                        update(() => query = v.trim().toLowerCase()),
                  ),
                ),
                Expanded(
                  child: matches.isEmpty
                      ? const Center(child: Text('앱이 없어요'))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (_, i) {
                            final row = matches[i];
                            return ListTile(
                              leading: _AppIcon(row['app']),
                              title: Text(row['label']),
                              onTap: () => Navigator.pop(ctx, row),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> configure() async {
    if (widget.contact) {
      final selected = await phoneChannel.invokeMapMethod('pickContact');
      if (!mounted || selected == null || selected['number'] is! String) return;
      final action = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(selected['label'] ?? selected['number']),
                subtitle: Text(selected['number']),
              ),
              ListTile(
                leading: const Icon(Icons.call),
                title: const Text('누르면 바로 전화'),
                onTap: () => Navigator.pop(ctx, 'call'),
              ),
              ListTile(
                leading: const Icon(Icons.message),
                title: const Text('누르면 문자 작성'),
                onTap: () => Navigator.pop(ctx, 'message'),
              ),
            ],
          ),
        ),
      );
      if (action != null && mounted)
        await widget.save(jsonEncode({...selected, 'action': action}));
    } else {
      final app = await pickApp();
      if (app != null && mounted) await widget.save(jsonEncode(app));
    }
  }

  Future<void> useShortcut(bool settings) async {
    if (busy || widget.editing || !_android) return;
    busy = true;
    try {
      final data = config;
      if (settings || data.isEmpty)
        await configure();
      else if (widget.contact)
        await phoneChannel.invokeMethod('contactAction', data);
      else
        await phoneChannel.invokeMethod('launch', {'app': data['app']});
    } on PlatformException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message ?? '바로가기를 열 수 없어요.')));
    } finally {
      busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = config;
    final label =
        data['label'] ?? data['number'] ?? (widget.contact ? '연락처 지정' : '앱 지정');
    final enabled = _android && !widget.editing;
    final icon = data['app'] is String && enabled
        ? _AppIcon(data['app'])
        : Icon(
            widget.contact
                ? (data['action'] == 'message'
                      ? Icons.message_outlined
                      : Icons.call_outlined)
                : Icons.apps,
            size: 36,
          );
    return Stack(
      children: [
        Positioned.fill(
          child: InkWell(
            onTap: enabled ? () => useShortcut(false) : null,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withAlpha(28),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withAlpha(70)),
                      ),
                      child: icon,
                    ),
                    const SizedBox(height: 8),
                    Text(_android ? '$label' : 'Android에서 사용 가능',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(widget.contact ? '연락처' : '즐겨찾기 앱',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (enabled && data.isNotEmpty)
          Positioned.fill(
            child: Align(
              alignment: Alignment.topRight,
              child: FractionallySizedBox(
                widthFactor: .4,
                heightFactor: .5,
                child: Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    tooltip: '바로가기 변경',
                    onPressed: () => useShortcut(true),
                    icon: const Icon(Icons.edit_outlined, size: 15),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class NotificationCard extends StatefulWidget {
  const NotificationCard({
    super.key,
    required this.active,
    required this.preview,
  });
  final bool active, preview;
  @override
  State<NotificationCard> createState() => _NotificationCardState();
}

class _NotificationCardState extends State<NotificationCard>
    with WidgetsBindingObserver {
  Timer? timer;
  int generation = 0;
  bool visible = false, resumed = true;
  String status = '';
  List<Map> rows = [];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    resumed = life == null || life == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.of(context);
    if (visible != enabled) {
      visible = enabled;
      restart();
    }
  }

  @override
  void didUpdateWidget(NotificationCard old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.preview != widget.preview) restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    resumed = state == AppLifecycleState.resumed;
    setState(restart);
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void restart() {
    final epoch = ++generation;
    timer?.cancel();
    rows = [];
    status = '';
    if (_android && widget.active && visible && resumed)
      unawaited(refresh(epoch));
  }

  Future<void> refresh(int epoch) async {
    Map data;
    try {
      data =
          await phoneChannel.invokeMapMethod('alerts', {
            'preview': widget.preview,
          }) ??
          {};
    } on PlatformException catch (e) {
      data = {'status': e.code};
    } on MissingPluginException {
      data = {'status': 'unavailable'};
    }
    if (!mounted || epoch != generation) return;
    setState(() {
      status = data['status'] ?? 'unavailable';
      rows = (data['rows'] as List? ?? []).whereType<Map>().toList();
    });
    timer = Timer(const Duration(seconds: 8), () => refresh(epoch));
  }

  Future<void> connect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('알림 모음 연결'),
        content: const Text(
          '알림 접근을 허용하면 현재 알림의 앱 아이콘을 표시해요. 미리보기를 선택하면 알림 내용도 표시해요.',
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
    if (ok != true || !mounted) return;
    try {
      await phoneChannel.invokeMethod('alertSettings');
    } on PlatformException {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('알림 접근 설정을 열 수 없어요.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      final text = !_android
          ? 'Android에서 사용 가능'
          : !widget.active
          ? '알림 모음'
          : switch (status) {
              'ready' => '알림 없음',
              'locked' => '잠금 중',
              'unavailable' => '알림 확인 불가',
              'permission' => '알림 접근 설정',
              _ => '알림 확인 중',
            };
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: status == 'permission'
              ? TextButton(onPressed: connect, child: Text(text))
              : Text(text),
        ),
      );
    }
    final header = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Theme.of(context).colorScheme.primary),
        ),
        const SizedBox(width: 7),
        Icon(Icons.notifications_outlined,
            size: 15, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Text('알림 모음',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text('${rows.length}',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.surface,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ),
      ]),
    );
    if (widget.preview)
      return ListView(
        padding: EdgeInsets.zero,
        children: [
          header,
          for (final row in rows)
            ListTile(
              dense: true,
              leading: _AppIcon(row['app']),
              title: Text(
                row['label'],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: row['text'] != null
                  ? Text(
                      row['text'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
            ),
        ],
      );
    final apps = {
      for (final row in rows) row['app'] as String: row['label'] as String,
    };
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          Wrap(
            spacing: 8,
            runSpacing: 8,
        children: [
            for (final e in apps.entries)
              Tooltip(
                message: e.value,
                child: Semantics(label: e.value, child: _AppIcon(e.key)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
