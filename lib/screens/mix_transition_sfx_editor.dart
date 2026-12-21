import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/dj_sfx_asset_paths.g.dart';
import '../models/dj_sfx_asset_catalog.dart';
import '../models/mix_project.dart';
import '../providers/music_provider.dart';
import '../services/playback_backend.dart';

double mixSfxCueFadeEnvelope({
  required int elapsedMs,
  required int durationMs,
  required int fadeInMs,
  required int fadeOutMs,
}) {
  if (durationMs <= 0 || elapsedMs < 0 || elapsedMs >= durationMs) return 0;
  final fadeIn = fadeInMs > 0
      ? (elapsedMs / fadeInMs).clamp(0.0, 1.0).toDouble()
      : 1.0;
  final remainingMs = durationMs - elapsedMs;
  final fadeOut = fadeOutMs > 0
      ? (remainingMs / fadeOutMs).clamp(0.0, 1.0).toDouble()
      : 1.0;
  return math.min(fadeIn, fadeOut).toDouble();
}

Future<List<MixProjectSfxCue>?> showMixTransitionSfxEditor({
  required BuildContext context,
  required int transitionDurationMs,
  required List<MixProjectSfxCue> initialCues,
}) async {
  final catalog = await DjSfxAssetCatalog.load();
  final assets = catalog.mixEffects;
  MusicProvider? musicProvider;
  try {
    musicProvider = context.read<MusicProvider>();
  } catch (_) {
    // The editor can still edit and save cues when playback is unavailable.
  }
  if (assets.isEmpty) {
    throw const FormatException('The DJ SFX catalogue contains no mix effects.');
  }
  if (!context.mounted) return null;
  return showDialog<List<MixProjectSfxCue>>(
    context: context,
    builder: (_) => MixTransitionSfxEditor(
      assets: assets,
      musicProvider: musicProvider,
      durationMs: transitionDurationMs,
      initialCues: initialCues,
    ),
  );
}

class MixTransitionSfxEditor extends StatefulWidget {
  const MixTransitionSfxEditor({
    required this.assets,
    this.musicProvider,
    required this.durationMs,
    required this.initialCues,
  });

  final List<DjSfxAsset> assets;
  final MusicProvider? musicProvider;
  final int durationMs;
  final List<MixProjectSfxCue> initialCues;

  @override
  State<MixTransitionSfxEditor> createState() => _MixTransitionSfxEditorState();
}

class _MixTransitionSfxEditorState extends State<MixTransitionSfxEditor> {
  late List<MixProjectSfxCue> _cues;
  Timer? _previewTimer;
  Stopwatch? _previewClock;
  String? _previewingAssetId;
  PlaybackAuxiliaryEffectsBackend? _previewBackend;
  int _previewGeneration = 0;

  List<String> get _categories => widget.assets
      .map((asset) => asset.category)
      .toSet()
      .toList()
    ..sort();

  List<DjSfxAsset> _assetsInCategory(String category) => widget.assets
      .where((asset) => asset.category == category)
      .toList(growable: false);

  @override
  void initState() {
    super.initState();
    _cues = List.of(widget.initialCues);
  }

  Future<void> _previewAsset(DjSfxAsset asset, MixProjectSfxCue cue) async {
    final music = widget.musicProvider;
    if (music == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SFX preview is unavailable in this editor context.')),
      );
      return;
    }
    if (music.isPlaying || music.transitionInProgress) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pause playback before previewing a transition sound.')),
      );
      return;
    }
    final approvedDurationMs =
        djSfxAssetDurationsMs[asset.id] ?? asset.durationMs;
    if (cue.fadeInMs < 0 ||
        cue.fadeOutMs < 0 ||
        cue.fadeInMs + cue.fadeOutMs > approvedDurationMs) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SFX fades exceed the selected asset duration.')),
      );
      return;
    }
    final session = music.media3PlaybackSession;
    if (session == null || session is! PlaybackAuxiliaryEffectsBackend) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SFX preview is unavailable because the Media3 playback session is not ready.')),
      );
      return;
    }
    final auxiliary = session as PlaybackAuxiliaryEffectsBackend;
    await _stopPreview();
    final generation = ++_previewGeneration;
    try {
      // The same exact-length and SHA-256 verification used by Automatic DJ
      // must succeed before a manually selected asset reaches Media3.
      await asset.loadVerifiedBytes();
      if (!mounted || generation != _previewGeneration) return;
      await auxiliary.stopAuxiliarySound();
      // Publish ownership before the platform call so dispose can still stop
      // the preview if the dialog closes while Media3 is preparing it.
      _previewBackend = auxiliary;
      await auxiliary.playAuxiliarySound(
        Uri.parse('asset:///flutter_assets/${asset.path}'),
        volume: cue.fadeInMs > 0 ? 0 : cue.gain,
        endPosition: Duration(milliseconds: asset.durationMs),
      );
      if (!mounted || generation != _previewGeneration) {
        await auxiliary.stopAuxiliarySound();
        return;
      }
      final clock = Stopwatch()..start();
      _previewClock = clock;
      setState(() {
        _previewingAssetId = asset.id;
      });
      if (cue.fadeInMs > 0 || cue.fadeOutMs > 0) {
        _previewTimer = Timer.periodic(const Duration(milliseconds: 20), (timer) {
          if (!mounted || generation != _previewGeneration) {
            timer.cancel();
            return;
          }
          final elapsedMs = clock.elapsedMilliseconds;
          if (elapsedMs >= asset.durationMs) {
            timer.cancel();
            clock.stop();
            unawaited(auxiliary.stopAuxiliarySound().catchError((_) {}));
            setState(() {
              _previewingAssetId = null;
              _previewBackend = null;
              _previewClock = null;
            });
            return;
          }
          final envelope = mixSfxCueFadeEnvelope(
            elapsedMs: elapsedMs,
            durationMs: asset.durationMs,
            fadeInMs: cue.fadeInMs,
            fadeOutMs: cue.fadeOutMs,
          );
          final volume = (cue.gain * envelope).toDouble();
          unawaited(auxiliary.setAuxiliarySoundVolume(volume).catchError((_) {}));
        });
      } else {
        _previewTimer = Timer(Duration(milliseconds: asset.durationMs), () {
          if (mounted && generation == _previewGeneration) {
            setState(() {
              _previewingAssetId = null;
              _previewBackend = null;
              _previewClock = null;
            });
          }
        });
      }
    } catch (error) {
      if (generation == _previewGeneration) {
        _previewClock?.stop();
        _previewClock = null;
        final backend = _previewBackend;
        _previewBackend = null;
        if (backend != null) {
          unawaited(backend.stopAuxiliarySound().catchError((_) {}));
        }
      }
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _previewingAssetId = null;
        _previewBackend = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not preview this sound effect: $error')),
      );
    }
  }

  Future<void> _stopPreview() async {
    ++_previewGeneration;
    _previewTimer?.cancel();
    _previewTimer = null;
    _previewClock?.stop();
    _previewClock = null;
    final backend = _previewBackend;
    _previewBackend = null;
    if (mounted) setState(() => _previewingAssetId = null);
    if (backend != null) {
      try {
        await backend.stopAuxiliarySound();
      } catch (_) {}
    }
  }

  DjSfxAsset? _asset(String id) {
    for (final asset in widget.assets) {
      if (asset.id == id) return asset;
    }
    return null;
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _previewClock?.stop();
    _previewClock = null;
    final backend = _previewBackend;
    if (backend != null) unawaited(backend.stopAuxiliarySound().catchError((_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxOffset = (widget.durationMs - 1).clamp(0, 120000);
    return AlertDialog(
      title: const Text('Transition sound effects'),
      content: SizedBox(
        width: 560,
        child: widget.durationMs <= 0
            ? const Text('Set a valid transition duration before adding sound effects.')
            : _cues.isEmpty
                ? const Text('No sound effects on this transition yet.')
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: _cues.length,
                    separatorBuilder: (_, __) => const Divider(height: 20),
                    itemBuilder: (context, index) {
                      final cue = _cues[index];
                      final selectedAsset = _asset(cue.assetId);
                      final assetDurationMs = djSfxAssetDurationsMs[cue.assetId] ?? selectedAsset?.durationMs ?? 0;
                      final fadeInMaxMs = (assetDurationMs - cue.fadeOutMs).clamp(0, assetDurationMs);
                      final fadeOutMaxMs = (assetDurationMs - cue.fadeInMs).clamp(0, assetDurationMs);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: selectedAsset?.category ?? _categories.first,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: 'Category · Sound ${index + 1}',
                                    border: const OutlineInputBorder(),
                                  ),
                                  items: _categories.map((category) =>
                                    DropdownMenuItem<String>(
                                      value: category,
                                      child: Text(
                                        category.replaceAll('-', ' '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ).toList(growable: false),
                                  onChanged: (category) {
                                    if (category == null) return;
                                    unawaited(_stopPreview());
                                    final firstAsset = _assetsInCategory(category).first;
                                    setState(() {
                                      final nextAssetDurationMs = djSfxAssetDurationsMs[firstAsset.id] ?? firstAsset.durationMs;
                                      final fadeInMs = cue.fadeInMs.clamp(0, nextAssetDurationMs).toInt();
                                      final fadeOutMs = cue.fadeOutMs
                                          .clamp(0, nextAssetDurationMs - fadeInMs)
                                          .toInt();
                                      _cues[index] = cue.copyWith(
                                        assetId: firstAsset.id,
                                        fadeInMs: fadeInMs,
                                        fadeOutMs: fadeOutMs,
                                      );
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: selectedAsset?.id ??
                                      _assetsInCategory(_categories.first).first.id,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Sound effect',
                                    border: OutlineInputBorder(),
                                  ),
                                  items: _assetsInCategory(
                                    selectedAsset?.category ?? _categories.first,
                                  ).map((asset) =>
                                    DropdownMenuItem<String>(
                                      value: asset.id,
                                      child: Text(
                                        asset.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ).toList(growable: false),
                                  onChanged: (id) {
                                    if (id == null) return;
                                    unawaited(_stopPreview());
                                    final nextAsset = _asset(id);
                                    if (nextAsset == null) return;
                                    final nextAssetDurationMs = djSfxAssetDurationsMs[nextAsset.id] ?? nextAsset.durationMs;
                                    final fadeInMs = cue.fadeInMs.clamp(0, nextAssetDurationMs).toInt();
                                    final fadeOutMs = cue.fadeOutMs
                                        .clamp(0, nextAssetDurationMs - fadeInMs)
                                        .toInt();
                                    setState(() {
                                      _cues[index] = cue.copyWith(
                                        assetId: id,
                                        fadeInMs: fadeInMs,
                                        fadeOutMs: fadeOutMs,
                                      );
                                    });
                                  },
                                ),
                              ),
                              IconButton(
                                tooltip: _previewingAssetId == selectedAsset?.id
                                    ? 'Stop preview'
                                    : 'Preview sound effect',
                                onPressed: selectedAsset == null || widget.musicProvider == null
                                    ? null
                                    : () => _previewingAssetId == selectedAsset.id
                                        ? _stopPreview()
                                        : _previewAsset(selectedAsset, cue),
                                icon: Icon(_previewingAssetId == selectedAsset?.id
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded),
                              ),
                              IconButton(
                                tooltip: 'Remove sound effect',
                                onPressed: () {
                                  if (_previewingAssetId == cue.assetId) unawaited(_stopPreview());
                                  setState(() => _cues.removeAt(index));
                                },
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ),
                          if (selectedAsset == null)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Text(
                                'This saved asset is no longer in the catalogue. Remove it or choose a replacement.',
                                style: TextStyle(color: Colors.orange),
                              ),
                            ),
                          Row(
                            children: [
                              const Text('Position'),
                              const Spacer(),
                              Text('${(cue.offsetMs / 1000).toStringAsFixed(2)} s'),
                            ],
                          ),
                          Slider(
                            min: 0,
                            max: maxOffset.toDouble().clamp(1, 120000).toDouble(),
                            value: cue.offsetMs.clamp(0, maxOffset).toDouble(),
                            onChanged: (value) => setState(() {
                              _cues[index] = cue.copyWith(offsetMs: value.round());
                            }),
                          ),
                          Row(
                            children: [
                              const Text('Fade in'),
                              Expanded(
                                child: Slider(
                                  min: 0,
                                  max: fadeInMaxMs > 0 ? fadeInMaxMs.toDouble() : 1,
                                  value: cue.fadeInMs.clamp(0, fadeInMaxMs).toDouble(),
                                  onChanged: selectedAsset == null
                                      ? null
                                      : (value) {
                                          unawaited(_stopPreview());
                                          setState(() {
                                            final fadeInMs = value.round();
                                            final fadeOutMs = cue.fadeOutMs
                                                .clamp(0, assetDurationMs - fadeInMs)
                                                .toInt();
                                            _cues[index] = cue.copyWith(
                                              fadeInMs: fadeInMs,
                                              fadeOutMs: fadeOutMs,
                                            );
                                          });
                                        },
                                ),
                              ),
                              Text('${cue.fadeInMs} ms'),
                            ],
                          ),
                          Row(
                            children: [
                              const Text('Fade out'),
                              Expanded(
                                child: Slider(
                                  min: 0,
                                  max: fadeOutMaxMs > 0 ? fadeOutMaxMs.toDouble() : 1,
                                  value: cue.fadeOutMs.clamp(0, fadeOutMaxMs).toDouble(),
                                  onChanged: selectedAsset == null
                                      ? null
                                      : (value) {
                                          unawaited(_stopPreview());
                                          setState(() {
                                            final fadeOutMs = value.round();
                                            final fadeInMs = cue.fadeInMs
                                                .clamp(0, assetDurationMs - fadeOutMs)
                                                .toInt();
                                            _cues[index] = cue.copyWith(
                                              fadeInMs: fadeInMs,
                                              fadeOutMs: fadeOutMs,
                                            );
                                          });
                                        },
                                ),
                              ),
                              Text('${cue.fadeOutMs} ms'),
                            ],
                          ),
                          Row(
                            children: [
                              const Text('Gain'),
                              Expanded(
                                child: Slider(
                                  min: 0.001,
                                  max: 0.12,
                                  value: cue.gain.clamp(0.001, 0.12).toDouble(),
                                  onChanged: (value) {
                                    unawaited(_stopPreview());
                                    setState(() {
                                      _cues[index] = cue.copyWith(gain: value);
                                    });
                                  },
                                ),
                              ),
                              Text(cue.gain.toStringAsFixed(3)),
                            ],
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Enabled'),
                            value: cue.enabled,
                            onChanged: (enabled) => setState(() {
                              _cues[index] = cue.copyWith(enabled: enabled);
                            }),
                          ),
                        ],
                      );
                    },
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton.icon(
          onPressed: _cues.length >= 4 || widget.durationMs <= 0
              ? null
              : () => setState(() {
                    _cues.add(MixProjectSfxCue(
                      assetId: widget.assets.first.id,
                      offsetMs: 0,
                    ));
                  }),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add sound'),
        ),
        FilledButton(
          onPressed: widget.durationMs <= 0 ||
                  _cues.any((cue) =>
                      _asset(cue.assetId) == null ||
                      cue.offsetMs < 0 ||
                      cue.offsetMs >= widget.durationMs ||
                      !cue.gain.isFinite ||
                      cue.gain <= 0 ||
                      cue.gain > 0.12 ||
                      cue.fadeInMs < 0 ||
                      cue.fadeOutMs < 0 ||
                      cue.fadeInMs + cue.fadeOutMs > (djSfxAssetDurationsMs[cue.assetId] ?? _asset(cue.assetId)?.durationMs ?? 0))
              ? null
              : () => Navigator.pop(
                    context,
                    List<MixProjectSfxCue>.unmodifiable(_cues),
                  ),
          child: const Text('Save cues'),
        ),
      ],
    );
  }
}
