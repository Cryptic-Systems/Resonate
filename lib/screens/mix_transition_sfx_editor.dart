import 'package:flutter/material.dart';

import '../models/dj_sfx_asset_catalog.dart';
import '../models/mix_project.dart';

Future<List<MixProjectSfxCue>?> showMixTransitionSfxEditor({
  required BuildContext context,
  required int transitionDurationMs,
  required List<MixProjectSfxCue> initialCues,
}) async {
  final catalog = await DjSfxAssetCatalog.load();
  final assets = catalog.mixEffects;
  if (assets.isEmpty) {
    throw const FormatException('The DJ SFX catalogue contains no mix effects.');
  }
  if (!context.mounted) return null;
  return showDialog<List<MixProjectSfxCue>>(
    context: context,
    builder: (_) => MixTransitionSfxEditor(
      assets: assets,
      durationMs: transitionDurationMs,
      initialCues: initialCues,
    ),
  );
}

class MixTransitionSfxEditor extends StatefulWidget {
  const MixTransitionSfxEditor({
    required this.assets,
    required this.durationMs,
    required this.initialCues,
  });

  final List<DjSfxAsset> assets;
  final int durationMs;
  final List<MixProjectSfxCue> initialCues;

  @override
  State<MixTransitionSfxEditor> createState() => _MixTransitionSfxEditorState();
}

class _MixTransitionSfxEditorState extends State<MixTransitionSfxEditor> {
  late List<MixProjectSfxCue> _cues;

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

  DjSfxAsset? _asset(String id) {
    for (final asset in widget.assets) {
      if (asset.id == id) return asset;
    }
    return null;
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
                                    final firstAsset = _assetsInCategory(category).first;
                                    setState(() {
                                      _cues[index] = MixProjectSfxCue(
                                        assetId: firstAsset.id,
                                        offsetMs: cue.offsetMs,
                                        gain: cue.gain,
                                        enabled: cue.enabled,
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
                                    setState(() {
                                      _cues[index] = MixProjectSfxCue(
                                        assetId: id,
                                        offsetMs: cue.offsetMs,
                                        gain: cue.gain,
                                        enabled: cue.enabled,
                                      );
                                    });
                                  },
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove sound effect',
                                onPressed: () => setState(() => _cues.removeAt(index)),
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
                              _cues[index] = MixProjectSfxCue(
                                assetId: cue.assetId,
                                offsetMs: value.round(),
                                gain: cue.gain,
                                enabled: cue.enabled,
                              );
                            }),
                          ),
                          Row(
                            children: [
                              const Text('Gain'),
                              Expanded(
                                child: Slider(
                                  min: 0.001,
                                  max: 0.12,
                                  value: cue.gain.clamp(0.001, 0.12).toDouble(),
                                  onChanged: (value) => setState(() {
                                    _cues[index] = MixProjectSfxCue(
                                      assetId: cue.assetId,
                                      offsetMs: cue.offsetMs,
                                      gain: value,
                                      enabled: cue.enabled,
                                    );
                                  }),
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
                              _cues[index] = MixProjectSfxCue(
                                assetId: cue.assetId,
                                offsetMs: cue.offsetMs,
                                gain: cue.gain,
                                enabled: enabled,
                              );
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
                      cue.gain > 0.12)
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
