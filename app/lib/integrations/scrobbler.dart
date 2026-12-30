/// Stage 5 integration contracts for Trakt / Simkl scrobbling.
/// No network requests are issued unless the user explicitly connects an account.
abstract interface class ScrobblerClient {
  String get providerName;
  bool get isConnected;

  Future<void> markWatching({
    required String title,
    required int progressPercent,
    int? year,
    int? season,
    int? episode,
  });

  Future<void> markStopped({
    required String title,
    required int progressPercent,
    int? year,
    int? season,
    int? episode,
  });
}

class DisabledScrobbler implements ScrobblerClient {
  const DisabledScrobbler(this.providerName);

  @override
  final String providerName;

  @override
  bool get isConnected => false;

  @override
  Future<void> markWatching({
    required String title,
    required int progressPercent,
    int? year,
    int? season,
    int? episode,
  }) async {}

  @override
  Future<void> markStopped({
    required String title,
    required int progressPercent,
    int? year,
    int? season,
    int? episode,
  }) async {}
}
