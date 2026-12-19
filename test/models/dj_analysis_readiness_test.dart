import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/dj_analysis.dart';
import 'package:resonate/models/dj_analysis_readiness.dart';

void main() {
  const analysis = DjAnalysis(
    songId: 'track-1', bpm: 120, bpmConfidence: 0.8, durationMs: 120000);
  DjTrackProfile profile({List<DjWaveformSegment> waveform = const [],
      DjBeatGrid beatGrid = const DjBeatGrid(),
      List<DjEnergyPoint> energy = const []}) => DjTrackProfile(
        songId: 'track-1', durationMs: 120000,
        waveformSegments: waveform, beatGrid: beatGrid, energyCurve: energy);

  test('partial waveform samples are measured but not mistaken for full coverage', () {
    final result = DjAnalysisReadiness.evaluate(
      analysis: analysis,
      profile: profile(waveform: const [
        DjWaveformSegment(startMs: 0, endMs: 8000, peaks: [0.2, 0.7])]),
      hasPsychicReport: true, hasUsablePsychicAnalysis: false);
    expect(result.hasWaveformEvidence, isTrue);
    expect(result.waveformSampleCoverage, closeTo(8000 / 120000, 0.0001));
    expect(
      result.featureCoverage,
      closeTo((1 + 8000 / 120000) / 6, 0.0001),
    );
    expect(result.hasUsablePsychicAnalysis, isFalse);
  });

  test('overlapping intervals are unioned rather than double-counted', () {
    final result = DjAnalysisReadiness.evaluate(
      analysis: analysis,
      profile: profile(waveform: const [
        DjWaveformSegment(startMs: 0, endMs: 10000, peaks: [0.2]),
        DjWaveformSegment(startMs: 5000, endMs: 15000, peaks: [0.4])]),
      hasPsychicReport: true, hasUsablePsychicAnalysis: true);
    expect(result.waveformSampleCoverage, closeTo(0.125, 0.0001));
  });

  test('invalid or empty waveform segments do not count as evidence', () {
    final result = DjAnalysisReadiness.evaluate(
      analysis: analysis,
      profile: profile(waveform: const [
        DjWaveformSegment(startMs: -1, endMs: 1000, peaks: [0.2]),
        DjWaveformSegment(startMs: 1000, endMs: 2000, peaks: []),
        DjWaveformSegment(startMs: 3000, endMs: 2000, peaks: [0.4]),
        DjWaveformSegment(startMs: 4000, endMs: 5000, peaks: [1.4])]),
      hasPsychicReport: true, hasUsablePsychicAnalysis: false);
    expect(result.hasWaveformEvidence, isFalse);
    expect(result.waveformSampleCoverage, 0);
  });

  test('beat grid, energy and Psychic readiness remain independent', () {
    final result = DjAnalysisReadiness.evaluate(
      analysis: analysis,
      profile: profile(
        beatGrid: const DjBeatGrid(bpm: 120, confidence: 0.8),
        energy: const [DjEnergyPoint(timeMs: 1000, value: 0.6)]),
      hasPsychicReport: true, hasUsablePsychicAnalysis: false);
    expect(result.hasUsableTags, isTrue);
    expect(result.hasBeatGrid, isTrue);
    expect(result.hasEnergyProfile, isTrue);
    expect(result.hasUsablePsychicAnalysis, isFalse);
    expect(result.featureCoverage, closeTo(3 / 6, 0.0001));
  });
}
