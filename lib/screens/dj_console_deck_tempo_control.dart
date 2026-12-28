import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import 'dj_console_tempo_policy.dart';

/// One physical deck's bounded tempo control. It translates physical A/B
/// identity into the current native active/standby roles on every build and
/// every commit; it never caches a logical role across promotion.
class DjConsoleDeckTempoControl extends StatefulWidget {
  const DjConsoleDeckTempoControl({
    super.key,
    required this.physicalDeckId,
    required this.compact,
  });

  final String physicalDeckId;
  final bool compact;

  @override
  State<DjConsoleDeckTempoControl> createState() =>
      _DjConsoleDeckTempoControlState();
}

class _DjConsoleDeckTempoControlState
    extends State<DjConsoleDeckTempoControl> {
  double? _previewPercent;
  bool? _keyLockEnabled;
  bool _busy = false;
  bool _dragging = false;
  bool _applyQueued = false;
  double? _queuedPercent;
  bool? _queuedKeyLock;
  Timer? _applyTimer;

  void _queueApply(
    BuildContext context, {
    required MusicProvider music,
    required double percent,
    required bool keyLock,
    bool flush = false,
  }) {
    _queuedPercent = percent;
    _queuedKeyLock = keyLock;
    _applyQueued = true;
    _applyTimer?.cancel();
    _applyTimer = Timer(
      flush ? Duration.zero : const Duration(milliseconds: 45),
      () {
        _applyTimer = null;
        unawaited(_drainApply(context, music));
      },
    );
  }

  Future<void> _drainApply(BuildContext context, MusicProvider music) async {
    if (_busy || !_applyQueued || !mounted) return;
    final percent = _queuedPercent;
    final keyLock = _queuedKeyLock;
    if (percent == null || keyLock == null) return;
    _applyQueued = false;
    final state = music.media3ShadowState;
    final deck = widget.physicalDeckId == 'A' ? state?.deckA : state?.deckB;
    if (state?.djDualDeckMode != true || deck?.mediaId == null) {
      if (mounted && !_dragging) setState(() => _previewPercent = null);
      return;
    }
    final parameters = DjConsoleTempoPolicy.parametersFor(
      percent: percent,
      keyLockEnabled: keyLock,
    );
    if (parameters == null) {
      if (mounted && !_dragging) setState(() => _previewPercent = null);
      return;
    }

    setState(() => _busy = true);
    try {
      await music.setDjDeckPlaybackParameters(
        deckId: widget.physicalDeckId,
        speed: parameters.speed,
        pitch: parameters.pitch,
      );
      if (mounted) setState(() => _keyLockEnabled = keyLock);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tempo update was not applied: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (!_dragging && !_applyQueued) _previewPercent = null;
        });
        if (_applyQueued) {
          _applyTimer?.cancel();
          _applyTimer = Timer(const Duration(milliseconds: 45), () {
            _applyTimer = null;
            unawaited(_drainApply(context, music));
          });
        }
      }
    }
  }

  @override
  void dispose() {
    _applyTimer?.cancel();
    _applyTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = widget.physicalDeckId == 'A'
        ? const Color(0xFF55D6BE)
        : const Color(0xFF8EA7FF);
    return Consumer<MusicProvider>(
      builder: (context, music, _) {
        final state = music.media3ShadowState;
        final deck = widget.physicalDeckId == 'A' ? state?.deckA : state?.deckB;
        final speed = deck?.speed;
        final pitch = deck?.pitch;
        final telemetryValid = speed != null &&
            pitch != null &&
            speed.isFinite &&
            pitch.isFinite &&
            speed >= 0.5 &&
            speed <= 2.0 &&
            pitch >= 0.5 &&
            pitch <= 2.0;
        final percent = telemetryValid
            ? (((speed - 1.0) * 100.0)
                .clamp(-6.0, 6.0).toDouble())
            : 0.0;
        final keyLock = _keyLockEnabled ??
            (telemetryValid
                ? (pitch - 1.0).abs() <= 0.001
                : true);
        final shownPercent = (_previewPercent ?? percent)
            .clamp(-6.0, 6.0).toDouble();
        final canWrite =
            state?.djDualDeckMode == true &&
            deck?.mediaId != null &&
            telemetryValid &&
            music.media3ProviderSessionActive &&
            !music.transitionInProgress &&
            state?.crossfadeStatus != 'starting' &&
            state?.crossfadeStatus != 'fading';
        final textStyle = theme.textTheme.labelSmall?.copyWith(
          color: Colors.white70,
          fontSize: widget.compact ? 8 : 9,
          letterSpacing: .7,
        );

        return Container(
          height: widget.compact ? 38 : 42,
          margin: const EdgeInsets.only(top: 6),
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 5 : 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0A121B),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: accent.withValues(alpha: .24)),
          ),
          child: Row(
            children: [
              Text('TEMPO', style: textStyle?.copyWith(
                color: accent, fontWeight: FontWeight.w900)),
              const SizedBox(width: 4),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: widget.compact ? 4 : 5),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                  ),
                  child: Slider(
                    min: DjConsoleTempoPolicy.minPercent,
                    max: DjConsoleTempoPolicy.maxPercent,
                    divisions: 120,
                    value: shownPercent,
                    onChanged: canWrite
                        ? (value) {
                            setState(() {
                              _dragging = true;
                              _previewPercent = value;
                            });
                            _queueApply(
                              context,
                              music: music,
                              percent: value,
                              keyLock: keyLock,
                            );
                          }
                        : null,
                    onChangeEnd: canWrite
                        ? (value) {
                            _dragging = false;
                            _queueApply(
                              context,
                              music: music,
                              percent: value,
                              keyLock: keyLock,
                              flush: true,
                            );
                          }
                        : null,
                  ),
                ),
              ),
              SizedBox(
                width: widget.compact ? 39 : 46,
                child: Text(
                  telemetryValid
                      ? '${shownPercent >= 0 ? '+' : ''}${shownPercent.toStringAsFixed(1)}%'
                      : '—',
                  textAlign: TextAlign.end,
                  style: textStyle?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: telemetryValid ? Colors.white : Colors.white38,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                keyLock ? Icons.lock_outline : Icons.lock_open_outlined,
                size: widget.compact ? 12 : 14,
                color: keyLock ? accent : Colors.white54,
              ),
              Transform.scale(
                scale: widget.compact ? .62 : .70,
                child: Switch.adaptive(
                  value: keyLock,
                  onChanged: canWrite
                      ? (value) => _queueApply(
                            context,
                            music: music,
                            percent: shownPercent,
                            keyLock: value,
                            flush: true,
                          )
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
