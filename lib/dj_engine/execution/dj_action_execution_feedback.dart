/// Lifecycle feedback for one generation-bound Automatic DJ action.
///
/// The planner owns intent; this tracker records what the playback engine
/// actually accepted and what the transition loop later observed. A stale
/// generation can never mutate the current action, and terminal outcomes
/// cannot be silently re-armed.
enum DjActionExecutionStatus {
  planned,
  accepted,
  active,
  recoveryRequired,
  completed,
  rejected,
  recovered,
  cancelled,
}

class DjActionExecutionFeedback {
  DjActionExecutionFeedback({
    required this.actionId,
    required this.generation,
  }) : assert(actionId != '');

  final String actionId;
  final int generation;

  DjActionExecutionStatus _status = DjActionExecutionStatus.planned;
  double _progress = 0;
  String? _reason;

  DjActionExecutionStatus get status => _status;
  double get progress => _progress;
  String? get reason => _reason;
  bool get isTerminal => const {
    DjActionExecutionStatus.completed,
    DjActionExecutionStatus.rejected,
    DjActionExecutionStatus.recovered,
    DjActionExecutionStatus.cancelled,
  }.contains(_status);

  bool accept(int generation) {
    if (!_matches(generation) || _status != DjActionExecutionStatus.planned) {
      return false;
    }
    _status = DjActionExecutionStatus.accepted;
    return true;
  }

  bool observeProgress(int generation, double progress) {
    if (!_matches(generation) ||
        !progress.isFinite ||
        progress < 0 ||
        progress > 1 ||
        (_status != DjActionExecutionStatus.accepted &&
            _status != DjActionExecutionStatus.active) ||
        progress < _progress) {
      return false;
    }
    _progress = progress;
    _status = DjActionExecutionStatus.active;
    return true;
  }

  bool complete(int generation) {
    if (!_matches(generation) ||
        (_status != DjActionExecutionStatus.accepted &&
            _status != DjActionExecutionStatus.active)) {
      return false;
    }
    _progress = 1;
    _status = DjActionExecutionStatus.completed;
    return true;
  }

  bool reject(int generation, String reason) {
    if (!_matches(generation) || _status != DjActionExecutionStatus.planned) {
      return false;
    }
    _reason = reason;
    _status = DjActionExecutionStatus.rejected;
    return true;
  }

  bool recover(int generation, String reason) {
    if (!_matches(generation) ||
        (_status != DjActionExecutionStatus.accepted &&
            _status != DjActionExecutionStatus.active &&
            _status != DjActionExecutionStatus.recoveryRequired)) {
      return false;
    }
    _reason = reason;
    _status = DjActionExecutionStatus.recovered;
    return true;
  }

  bool noteRecoveryFailure(int generation, String reason) {
    if (!_matches(generation) ||
        (_status != DjActionExecutionStatus.accepted &&
            _status != DjActionExecutionStatus.active &&
            _status != DjActionExecutionStatus.recoveryRequired)) {
      return false;
    }
    _reason = reason;
    _status = DjActionExecutionStatus.recoveryRequired;
    return true;
  }

  bool cancel(int generation, String reason) {
    if (!_matches(generation) || isTerminal) return false;
    _reason = reason;
    _status = DjActionExecutionStatus.cancelled;
    return true;
  }

  Map<String, Object?> toMap() => {
    'actionId': actionId,
    'generation': generation,
    'status': _status.name,
    'progress': _progress,
    if (_reason != null) 'reason': _reason,
  };

  bool _matches(int candidateGeneration) => candidateGeneration == generation;
}
