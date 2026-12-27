import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const accessoryChannel = MethodChannel('com.dudozi.teumview/accessoryBattery');

class _Device {
  const _Device(this.id, this.name, this.readable);
  final String id, name;
  final bool readable;
}

class AccessoryCard extends StatefulWidget {
  const AccessoryCard({
    super.key,
    required this.phone,
    required this.charging,
    required this.active,
  });
  final int? phone;
  final bool charging, active;
  @override
  State<AccessoryCard> createState() => _AccessoryCardState();
}

class _AccessoryCardState extends State<AccessoryCard>
    with WidgetsBindingObserver {
  final changed = ValueNotifier(0);
  final levels = <String, (int?, DateTime)>{};
  List<_Device> devices = [];
  String status = 'loading';
  Timer? timer;
  bool visible = false, resumed = true;
  int generation = 0;
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool current(int ticket) => mounted && ticket == generation;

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
  void didUpdateWidget(AccessoryCard old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) restart();
    if (old.phone != widget.phone || old.charging != widget.charging) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) changed.value++;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    resumed = state == AppLifecycleState.resumed;
    restart();
    if (!resumed) changed.value++;
  }

  void restart() {
    timer?.cancel();
    final ticket = ++generation;
    if (!widget.active || !visible || !resumed || !android) {
      devices = [];
      levels.clear();
      status = android ? 'loading' : 'unsupported';
      return;
    }
    unawaited(refresh(ticket));
  }

  Future<void> refresh(int ticket) async {
    try {
      final snapshot = await accessoryChannel.invokeMapMethod<String, dynamic>(
        'devices',
      );
      if (!current(ticket)) return;
      status = snapshot?['status'] as String? ?? 'unavailable';
      final rows = <String, _Device>{};
      for (final item
          in ((snapshot?['items'] as List?) ?? []).whereType<Map>()) {
        final id = item['id'], name = item['name'];
        if (id is String && id.isNotEmpty) {
          rows[id] = _Device(
            id,
            name is String && name.trim().isNotEmpty ? name : '블루투스 기기',
            item['readable'] == true,
          );
        }
      }
      devices = rows.values.toList()..sort((a, b) => a.name.compareTo(b.name));
      levels.removeWhere((id, _) => rows[id]?.readable != true);
      changed.value++;
      for (final device in devices) {
        if (!current(ticket)) return;
        final previous = levels[device.id];
        if (!device.readable ||
            previous != null &&
                DateTime.now().difference(previous.$2) <
                    const Duration(minutes: 5))
          continue;
        int? level;
        try {
          level = await accessoryChannel.invokeMethod<int>('level', {
            'id': device.id,
          });
        } on PlatformException {
          /* Keep displaying the known connection. */
        }
        if (!current(ticket)) return;
        levels[device.id] = (
          level != null && level >= 0 && level <= 100 ? level : null,
          DateTime.now(),
        );
        changed.value++;
      }
    } on PlatformException {
      failed(ticket, 'unavailable');
    } on MissingPluginException {
      failed(ticket, 'unsupported');
    } finally {
      if (current(ticket))
        timer = Timer(const Duration(seconds: 30), () => refresh(ticket));
    }
  }

  void failed(int ticket, String state) {
    if (!current(ticket)) return;
    status = state;
    devices = [];
    levels.clear();
    changed.value++;
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    changed.dispose();
    super.dispose();
  }

  String get message => switch (status) {
    'ready' => '연결된 기기 없음',
    'partial' => '일부 기기 확인 불가',
    'permission' => '주변 기기 권한 필요',
    'off' => '블루투스 꺼짐',
    'locked' => '잠금 중',
    'unsupported' => '이 기기에서 조회 불가',
    'unavailable' => '기기 조회 실패',
    _ => '기기 확인 중',
  };
  String get phone => widget.phone == null ? '—' : '${widget.phone}%';
  String value(_Device d) {
    final level = levels[d.id]?.$1;
    return level == null ? '연결됨' : '$level%';
  }

  Future<void> allow() async {
    try {
      final granted = await accessoryChannel.invokeMethod<bool>('allow');
      if (mounted && granted == false)
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('앱 설정에서 주변 기기 권한을 허용해 주세요.')),
        );
    } on PlatformException {
      /* Recheck permission below. */
    }
    if (mounted) restart();
  }

  void details() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (_) => ValueListenableBuilder<int>(
        valueListenable: changed,
        builder: (ctx, _, __) => ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: Icon(
                widget.charging
                    ? Icons.battery_charging_full
                    : Icons.smartphone,
              ),
              title: const Text('내 휴대폰'),
              subtitle: widget.charging ? const Text('충전 중') : null,
              trailing: Text(phone),
            ),
            for (final d in devices)
              ListTile(
                leading: const Icon(Icons.bluetooth_connected),
                title: Text(d.name),
                trailing: Text(value(d)),
              ),
            if (devices.isEmpty || status == 'partial')
              ListTile(
                title: Text(message),
                trailing: status == 'permission'
                    ? TextButton(onPressed: allow, child: const Text('권한 허용'))
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: changed,
    builder: (context, _, __) => LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxHeight >= 110 && box.maxWidth >= 140;
        final shown = devices.take(wide ? 3 : 1);
        return InkWell(
          onTap: widget.active && android ? details : null,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: box.maxWidth.clamp(0.0, 340.0).toDouble(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.charging
                                ? Icons.battery_charging_full
                                : Icons.smartphone,
                            size: 18,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            wide ? '내 휴대폰' : '휴대폰',
                            style: TextStyle(
                              fontSize: 16,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            phone,
                            style: const TextStyle(
                              fontFamily: 'DeskLight',
                              fontSize: 44,
                              height: 1.05,
                              fontWeight: FontWeight.w300,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                        height: 1,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withAlpha(45)),
                    if (widget.active && devices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18),
                        ),
                      ),
                    for (final d in shown)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(children: [
                          Expanded(
                            child: Text(
                              d.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 19, fontWeight: FontWeight.w300),
                            ),
                          ),
                          Text(
                            value(d),
                            style: TextStyle(
                                fontSize: 19,
                                color:
                                    Theme.of(context).colorScheme.primary),
                          ),
                        ]),
                      ),
                    if (devices.length > shown.length)
                      Text('외 ${devices.length - shown.length}개'),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
