import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

String bleHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase();
String bleText(List<int> bytes) => utf8.decode(bytes.take(8192).toList(), allowMalformed: true).replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\x7F]'), '');
String advertisingReport(ScanResult r) => [
  'Advertising snapshot: ${DateTime.now().toIso8601String()}',
  'Name: ${r.advertisementData.advName}', 'Device: ${r.device.remoteId.str}', 'RSSI: ${r.rssi} dBm',
  'TX power: ${r.advertisementData.txPowerLevel ?? "Not provided"}',
  'Services: ${r.advertisementData.serviceUuids.join(", ")}',
  for (final e in r.advertisementData.manufacturerData.entries) 'Manufacturer ${e.key.toRadixString(16)}: ${bleHex(e.value)}',
  for (final e in r.advertisementData.serviceData.entries) 'Service data ${e.key}: ${bleHex(e.value)}',
].join('\n');

/// Explicit, read-only exploration. No configuration writes or inferred values.
class GenericBlePage extends StatefulWidget {
  final BluetoothDevice device;
  final List<BluetoothService> services;
  final String advertising;
  const GenericBlePage({super.key, required this.device, required this.services, required this.advertising});
  @override
  State<GenericBlePage> createState() => _GenericBlePageState();
}
class _GenericBlePageState extends State<GenericBlePage> {
  final Map<BluetoothCharacteristic, String> values = {};
  final Map<BluetoothCharacteristic, String> names = {};
  bool busy = false, stopped = false, timedOut = false;
  String status = '';
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => readAll()); }
  @override
  void dispose() { stopped = true; super.dispose(); }
  Future<void> readAll() async {
    if (busy || timedOut) return;
    setState(() { busy = true; stopped = false; status = 'Reading available values…'; });
    try {
      for (final service in widget.services) {
        for (final c in service.characteristics) {
          if (stopped || !mounted || !widget.device.isConnected) return;
          try {
            for (final d in c.descriptors) {
              if (d.uuid.str.toLowerCase().contains('2901')) {
                names[c] = bleText(await d.read().timeout(const Duration(seconds: 5)));
              }
            }
            if (c.properties.read) {
              final bytes = await c.read().timeout(const Duration(seconds: 6));
              values[c] = '${DateTime.now().toIso8601String()}\nHEX: ${bleHex(bytes.take(8192).toList())}\nText: ${bleText(bytes)}';
            }
          } on TimeoutException {
            timedOut = true;
            status = 'Read timed out. Return to the device list and reconnect to retry.';
            return;
          } catch (e) { values[c] = 'Read failed: $e'; }
          if (mounted) setState(() {});
        }
      }
      status = 'Reading completed.';
    } finally { if (mounted) setState(() { busy = false; if (stopped) status = 'Reading stopped.'; }); }
  }
  String properties(BluetoothCharacteristic c) => [if(c.properties.read) 'Read', if(c.properties.write || c.properties.writeWithoutResponse) 'Write', if(c.properties.notify) 'Notify', if(c.properties.indicate) 'Indicate'].join(', ');
  String report() => [widget.advertising, for (final s in widget.services) ...[
    'Service ${s.uuid}', for (final c in s.characteristics) '${names[c] ?? "Characteristic"} ${c.uuid} (${properties(c)})\n${values[c] ?? "Not read"}',
  ]].join('\n\n');
  Future<void> copy() async {
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Copy raw BLE report?'), content: const Text('Raw values may include device identifiers, location or credentials. Review the report before sharing it.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Copy'))]));
    if (approved == true) await Clipboard.setData(ClipboardData(text: report()));
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('BLE explorer · Beta'), actions: [IconButton(onPressed: copy, icon: const Icon(Icons.copy), tooltip: 'Copy raw report')]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Read-only exploration. HEX shows the bytes received; Text is a UTF-8 view.'),
      Text(status),
      Row(children: [TextButton(onPressed: busy || timedOut ? null : readAll, child: const Text('Read again')), if (busy) TextButton(onPressed: () => setState(() => stopped = true), child: const Text('Stop after current read'))]),
      ExpansionTile(title: const Text('Advertising snapshot'), children: [SelectableText(widget.advertising)]),
      for (final s in widget.services) ExpansionTile(initiallyExpanded: true, title: Text('Service ${s.uuid}'), children: [
        for (final c in s.characteristics) ListTile(title: Text(names[c] ?? c.uuid.str), subtitle: SelectableText('${c.uuid}\n${properties(c)}\n${values[c] ?? (c.properties.read ? "Waiting" : "Not readable")}')),
      ]),
    ]));
}
