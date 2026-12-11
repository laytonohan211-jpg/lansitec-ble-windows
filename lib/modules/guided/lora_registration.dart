import 'dart:async';
import 'dart:convert';
import 'lorawan_protocol.dart';

// 990-01204 rev 1.0, section 4: 9-byte gateway registration.
// A BLE ACK, command echo, APP protocol or other profile is not registration.
Map<String, String> gatewayRegistration(List<int> input) {
  if (input.length > 8192) return {};
  var bytes = input;
  for (var depth = 0; depth < 2; depth++) {
    if (bytes.length == 9 && bytes.first >> 4 == 1) break;
    try {
      final text = utf8.decode(bytes).replaceAll(RegExp(r'\x00+$'), '').trim();
      if (!RegExp(r'^(?:[0-9a-fA-F]{2}\s*)+$').hasMatch(text)) return {};
      final hex = text.replaceAll(RegExp(r'\s'), '');
      bytes = [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
    } catch (_) { return {}; }
  }
  if (bytes.length != 9 || bytes.first >> 4 != 1 || bytes[6] == 0 || bytes[3] >> 4 > 5) return {};
  return {'ble': '${((bytes[4] << 8) | bytes[5]) * 5}', 'heartbeat': '${bytes[6] * 30}'};
}

bool canRequestRegistration(LoRaModel? model) =>
    [LoRaModel.gateway, LoRaModel.badge, LoRaModel.asset].contains(model);

class RegistrationResult {
  final Map<String, String> settings;
  final List<String> trace;
  const RegistrationResult(this.settings, this.trace);
}

// An explicit one-shot request. Owns no Bluetooth state; caller serializes
// subscriptions/read/write and cleans up only subscriptions it enabled.
Future<RegistrationResult> requestRegistration({
  required LoRaModel model,
  required Future<void> Function() write,
  required Map<String, Future<List<int>> Function()> reads,
  required Stream<(String, List<int>)> notifications,
  required bool Function() active,
  Map<String, List<int>> baseline = const {},
  Duration wait = const Duration(seconds: 2),
}) async {
  if (!canRequestRegistration(model)) throw ArgumentError('Unsupported registration request');
  final trace = <String>[], settings = <String, String>{};
  var armed = false;
  final received = Completer<void>();
  void consume(String source, List<int> bytes) {
    if (!armed || !active() || bytes.isEmpty || bytes.every((b) => b == 0)) return;
    if (trace.length < 12) trace.add('$source ${loRaReadValue(bytes.take(2048).toList())}');
    if (model == LoRaModel.gateway) {
      final parsed = gatewayRegistration(bytes);
      if (parsed.isNotEmpty) {
        settings.addAll(parsed);
        if (!received.isCompleted) received.complete();
      }
    }
  }
  final sub = notifications.listen((event) => consume(event.$1, event.$2), onError: (Object e) { trace.add('Notification error: $e'); });
  try {
    if (!active()) return RegistrationResult(settings, trace);
    armed = true;
    trace.add('TX A20000');
    await write();
    if (!received.isCompleted && active()) {
      try { await received.future.timeout(wait); } on TimeoutException { /* One read fallback below. */ }
    }
    for (final reader in reads.entries) {
      if (!active() || received.isCompleted) break;
      // Read notifications must not masquerade as fresh unsolicited output.
      armed = false;
      final bytes = await reader.value();
      armed = true;
      final old = baseline[reader.key];
      if (old != null && old.length == bytes.length && List.generate(bytes.length, (i) => bytes[i] == old[i]).every((same) => same)) {
        trace.add('${reader.key} unchanged; no fresh configuration response');
      } else {
        consume('${reader.key} READ', bytes);
      }
    }
  } catch (e) { trace.add('Registration request stopped: $e'); }
  finally {
    armed = false;
    // A transport's subscription teardown must not hold the result/UI open.
    unawaited(sub.cancel().catchError((Object _) {}));
  }
  return RegistrationResult(settings, trace);
}

