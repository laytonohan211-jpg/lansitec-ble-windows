import 'package:flutter_blue/utils/app_version.dart';
import 'battery_info.dart';
import 'log_debug_page.dart';
import 'livestock_setup_page.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'device_profile.dart' show shortUuid;
import 'disconnect_guard.dart';
import 'lorawan_protocol.dart';
import 'lora_registration.dart';

class LoRaSetupPage extends StatefulWidget {
  final BluetoothDevice device;
  final List<BluetoothService> services;
  final LoRaModel? initialModel;
  const LoRaSetupPage({super.key, required this.device, required this.services, this.initialModel});
  @override
  State<LoRaSetupPage> createState() => _LoRaSetupPageState();
}

class _LoRaSetupPageState extends State<LoRaSetupPage> {
  String? battery;
  final values = <String, String>{};
  final editors = <String, TextEditingController>{};
  StreamSubscription<BluetoothConnectionState>? connection;
  LoRaModel? model;
  bool expectedDisconnect = false;
  bool busy = false, linked = false, confirming = false;
  String status = 'Reading available settings…';
  String sendStatus = '';
  String registrationStatus = '';
  final registrationTrace = <String>[];

  void showSendStatus(String message) {
    if (!mounted) return;
    setState(() { status = message; sendStatus = message; });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 8)));
  }
  int generation = 0;
  Map<String, BluetoothCharacteristic> get characteristics => {
    for (final s in widget.services)
      if (shortUuid(s.uuid.str) == 'fff0')
      for (final c in s.characteristics)
        if (loRaFields.containsKey(shortUuid(c.uuid.str))) shortUuid(c.uuid.str): c,
  };

  @override
  void initState() {
    super.initState();
    linked = widget.device.isConnected;
    if (widget.initialModel != null) choose(widget.initialModel);
    connection = widget.device.connectionState.listen((s) {
      if (!mounted) return;
      setState(() {
        linked = s == BluetoothConnectionState.connected;
        if (!linked) {
          generation++;
          values.clear();
          battery=null;
          status = 'Disconnected. Reconnect to read current settings.';
        }
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => read());
  }

  @override
  void dispose() {
    generation++;
    connection?.cancel();
    for (final c in editors.values) { c.dispose(); }
    super.dispose();
  }

  void choose(LoRaModel? next) {
    for (final c in editors.values) { c.dispose(); }
    editors.clear();
    if (next != null) {
      for (final p in loRaParameters(next)) {
        editors[p.key] = TextEditingController();
      }
      if (next == LoRaModel.container) {
        editors['uuid'] = TextEditingController();
      }
    }
    setState(() { model = next; sendStatus = ''; });
  }

  Future<void> read() async {
    if (!mounted || busy || !linked) return;
    final epoch = generation;
    setState(() { busy = true; values.clear(); status = 'Reading available settings…'; });
    battery=null;
    final level=await readBattery(widget.services, log: characteristics['ff86'], active:()=>mounted && linked && epoch==generation);
    if(!mounted || !linked || epoch!=generation){if(mounted)setState(()=>busy=false);return;}
    setState(()=>battery=level);
    var count = 0;
    for (final entry in characteristics.entries) {
      if (!mounted || epoch != generation) break;
      final c = entry.value;
      if (!c.properties.read || entry.key == 'ff85' || entry.key == 'ff86') {
        values[entry.key] = '—';
        continue;
      }
      String text;
      try {
        text = loRaReadValue(await c.read(timeout: 5));
        count++;
      } catch (e) {
        text = 'Read failed';
      }
      if (!mounted || epoch != generation) break;
      setState(() => values[entry.key] = text);
    }
    if (mounted) setState(() {
      busy = false;
      if (epoch == generation) status = 'Read $count fields.';
    });
  }

  Future<void> send({bool reboot = false}) async {
    if (model == null || busy || confirming || !linked) return;
    final c = characteristics['ff84'];
    if (c == null || (!c.properties.write && !c.properties.writeWithoutResponse)) return;
    String command;
    try {
      command = reboot ? loRaReboot(model!) : loRaSettings(model!, {
        for (final e in editors.entries) e.key: e.value.text,
      });
    } on FormatException catch (e) {
      showSendStatus(e.message);
      return;
    }
    confirming = true;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(reboot ? 'Reboot device?' : 'Send complete configuration?'),
      content: SingleChildScrollView(child: Text(
        '${loRaModelLabel(model!)}\n\n${reboot ? 'Bluetooth will disconnect.' : 'Apply all the settings below?\n\n${loRaParameters(model!).map((p) => '${p.label}: ${editors[p.key]!.text}').join('\n')}${editors.containsKey('uuid') ? '\nUUID: ${editors['uuid']!.text}' : ''}'}\n\nCommand: $command\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
      ],
    ));
    confirming = false;
    if (!mounted || ok != true) return;
    if (!linked) {
      showSendStatus('Device disconnected. Reconnect before sending settings.');
      return;
    }
    if (busy) return;
    final epoch = generation;
    setState(() { busy = true; expectedDisconnect = reboot; status = 'Sending…'; sendStatus = status; });
    try {
      await c.write(loRaWire(command), withoutResponse: !c.properties.write, timeout: 8);
      if (mounted && epoch == generation) showSendStatus(
        reboot ? 'Restart requested' : c.properties.write
          ? 'Bluetooth write acknowledged. Settings not yet verified.'
          : 'Sent. Device confirmation not received.');
    } catch (e) {
      showSendStatus('Could not confirm delivery: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> readRegistration() async {
    if (busy || !linked || !canRequestRegistration(model)) return;
    final selected = model!, epoch = generation;
    final config = characteristics['ff84'];
    if (config == null || !(config.properties.write || config.properties.writeWithoutResponse)) return;
    setState(() { busy = true; registrationStatus = 'Requesting current configuration…'; registrationTrace.clear(); });
    bool active() => mounted && linked && epoch == generation;
    final events = StreamController<(String, List<int>)>.broadcast(sync: true);
    final subscriptions = <StreamSubscription<List<int>>>[];
    final owned = <BluetoothCharacteristic>[];
    final readers = <String, Future<List<int>> Function()>{};
    final baseline = <String, List<int>>{};
    try {
      for (final id in ['ff84', 'ff86']) {
        final c = characteristics[id];
        if (c == null || !active()) continue;
        if (c.properties.read) {
          baseline[id] = await c.read(timeout: 3);
          readers[id] = () => c.read(timeout: 3);
        }
        if (c.properties.notify || c.properties.indicate) {
          subscriptions.add(c.onValueReceived.listen((bytes) { if (!events.isClosed) events.add((id, bytes)); }));
          if (!c.isNotifying) {
            await c.setNotifyValue(true, timeout: 3);
            owned.add(c);
          }
        }
      }
      final result = await requestRegistration(model: selected,
        write: () => config.write(loRaWire('A20000'), withoutResponse: !config.properties.write, timeout: 5),
        reads: readers, notifications: events.stream, baseline: baseline, active: active);
      if (!active()) return;
      registrationTrace.addAll(result.trace);
      // Preserve anything the user has already entered.
      for (final e in result.settings.entries) {
        final editor = editors[e.key];
        if (editor != null && editor.text.trim().isEmpty) editor.text = e.value;
      }
      registrationStatus = result.settings.isEmpty
        ? 'No current configuration received over Bluetooth. Check Log & Debug or the network-server uplink.'
        : 'Current configuration received: ${result.settings.entries.map((e) => '${e.key}: ${e.value} s').join(', ')}. Existing edits kept.';
    } catch (e) {
      if (active()) { registrationStatus = 'Configuration request failed. Copy diagnostics for support.'; registrationTrace.add('$e'); }
    } finally {
      for (final sub in subscriptions) { unawaited(sub.cancel().catchError((Object _) {})); }
      unawaited(events.close());
      for (final c in owned) {
        if (linked) { try { await c.setNotifyValue(false, timeout: 3); } catch (_) {} }
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if(model==LoRaModel.livestock) return LivestockSetupPage(device:widget.device,services:widget.services);
    final config = characteristics['ff84'];
    final canWrite = linked && !busy && config != null &&
        (config.properties.write || config.properties.writeWithoutResponse);
    return DisconnectGuard(expectedDisconnect: expectedDisconnect, connected: linked, busy: busy, child: Scaffold(
      appBar: AppBar(title: const Text('LoRaWAN setup'), actions: [
        logDebugButton(context, widget.device, characteristics['ff86'], busy: busy, onBattery: (value) { if (mounted && linked) setState(() => battery = value); }),
        IconButton(tooltip: 'Read current fields', onPressed: busy || !linked ? null : read, icon: const Icon(Icons.refresh)),
        IconButton(tooltip: 'Copy diagnostics', onPressed: () async {
          await Clipboard.setData(ClipboardData(text: redactDiagnostic([
            'Ls BLE Guided $appVersion — LoRaWAN', widget.device.platformName,
            'Selected model: ${model?.name ?? 'none'}', status,
            registrationStatus, ...registrationTrace,
            for (final e in characteristics.entries)
              '${e.key} ${loRaFields[e.key]} read=${e.value.properties.read} write=${e.value.properties.write} withoutResponse=${e.value.properties.writeWithoutResponse}: ${values[e.key] ?? 'not read'}',
          ].join('\n'))));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Diagnostics copied')));
        }, icon: const Icon(Icons.copy)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(widget.device.platformName, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (busy) const LinearProgressIndicator(),
        const ExpansionTile(title: Text('Reporting and connection help'), children: [Padding(padding: EdgeInsets.all(12), child: Text('A Bluetooth connection confirms only the local link. Check LoRaWAN join and uplink reception separately in your network server. For devices with GNSS, heartbeat does not guarantee a new position: check positioning enable, reporting interval and search duration, then verify a timestamped fix outdoors. Use downlinks for this model and transport; do not copy cellular MQTT commands. If reports are missing, copy diagnostics and Log & Debug messages and email alessandro.paperi@lansitec.com with model, firmware and time of the issue.'))]),
        SelectableText(status),
        ListTile(leading:const Icon(Icons.battery_std), title:const Text('Battery'), subtitle:Text(battery??'Not available')),
        const SizedBox(height: 16),
        const Text('Read from device', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        for (final e in characteristics.entries)
          Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(title: Text(loRaFields[e.key]!), subtitle: SelectableText(
              (values[e.key] ?? 'Not read yet').split('\nRaw: ').first.startsWith('Raw: ')
                ? 'Binary value'
                : (values[e.key] ?? 'Not read yet').split('\nRaw: ').first,
            )),
            if ((values[e.key] ?? '').contains('Raw: '))
              ExpansionTile(title: const Text('Raw data'), children: [
                Padding(padding: const EdgeInsets.all(16),
                  child: SelectableText(values[e.key]!.split('Raw: ').last)),
              ]),
          ])),
        const SizedBox(height: 16),
        const Text('Guided configuration', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const Text('Select your device.'),
        const SizedBox(height: 12),
        DropdownButtonFormField<LoRaModel>(
          value: model, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Device family'),
          items: [for (final m in LoRaModel.values) DropdownMenuItem(value: m,
            child: Text(loRaModelLabel(m), overflow: TextOverflow.ellipsis))],
          onChanged: busy ? null : choose,
        ),
        if (canRequestRegistration(model)) ...[
          OutlinedButton(onPressed: canWrite ? readRegistration : null, child: const Text('Read current configuration')),
          if (registrationStatus.isNotEmpty) SelectableText(registrationStatus),
        ],
        if (model != null) ...[
          const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text(
            'Enter every configuration field before sending. Blank fields are not taken from the device. Review all values before applying.')),
          for (final p in loRaParameters(model!))
            Padding(padding: const EdgeInsets.only(bottom: 14), child: TextField(
              controller: editors[p.key], enabled: !busy,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: p.label, helperText: '${p.min}–${p.max}; step ${p.step}'),
            )),
          if (model == LoRaModel.container) TextField(
            controller: editors['uuid'], enabled: !busy,
            decoration: const InputDecoration(labelText: 'Positioning beacon UUID'),
          ),
          const SizedBox(height: 16),
          if (sendStatus.isNotEmpty) Padding(
            padding: const EdgeInsets.only(bottom: 12), child: SelectableText(sendStatus),
          ),
          if (!linked) const Text('Device disconnected. Reconnect to send settings.'),
          FilledButton(onPressed: canWrite ? () => send() : null, child: const Text('Review and send settings')),
          OutlinedButton(onPressed: canWrite ? () => send(reboot: true) : null, child: const Text('Reboot device')),
        ],
      ]),
    ));
  }
}

