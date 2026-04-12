enum LockOverlayRouteAction { none, push, replace }

class LockOverlaySession {
  const LockOverlaySession({
    required this.sessionId,
    required this.packageName,
    required this.requiredCorrectAnswers,
    required this.relockIntervalMinutes,
    required this.quizTypeIds,
    required this.sourceFiles,
    required this.createdAt,
    required this.lastActivatedAt,
  });

  final String sessionId;
  final String packageName;
  final int requiredCorrectAnswers;
  final int relockIntervalMinutes;
  final List<String> quizTypeIds;
  final List<String> sourceFiles;
  final DateTime createdAt;
  final DateTime lastActivatedAt;

  static LockOverlaySession? fromPayload(
    Map<String, dynamic>? payload, {
    DateTime? now,
  }) {
    if (payload == null || payload['showLockOverlay'] != true) {
      return null;
    }

    final normalizedPackageName =
        (payload['lockedPackage'] as String?)?.trim() ?? '';
    if (normalizedPackageName.isEmpty) {
      return null;
    }

    final activatedAt = now ?? DateTime.now();
    return LockOverlaySession(
      sessionId:
          '${normalizedPackageName.toLowerCase()}|${activatedAt.microsecondsSinceEpoch}',
      packageName: normalizedPackageName,
      requiredCorrectAnswers:
          (payload['requiredCorrectAnswers'] as int?)?.clamp(1, 100) ?? 3,
      relockIntervalMinutes:
          (payload['relockIntervalMinutes'] as int?)?.clamp(1, 240) ?? 10,
      quizTypeIds: (payload['quizTypes'] as List<dynamic>? ?? const <dynamic>[])
          .map((value) => value.toString().trim().toLowerCase())
          .where((value) => value.isNotEmpty)
          .toList(growable: false),
      sourceFiles:
          (payload['sourceFiles'] as List<dynamic>? ?? const <dynamic>[])
              .map((value) => value.toString().trim())
              .where((value) => value.isNotEmpty)
              .toList(growable: false),
      createdAt: activatedAt,
      lastActivatedAt: activatedAt,
    );
  }

  LockOverlaySession refreshedFrom(LockOverlaySession next) {
    return LockOverlaySession(
      sessionId: sessionId,
      packageName: packageName,
      requiredCorrectAnswers: next.requiredCorrectAnswers,
      relockIntervalMinutes: next.relockIntervalMinutes,
      quizTypeIds: next.quizTypeIds,
      sourceFiles: next.sourceFiles,
      createdAt: createdAt,
      lastActivatedAt: next.lastActivatedAt,
    );
  }
}

class LockOverlayRoutingDecision {
  const LockOverlayRoutingDecision._({
    required this.action,
    this.session,
    this.routeGeneration,
  });

  const LockOverlayRoutingDecision.none()
    : this._(action: LockOverlayRouteAction.none);

  const LockOverlayRoutingDecision.present({
    required LockOverlayRouteAction action,
    required LockOverlaySession session,
    required int routeGeneration,
  }) : this._(
         action: action,
         session: session,
         routeGeneration: routeGeneration,
       );

  final LockOverlayRouteAction action;
  final LockOverlaySession? session;
  final int? routeGeneration;

  bool get shouldPresent =>
      action != LockOverlayRouteAction.none &&
      session != null &&
      routeGeneration != null;
}

class LockOverlaySessionRouter {
  final Map<String, LockOverlaySession> _sessionsByPackage =
      <String, LockOverlaySession>{};
  LockOverlaySession? _displayedSession;
  int _routeGeneration = 0;

  LockOverlaySession? get displayedSession => _displayedSession;

  LockOverlaySession? sessionForPackage(String packageName) {
    final normalizedPackageName = packageName.trim();
    if (normalizedPackageName.isEmpty) {
      return null;
    }
    return _sessionsByPackage[normalizedPackageName];
  }

  LockOverlayRoutingDecision activateFromPayload(
    Map<String, dynamic>? payload, {
    DateTime? now,
  }) {
    final incomingSession = LockOverlaySession.fromPayload(payload, now: now);
    if (incomingSession == null) {
      return const LockOverlayRoutingDecision.none();
    }

    final existingSession = _sessionsByPackage[incomingSession.packageName];
    final nextSession =
        existingSession?.refreshedFrom(incomingSession) ?? incomingSession;
    _sessionsByPackage[nextSession.packageName] = nextSession;

    final currentSession = _displayedSession;
    if (currentSession?.packageName == nextSession.packageName) {
      return const LockOverlayRoutingDecision.none();
    }

    _displayedSession = nextSession;
    _routeGeneration += 1;
    return LockOverlayRoutingDecision.present(
      action: currentSession == null
          ? LockOverlayRouteAction.push
          : LockOverlayRouteAction.replace,
      session: nextSession,
      routeGeneration: _routeGeneration,
    );
  }

  bool completeDisplayedRoute({required int routeGeneration}) {
    if (routeGeneration != _routeGeneration) {
      return false;
    }
    _displayedSession = null;
    return true;
  }
}
