// Retry only the initial transport connection, never service/configuration work.
Future<void> initialConnection({
  required Future<void> Function() connect,
  required Future<void> Function() cleanup,
  required bool Function() canceled,
  required void Function(int) attempt,
}) async {
  for (var i = 1; i <= 2; i++) {
    if (canceled()) return;
    attempt(i);
    try { await connect(); return; }
    catch (_) {
      if (canceled() || i == 2) rethrow;
      await cleanup();
      if (canceled()) return;
    }
  }
}
