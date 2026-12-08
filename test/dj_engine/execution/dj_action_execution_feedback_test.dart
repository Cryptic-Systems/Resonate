import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/execution/dj_action_execution_feedback.dart';

void main() {
  group('DjActionExecutionFeedback', () {
    test('tracks accepted action progress and completion', () {
      final feedback = DjActionExecutionFeedback(
        actionId: 'fx:outro-echo',
        generation: 7,
      );

      expect(feedback.status, DjActionExecutionStatus.planned);
      expect(feedback.accept(7), isTrue);
      expect(feedback.observeProgress(7, 0.35), isTrue);
      expect(feedback.status, DjActionExecutionStatus.active);
      expect(feedback.observeProgress(7, 0.2), isFalse);
      expect(feedback.observeProgress(7, 0.8), isTrue);
      expect(feedback.complete(7), isTrue);
      expect(feedback.status, DjActionExecutionStatus.completed);
      expect(feedback.progress, 1);
      expect(feedback.accept(7), isFalse);
    });

    test('rejects stale generations and invalid progress', () {
      final feedback = DjActionExecutionFeedback(
        actionId: 'fx:phrase-phaser',
        generation: 11,
      );

      expect(feedback.accept(10), isFalse);
      expect(feedback.accept(11), isTrue);
      expect(feedback.observeProgress(11, double.nan), isFalse);
      expect(feedback.observeProgress(11, 1.1), isFalse);
      expect(feedback.observeProgress(10, 0.5), isFalse);
      expect(feedback.status, DjActionExecutionStatus.accepted);
    });

    test('distinguishes rejection before acceptance from recovery after it', () {
      final rejected = DjActionExecutionFeedback(
        actionId: 'fx:rejected',
        generation: 2,
      );
      expect(rejected.reject(2, 'native_rejected'), isTrue);
      expect(rejected.status, DjActionExecutionStatus.rejected);
      expect(rejected.accept(2), isFalse);

      final recovered = DjActionExecutionFeedback(
        actionId: 'fx:recovered',
        generation: 3,
      );
      expect(recovered.accept(3), isTrue);
      expect(recovered.observeProgress(3, 0.4), isTrue);
      expect(recovered.recover(3, 'transition_owner_changed'), isTrue);
      expect(recovered.status, DjActionExecutionStatus.recovered);
      expect(recovered.reason, 'transition_owner_changed');
      expect(recovered.complete(3), isFalse);
    });

    test('cancellation is terminal and serializable', () {
      final feedback = DjActionExecutionFeedback(
        actionId: 'fx:cancelled',
        generation: 5,
      );
      expect(feedback.cancel(5, 'track_replaced'), isTrue);
      expect(feedback.cancel(5, 'again'), isFalse);
      expect(feedback.toMap(), {
        'actionId': 'fx:cancelled',
        'generation': 5,
        'status': 'cancelled',
        'progress': 0.0,
        'reason': 'track_replaced',
      });
    });
  });
}
