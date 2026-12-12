import 'dart:async';
import 'dart:io';
import 'custom_skin.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'board_store.dart';
import 'panel_appearance.dart';
import 'dashboard_content.dart';
import 'desk_cards.dart';
import 'skin.dart';
import 'tile_frame.dart';

const standbyChannel = MethodChannel('com.dudozi.teumview/standby');
const wallpapers = {
  'dusk': ('더스크', Color(0xff14241e)),
  'sage': ('세이지', Color(0xffdce8d6)),
  'paper': ('페이퍼', Color(0xffeee7d6)),
  'forest': ('포레스트', Color(0xff243e35)),
  'moon': ('문라이트', Color(0xff141c31)),
};

String? panelWall(BoardStore store, String id, bool desk) {
  final saved = PanelAppearance(store, id).wall;
  // Only an explicitly stored wallpaper is used. New panels seed 'none'
  // and fall back to the confirmed theme background; existing panels
  // keep whatever wall they already stored.
  return wallpapers.containsKey(saved) ? saved : null;
}

String? standbyTarget(BoardStore store, int hour) {
  if (store.prefs.getBool('standby_enabled') != true) return null;
  final night = store.prefs.getString('standby_night');
  if ((hour >= 23 || hour < 7) && store.ids.contains(night)) return night;
  final day = store.prefs.getString('standby_day') ?? 'default';
  return store.ids.contains(day) ? day : null;
}

class PanelDisplay extends StatefulWidget {
  const PanelDisplay({
    super.key,
    required this.store,
    this.id,
    this.skin,
    this.cardId,
    this.cardStyle,
    this.standby = false,
  });
  final BoardStore store;
  final String? id;
  final SkinStyle? skin;
  final String? cardId;
  final DeskStyle? cardStyle;
  final bool standby;
  @override
  State<PanelDisplay> createState() => _PanelDisplayState();
}

class _PanelDisplayState extends State<PanelDisplay> {
  Timer? tick;
  bool locked = true;
  bool checking = false;
  DateTime now = DateTime.now();
  Future<void> refreshLock() async {
    if (checking || !widget.standby) return;
    checking = true;
    bool result = true;
    try {
      result = await standbyChannel.invokeMethod<bool>('locked') ?? true;
    } catch (_) {}
    checking = false;
    if (mounted && result != locked) setState(() => locked = result);
  }

  @override
  void initState() {
    super.initState();
    refreshLock();
    tick = Timer.periodic(const Duration(seconds: 1), (_) {
      refreshLock();
      setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final id = widget.id ?? standbyTarget(store, now.hour);
    if (id == null) return const ColoredBox(color: Colors.black);
    final skin = widget.skin;
    final redact = widget.standby &&
        locked &&
        store.prefs.getBool('standby_private') != true;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth > c.maxHeight;
          final b = store.load(id, wide);
          final starter = b.desk && id == 'default' &&
              store.prefs.getString('board_template_$id') == 'deskStart';
          final grid = starter ? DeskStarterGeometry.gridInsets(
            starter: starter, wide: wide, height: c.maxHeight,
          ) : EdgeInsets.zero;
          final cw = (c.maxWidth - grid.horizontal).clamp(0.0, double.infinity) / b.cols;
          final ch = (c.maxHeight - grid.vertical).clamp(0.0, double.infinity) / b.rows;
          final free = freePanelSets.contains(skin);
          final photo = (redact || skin != null)
              ? null
              : store.prefs.getString('board_photo_$id') ??
                  (store.prefs.containsKey('board_wall_$id') ||
                          store.prefs.containsKey('board_set_$id')
                      ? null
                      : CustomSkin.decode(store.prefs.getString('custom_skin'))
                          .photo);
          final wall = free ? skin!.id : panelWall(store, id, b.desk);
          final bg = skin?.background ??
              wallpapers[wall]?.$2 ??
              Theme.of(context).scaffoldBackgroundColor;
          return ColoredBox(
            color: bg,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (photo != null)
                  Image.file(File(photo),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                if (photo != null) const ColoredBox(color: Color(0x55000000)),
                if (photo == null && (skin == null || free) && wall != null)
                  Image.asset('assets/desk/$wall.jpg', fit: BoxFit.cover),
                for (final t in b.tiles)
                  Positioned(
                    left: grid.left + t.x * cw,
                    top: grid.top + t.y * ch,
                    width: t.w * cw,
                    height: t.h * ch,
                    child: Builder(
                      builder: (context) {
                        final supported = deskDesigns.containsKey(t.kind);
                        final raw = store.prefs.getString(
                          'content_style_${t.id}',
                        );
                        final style = widget.cardId == t.id
                            ? widget.cardStyle
                            : supported &&
                                    (b.desk ||
                                        raw != null ||
                                        skin != null ||
                                        PanelAppearance(
                                          store,
                                          id,
                                        ).saved.isNotEmpty)
                                ? PanelAppearance(
                                    store,
                                    id,
                                  ).face(t.id, t.kind, preview: skin)
                                : null;
                        final baseTheme = skin?.theme() ?? Theme.of(context);
                        final ink = style?.inkFor(baseTheme.brightness,
                            photo != null ? const Color(0xff505050) : bg);
                        final theme = ink == null
                            ? baseTheme
                            : baseTheme.copyWith(
                                brightness: ink.computeLuminance() > .5
                                    ? Brightness.dark
                                    : Brightness.light,
                              );
                        const margin = DeskStarterGeometry.frameMargin;
                        final offset = DeskStarterGeometry.cardOffset(
                          starter: starter, wide: wide, kind: t.kind,
                          studio: style?.design == 'studio',
                        );
                        final inset = starter ? DeskStarterGeometry.contentInset(Size(
                          (t.w * cw - 2 * margin).clamp(0.0, double.infinity).toDouble(),
                          (t.h * ch - offset - 2 * margin).clamp(0.0, double.infinity).toDouble(),
                        )) : 8.0;
                        return Theme(
                          data: theme,
                          child: Container(
                            margin: EdgeInsets.fromLTRB(margin, margin + offset, margin, margin),
                            padding: EdgeInsets.all(inset),
                            decoration: BoxDecoration(
                              color:
                                  style?.surfaceOn(baseTheme.brightness) ?? theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: theme.colorScheme.onSurface.withAlpha(28),
                              ),
                            ),
                            child: redact &&
                                    [
                                      'agenda',
                                      'tasks',
                                      'memo',
                                      'photo',
                                      'music',
                                      'contact',
                                      'favorite',
                                      'notifications',
                                      'dday',
                                    ].contains(t.kind)
                                ? const Center(
                                    child: Icon(
                                      Icons.lock_outline,
                                      semanticLabel: '잠금 중 숨김',
                                    ),
                                  )
                                : DashboardContent(
                                    key: ValueKey(t.id),
                                    tile: t,
                                    prefs: store.prefs,
                                    now: now,
                                    editing: true,
                                    deskStyle: style,
                                    deskInk: ink,
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class StandbySettings extends StatefulWidget {
  const StandbySettings({super.key, required this.store});
  final BoardStore store;
  @override
  State<StandbySettings> createState() => _StandbySettingsState();
}

class _StandbySettingsState extends State<StandbySettings> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store, p = store.prefs;
    Widget target(String key, String title, String fallback) {
      final selection = p.getString(key) ?? fallback;
      return ListTile(
        title: Text(title),
        trailing: DropdownButton<String>(
          value: store.ids.contains(selection) ? selection : '',
          items: [
            const DropdownMenuItem(value: '', child: Text('선택 안 함')),
            for (final id in store.ids)
              DropdownMenuItem(
                value: id,
                child: Text(store.name(id), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) async {
            if (v != null) {
              await p.setString(key, v);
              if (mounted) setState(() {});
            }
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('충전·대기 화면')),
      body: ListView(
        children: [
          SwitchListTile(
            title: const Text('대기 패널 사용'),
            value: p.getBool('standby_enabled') ?? false,
            onChanged: (v) async {
              await p.setBool('standby_enabled', v);
              if (mounted) setState(() {});
            },
          ),
          if (p.getBool('standby_enabled') == true) ...[
            target('standby_day', '기본 패널', 'default'),
            target('standby_night', '야간 패널 · 23시–07시', ''),
            ListTile(
              title: const Text('앱을 사용하지 않을 때'),
              trailing: DropdownButton<String>(
                value: p.getString('standby_idle') ?? '5',
                items: [
                  for (final n in ['0', '1', '5', '15'])
                    DropdownMenuItem(
                      value: n,
                      child: Text(n == '0' ? '꺼짐' : '$n분 후'),
                    ),
                ],
                onChanged: (v) async {
                  if (v != null) {
                    await p.setString('standby_idle', v);
                    if (mounted) setState(() {});
                  }
                },
              ),
            ),
            SwitchListTile(
              title: const Text('잠금 화면에 개인 내용 표시'),
              subtitle: const Text('일정·할 일·메모·사진·디데이'),
              value: p.getBool('standby_private') ?? false,
              onChanged: (v) async {
                await p.setBool('standby_private', v);
                if (mounted) setState(() {});
              },
            ),
            ListTile(
              leading: const Icon(Icons.charging_station),
              title: const Text('Android 화면 보호기 설정'),
              subtitle: const Text('틈뷰를 선택하고 충전 중 실행을 켜세요.'),
              onTap: () async {
                try {
                  await standbyChannel.invokeMethod('settings');
                } catch (_) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('기기 설정에서 화면 보호기를 검색해 주세요.')),
                    );
                }
              },
            ),
          ],
        ],
      ),
    );
  }
}
