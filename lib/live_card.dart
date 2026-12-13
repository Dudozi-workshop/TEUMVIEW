import 'focus_timer.dart';
import 'panel_stack.dart';
import 'timer_cards.dart';

/// A card that deserves to surface large right now: a running timer
/// or an imminent event. Reuses the existing card rendering; this is
/// only the detection/priority logic, no new data.
class LiveCandidate {
  const LiveCandidate({
    required this.card,
    required this.label,
    required this.triggerAt,
    required this.key,
  });
  final PanelCard card;

  /// Small caption above the surfaced card, e.g. '곧 일정'.
  final String label;

  /// When it matters most (timer end / event start); earliest wins.
  final DateTime triggerAt;

  /// Identity for dismissal: same card + same trigger stays dismissed.
  final String key;
}

/// Events starting within this window (or already running) surface.
const liveEventWindow = Duration(minutes: 30);

/// Running focus/quick timer end time from stored content, else null.
DateTime? runningTimerEnd(String kind, String raw, DateTime now) {
  final endMs = switch (kind) {
    'timer' => FocusClock(raw).end,
    'quickTimer' => QuickTimerState.parse(raw).end,
    _ => 0,
  };
  if (endMs <= now.millisecondsSinceEpoch) return null;
  return DateTime.fromMillisecondsSinceEpoch(endMs);
}

/// Picks the one live card to surface: earliest trigger first, never
/// a card already visible in its panel, never a dismissed one.
LiveCandidate? pickLiveCard(
  List<LiveCandidate> candidates, {
  required Set<String> visibleCardIds,
  String? dismissedKey,
}) {
  final eligible = [
    for (final c in candidates)
      if (!visibleCardIds.contains(c.card.id) && c.key != dismissedKey) c,
  ]..sort((a, b) => a.triggerAt.compareTo(b.triggerAt));
  return eligible.isEmpty ? null : eligible.first;
}
