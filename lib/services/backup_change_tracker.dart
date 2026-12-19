/// Separates portable settings changes from optional user-progress changes.
class BackupChangeTracker {
  BackupChangeTracker._();

  static void Function()? _settingsHandler;
  static void Function()? _progressHandler;

  static void register(
    void Function() settingsHandler, {
    void Function()? onProgressChanged,
  }) {
    _settingsHandler = settingsHandler;
    // Preserve compatibility for tests and older callers that register one
    // handler, while allowing production to gate progress backups on consent.
    _progressHandler = onProgressChanged ?? settingsHandler;
  }

  static void changed({bool progress = false}) {
    (progress ? _progressHandler : _settingsHandler)?.call();
  }
}
