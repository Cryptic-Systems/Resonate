import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Publishes truthful long-running task state to Android's notification shade.
/// Missing notification permission is a normal no-op; task execution must not
/// depend on the user allowing notifications.
class TaskNotificationService {
  TaskNotificationService._();

  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/media_store');

  static Future<void> update({
    required String taskId,
    required String title,
    required String detail,
    required String status,
    required bool ongoing,
    int? progress,
    int? progressMax,
  }) async {
    try {
      await _channel.invokeMethod<bool>('updateTaskNotification', {
        'taskId': taskId,
        'title': title,
        'detail': detail.length > 240 ? detail.substring(0, 237) + '…' : detail,
        'status': status,
        'ongoing': ongoing,
        if (progress != null) 'progress': progress,
        if (progressMax != null) 'progressMax': progressMax,
      });
    } on PlatformException catch (error) {
      debugPrint('Could not publish $taskId task notification: ${error.message}');
    } on MissingPluginException {
      // Non-Android platforms and tests do not have the native publisher.
    } catch (error) {
      debugPrint('Task notification update failed for $taskId: $error');
    }
  }

  static Future<void> cancel(String taskId) async {
    try {
      await _channel.invokeMethod<bool>('cancelTaskNotification', {
        'taskId': taskId,
      });
    } on PlatformException catch (error) {
      debugPrint('Could not cancel $taskId task notification: ${error.message}');
    } on MissingPluginException {
      // Non-Android platforms and tests do not have the native publisher.
    } catch (error) {
      debugPrint('Task notification cancellation failed for $taskId: $error');
    }
  }
}
