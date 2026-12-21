/// Validation and timecode parsing for occurrence-level source cue editing.
abstract final class ManualMixTrackCuePolicy {
  static bool isValid({
    required int durationMs,
    required int cueInMs,
    required int cueOutMs,
  }) =>
      durationMs > 0 &&
      cueInMs >= 0 &&
      cueInMs < cueOutMs &&
      cueOutMs <= durationMs;

  /// Parses M:SS or MM:SS into milliseconds. Returns null for malformed input.
  static int? parseTimecode(String value) {
    final match = RegExp(r'^(\d{1,3}):([0-5]\d)$').firstMatch(value.trim());
    if (match == null) return null;
    final minutes = int.tryParse(match.group(1)!);
    final seconds = int.tryParse(match.group(2)!);
    if (minutes == null || seconds == null) return null;
    return (minutes * 60 + seconds) * 1000;
  }

  static String formatTimecode(int milliseconds) {
    final totalSeconds = milliseconds ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
