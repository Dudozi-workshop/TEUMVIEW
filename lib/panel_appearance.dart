import 'dart:convert';

import 'package:flutter/material.dart';

import 'board_store.dart';
import 'desk_cards.dart';
import 'skin.dart';

const freePanelSets = [
  SkinStyle(
    'sage',
    '세이지',
    Color(0xffdce8d6),
    Color(0xfff1f6ef),
    Brightness.light,
    radius: 16,
  ),
  SkinStyle(
    'paper',
    '페이퍼',
    Color(0xffeee7d6),
    Color(0xfffffaeb),
    Brightness.light,
    radius: 16,
  ),
  SkinStyle(
    'forest',
    '포레스트',
    Color(0xff243e35),
    Color(0xff253930),
    Brightness.dark,
    radius: 16,
  ),
  SkinStyle(
    'moon',
    '문라이트',
    Color(0xff141c31),
    Color(0xff202d46),
    Brightness.dark,
    radius: 16,
  ),
];

class PanelAppearance {
  PanelAppearance(this.store, this.id);
  final BoardStore store;
  final String id;
  Map get saved {
    try {
      return jsonDecode(store.prefs.getString('board_set_$id') ?? '{}') as Map;
    } catch (_) {
      return {};
    }
  }

  String? get wall {
    final value = store.prefs.getString('board_wall_$id') ?? saved['wall'];
    return value is String ? value : null;
  }

  DeskStyle face(String tile, String kind, {SkinStyle? preview}) {
    final raw = store.prefs.getString('content_style_$tile');
    final base = DeskStyle.read(kind, raw);
    final data = saved;
    final inputs = data['inputs'];
    final applied =
        inputs is Map && inputs.containsKey(tile) && inputs[tile] == raw
            ? freePanelSets.where((s) => s.id == data['wall']).firstOrNull
            : null;
    final color = preview?.surface ?? applied?.surface;
    return color == null
        ? base
        : DeskStyle(base.design, color.toARGB32(), base.opacity);
  }

  Future<void> apply(SkinStyle style) async {
    if (!freePanelSets.contains(style)) throw ArgumentError('Unknown free set');
    final inputs = <String, String?>{};
    for (final wide in [false, true]) {
      for (final t in store
          .load(id, wide)
          .tiles
          .where((t) => deskDesigns.containsKey(t.kind))) {
        inputs[t.id] = store.prefs.getString('content_style_${t.id}');
      }
    }
    if (!await store.prefs.setString(
      'board_set_$id',
      jsonEncode({'wall': style.id, 'inputs': inputs}),
    )) throw StateError('Save failed');
    await store.prefs.remove('board_wall_$id');
    await store.prefs.remove('board_photo_$id');
  }
}
