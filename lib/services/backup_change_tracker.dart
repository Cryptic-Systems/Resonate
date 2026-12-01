/// Decouples persisted setting/analysis writes from the backup implementation.
class BackupChangeTracker {
  BackupChangeTracker._();

  static void Function()? _handler;

  static void register(void Function() handler) {
    _handler = handler;
  }

  static void changed() {
    _handler?.call();
  }
}
