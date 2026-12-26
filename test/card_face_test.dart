import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/desk_cards.dart';

void main() {
  test('clock faces include thin digital and both free flip options', () {
    final designs = deskDesigns['clock']!;
    expect(designs.keys.first, 'light');
    expect(designs, contains('flipAmber'));
    expect(designs, contains('flipWhite'));
    // Legacy stored designs still resolve.
    for (final legacy in ['flip', 'deck', 'studio', 'segment']) {
      expect(DeskStyle.read('clock', '{"design":"$legacy"}').design, legacy);
    }
  });

  test('timer faces include ring and flip', () {
    expect(deskDesigns['timer'], contains('ring'));
    expect(deskDesigns['timer'], contains('flip'));
  });

  test('default card surface adapts between dark and light', () {
    const style = DeskStyle('light', deskDefaultSurface, 100);
    expect(style.surfaceOn(Brightness.dark), Colors.transparent);
    expect(style.surfaceOn(Brightness.light), Colors.transparent);
    expect(style.inkFor(Brightness.dark, Colors.black), Colors.white);
    expect(style.inkFor(Brightness.light, Colors.white),
        const Color(0xff14181f));
    // Transparent default face follows the background, not brightness:
    // dark ambient background in light mode, light wallpaper in dark mode.
    expect(style.inkFor(Brightness.light, const Color(0xff0a1424)),
        Colors.white);
    expect(style.inkFor(Brightness.dark, const Color(0xffeee7d6)),
        const Color(0xff14181f));
  });

  test('custom card colors are preserved in both modes', () {
    const style = DeskStyle('light', 0xffe8a33d, 100);
    expect(style.surfaceOn(Brightness.dark), const Color(0xffe8a33d));
    expect(style.surfaceOn(Brightness.light), const Color(0xffe8a33d));
  });

  testWidgets('thin digital clock renders with date', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeskFace(
          kind: 'clock',
          style: const DeskStyle('light', deskDefaultSurface, 100),
          now: DateTime(2026, 12, 12, 11, 36),
          ink: Colors.white,
        ),
      ),
    ));
    expect(find.textContaining('12월 12일'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flip clock faces render', (tester) async {
    for (final design in ['flipAmber', 'flipWhite']) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DeskFace(
            kind: 'clock',
            style: DeskStyle(design, deskDefaultSurface, 100),
            now: DateTime(2026, 12, 12, 11, 36),
            ink: Colors.white,
          ),
        ),
      ));
      expect(find.text('11'), findsOneWidget);
      expect(find.text('36'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
