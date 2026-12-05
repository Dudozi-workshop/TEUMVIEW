# Desk starter prototype
Based on beta 2009 (7b029ac). New installs open the desk preset; existing saved layouts and the original desk preset stay unchanged.

## Visual direction
Reference: [PhoneBox live demo](https://ersinkoc.github.io/phonebox/) for a strong focal clock and a different visual treatment per job. Keep TEUMVIEW's own wallpaper, layout and fonts. Do not copy PhoneBox assets or require a PC connection.
- Unified dusk palette: two-tone flip leaves, agenda with a time/title hierarchy, and a focus card with a prominent start button and progress rail. New installs use this palette; previously saved board appearance is not rewritten.
- Landscape: clock left, agenda and focus right. Portrait: tighter stack, with the clock first. In shorter landscape windows the timer removes its title before hiding controls; the start target remains at least 48 dp when space permits. The compact layout checks follow [Android window size guidance](https://developer.android.com/develop/adaptive-apps/guides/use-window-size-classes).
- Editing is reachable from an explicit button as well as long press. The two orientations retain independent layouts.
- Agenda only includes today's ongoing and upcoming events; calendar connection remains optional. No new permissions.

## Verification
Dart/Flutter tests: startup with no permission, legacy-board preservation, rotation, editing, and layout move/save/reload. Native installation, small display legibility, real Android calendar permission transitions and Galaxy Flip cover-screen launch are separate device tests. Do not merge or release from this preview alone.

The regular dashboard, read-only preview, and charging standby share Desk Start's viewport insets and card spacing. The preview still hides live controls, locked standby still redacts private cards, and existing presets keep their spacing. Widget tests compare card rectangles across four viewport sizes; they do not certify physical Android or Flip cover-screen behavior.
