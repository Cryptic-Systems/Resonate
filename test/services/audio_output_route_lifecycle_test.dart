import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/audio_output_route.dart';

void main() {
  test('selected output route is refreshed when app resumes', () {
    expect(
      AudioOutputRouteService.shouldRefreshOnLifecycleState(
        AppLifecycleState.resumed,
      ),
      isTrue,
    );
  });

  test('background lifecycle transitions do not trigger route refresh', () {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      expect(
        AudioOutputRouteService.shouldRefreshOnLifecycleState(state),
        isFalse,
        reason: 'Unexpected refresh for $state',
      );
    }
  });
}
