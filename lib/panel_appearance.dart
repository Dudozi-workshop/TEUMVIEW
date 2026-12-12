import 'dart:convert';

import 'package:flutter/material.dart';

import 'board_store.dart';
import 'desk_cards.dart';
import 'skin.dart';

/// Legacy panel design sets (sage/paper/forest/moon). They are no longer
/// offered for new selection after the 2026-12-12 design finalization;
/// this list only maps already-applied panel data so existing panels keep
/// rendering instead of breaking.
const legacyPanelSets = [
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
    final explicit = store.prefs.getString('board_wall_$id');
    // Seeding writes 'none' for new panels; that must not shadow a legacy
    // set wall saved in board_set_*. Picking a new background removes the
    // legacy set, so preferring it here cannot resurrect a cleared set.
    final value =
        (explicit == null || explicit == 'none') ? saved['wall'] ?? explicit : explicit;
    return value is String ? value : null;
  }

  DeskStyle face(String tile, String kind) {
    final raw = store.prefs.getString('content_style_$tile');
    final base = DeskStyle.read(kind, raw);
    final data = saved;
    final inputs = data['inputs'];
    final applied =
        inputs is Map && inputs.containsKey(tile) && inputs[tile] == raw
            ? legacyPanelSets.where((s) => s.id == data['wall']).firstOrNull
            : null;
    final color = applied?.surface;
    return color == null
        ? base
        : DeskStyle(base.design, color.toARGB32(), base.opacity);
  }

}
