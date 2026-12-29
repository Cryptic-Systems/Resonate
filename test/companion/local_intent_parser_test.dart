import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/local_intent_parser.dart';

void main() {
  group('LocalIntentParser Companion scope boundary', () {
    final parser = LocalIntentParser();

    test('mix generation and evolution requests are explicitly excluded', () {
      for (final request in [
        'create a mix for me',
        'create a mix like this',
        'make a relaxing mix',
        'evolve my DJ mix',
        'rebuild the current mix',
        'make a mix',
        'generate a mix',
        'evolve mix',
        'refine mix',
        'edit mix',
        'rebuild mix',
      ]) {
        expect(
          parser.parse(request).action,
          CompanionAction.excludedRequest,
          reason: request,
        );
      }
    });

    test('export requests are explicitly excluded', () {
      expect(
        parser.parse('export my playlist').action,
        CompanionAction.excludedRequest,
      );
    });

    test('supported legacy intents remain available', () {
      expect(parser.parse('more like this').action, CompanionAction.similarToCurrent);
      expect(parser.parse('more adventurous').action, CompanionAction.increaseExploration);
      expect(parser.parse('more familiar').action, CompanionAction.decreaseExploration);
      expect(parser.parse('explain this session').action, CompanionAction.explainSession);
      expect(parser.parse('play my top pick').action, CompanionAction.playTopRecommendation);
      expect(parser.parse('avoid this artist').action, CompanionAction.avoidArtist);
    });

    test('playlist wording is not silently treated as mix generation', () {
      expect(parser.parse('show me my playlist').action, CompanionAction.unknown);
      expect(parser.parse('play my playlist').action, CompanionAction.unknown);
    });
  });
}
