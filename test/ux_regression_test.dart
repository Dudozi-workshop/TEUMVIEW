import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/main.dart';
import 'package:teumview/panel_stack.dart';

void main() {
  test('duplicated stored stack ids render once (legacy grid+stack)', () {
    final raw = jsonEncode({
      'v': 1,
      'single': false,
      'first': [
        {'id': 'a', 'kind': 'clock'},
        {'id': 'a', 'kind': 'clock'},
        {'id': 'b', 'kind': 'battery'},
      ],
      'second': [
        {'id': 'a', 'kind': 'clock'},
        {'id': 'c', 'kind': 'agenda'},
      ],
      'firstIndex': 0,
      'secondIndex': 0,
    });
    final stacks = PanelStacks.decode(raw)!;
    expect(stacks.first.map((c) => c.id), ['a', 'b']);
    expect(stacks.second.map((c) => c.id), ['c']);
  });

  test('unknown card kind and style never throw', () {
    expect(DeskStyle.read('noSuchKind', null).design, 'default');
    expect(DeskStyle.read('clock', '{"design":"gone"}').design, isNot('gone'));
    expect(DeskStyle.read('clock', 'not json').design, isNotEmpty);
  });

  testWidgets('dashboard with duplicated stored stacks shows no error',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'intro_seen': true,
      'panel_stacks_default': jsonEncode({
        'v': 1,
        'single': false,
        'first': [
          {'id': 'x', 'kind': 'clock'},
          {'id': 'x', 'kind': 'clock'},
        ],
        'second': [
          {'id': 'x', 'kind': 'clock'},
          {'id': 'y', 'kind': 'battery'},
        ],
        'firstIndex': 0,
        'secondIndex': 0,
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(
        home: Dashboard(
            prefs: prefs,
            surface: Colors.black,
            onSettings: () {},
            burnin: false,
            lowPower: true,
            radius: 8,
            photo: null)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('편집'), findsNothing);
    expect(BoardStore(prefs).loadStacks('default').second.single.id, 'y');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
