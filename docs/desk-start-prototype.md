# Desk starter prototype
Based on beta 2009 (7b029ac). New installs open the desk preset; existing saved layouts and the original desk preset stay unchanged.

## Visual direction
Reference: [PhoneBox live demo](https://ersinkoc.github.io/phonebox/) for a strong focal clock, contrasting card surfaces and a different visual treatment per job. Keep TEUMVIEW's own wallpaper, layout and fonts. Do not copy PhoneBox assets or require a PC connection.
- Large dark flip clock with date, warm agenda card, and sage focus card with a progress bar.
- Landscape: clock left, agenda and focus right. Portrait: stack, with the clock first.
- Editing is reachable from an explicit button as well as long press. The two orientations retain independent layouts.
- Agenda only includes today's ongoing and upcoming events; calendar connection remains optional. No new permissions.

## Verification
Dart/Flutter tests: startup with no permission, legacy-board preservation, rotation, editing, and layout move/save/reload. Native installation, small display legibility, real Android calendar permission transitions and Galaxy Flip cover-screen launch are separate device tests. Do not merge or release from this preview alone.
