import '../../utils/lansitec_scan.dart';
import '../../utils/initial_connection.dart';
import 'generic_ble_page.dart';
import 'package:flutter/services.dart';
import '../guided/log_debug_page.dart' show supportInstructions, redactDiagnostic;
import '../../utils/device_search.dart';
import 'dart:async';
import 'dart:io';
import '../../utils/stable_scan_stream.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_blue/modules/peripherals/bloc/filter_bloc.dart';
import 'package:flutter_blue/modules/peripherals/bloc/filter_states.dart';
import 'package:flutter_blue/utils/ble_scan_coordinator.dart';
import 'package:flutter_blue/utils/extra.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:go_router/go_router.dart';

class PeripheralsPage extends StatefulWidget {
  const PeripheralsPage({super.key});

  @override
  State<PeripheralsPage> createState() => _PeripheralsPageState();
}

class _UserCanceledConnection implements Exception {}

class _PeripheralsPageState extends State<PeripheralsPage> {
  late StreamSubscription<List<ScanResult>> _scanResultsSubscription;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController searchController = TextEditingController();

  List<ScanResult> scanResults = [];
  bool lansitecOnly = true;
  Timer? ageTimer;

  @override
  void initState() {
    super.initState();

    ageTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted && !_openingDevice && scanResults.isNotEmpty) setState(() {});
    });
    _scanResultsSubscription = stableScanStream<ScanResult>(
      FlutterBluePlus.scanResults.where((_) => BleScanCoordinator.instance
          .isOwnerActive(BleScanCoordinator.devicesOwner)),
      id: (r) => r.device.remoteId.str,
      compareNew: (a, b) => b.rssi.compareTo(a.rssi),
    ).listen((results) {
      if (mounted) setState(() => scanResults = results);
    });
  }

  @override
  void dispose() {
    ageTimer?.cancel();
    _scrollController.dispose();
    searchController.dispose();
    _scanResultsSubscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BlocBuilder<FilterBloc, FilterState>(
        builder: (context, state) {
          // 获取共享的 rssiEnabled 和 minRssi
          final rssiEnabled = state.rssiEnabled;
          final minRssi = state.minRssi;

          // 计算过滤后的结果
          final searchText = searchController.text.trim().toLowerCase();
          final filteredResults =
              scanResults.where((r) {
                final name = _scanName(r);
                if (lansitecOnly && !isLansitecAdvertisement(name, r.advertisementData.manufacturerData) &&
                    !isLansitecAdvertisement(r.device.platformName, const {})) return false;
                
                if (!matchesDeviceNumber(searchText, [name, r.device.remoteId.str])) {
                  return false;
                }
                if (rssiEnabled && r.rssi < minRssi) return false;
                return true;
              }).toList();
          return Column(
            children: [
              // 上半部分：扫描到的设备 + 输入框
              Padding(
                padding: const EdgeInsets.all(15.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Scanned Devices: ${filteredResults.isNotEmpty ? filteredResults.length : "None"}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    FilterChip(label: const Text('Lansitec only'), selected: lansitecOnly, onSelected: (v) => setState(() => lansitecOnly = v)),
                    const SizedBox(height: 8),

                    // 输入框部分
                    TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        labelText: 'Tracker number, name or Bluetooth address',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 12,
                        ),
                        // 🔹 右侧清空按钮
                        suffixIcon:
                            searchController.text.isEmpty
                                ? null
                                : IconButton(
                                  icon: const Icon(Icons.cancel),
                                  onPressed: () {
                                    searchController.clear();
                                    setState(() {}); // 触发过滤刷新
                                  },
                                ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),

              const Divider(height: 1),

              Expanded(
                child: Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  thickness: 4,
                  radius: const Radius.circular(3),
                  child: ListView.builder(
                    controller: _scrollController,
                    itemCount: filteredResults.length,
                    itemBuilder: (context, index) {
                      final result = filteredResults[index];
                      return Column(
                        key: ValueKey(result.device.remoteId.str),
                        children: [
                          ListTile(
                            key: ValueKey(result.device.remoteId.str),
                            dense: true,
                            visualDensity: const VisualDensity(vertical: -4),
                            title: Text(
                              _scanName(result),
                              style: const TextStyle(fontSize: 14),
                            ),
                            leading: rssiIcon(result.rssi),
                            subtitle: Text(
                              '${result.device.remoteId.str} · ${lastSeenLabel(result.timeStamp, DateTime.now())}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(tooltip: 'Advertising data', icon: const Icon(Icons.info_outline), onPressed: () => showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Advertising snapshot'), content: SingleChildScrollView(child: SelectableText(advertisingReport(result))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]))),
                                IconButton(tooltip: 'Explore BLE', icon: const Icon(Icons.manage_search), onPressed: () => onConnectPressed(result.device, explore: true, advertising: advertisingReport(result))),
                                OutlinedButton(
                                  onPressed: () => onConnectPressed(result.device, scanResult: result),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    side: BorderSide(
                                      color: Colors.blue,
                                      width: 1,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                  child: const Text(
                                    'Connect',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Colors.blue,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            onTap: () {},
                          ),
                          // 🔹 分割线，最后一行不显示
                          if (index != filteredResults.length - 1)
                            const Divider(
                              height: 1,
                              thickness: 0.5,
                              indent: 16,
                              endIndent: 16,
                              color: Colors.grey,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  bool _openingDevice = false;
  int _connectionSession = 0;
  Future<void> _cleanup = Future<void>.value();
  void onConnectPressed(BluetoothDevice device, {bool explore = false, String advertising = '', ScanResult? scanResult}) async {
    if (_openingDevice) return;
    _openingDevice = true;
    final session = ++_connectionSession;
    bool transportStarted = false;
    bool scanHeld = false;
    bool canceledByUser = false;
    bool opened = false;
    final cancellation = Completer<void>();
    final phase = ValueNotifier<String>('Connecting…');
    final resumeScan = BleScanCoordinator.instance.isOwnerActive(BleScanCoordinator.devicesOwner);
    final navigator = Navigator.of(context, rootNavigator: true);
    late final DialogRoute<void> dialog;
    Future<T> guarded<T>(Future<T> operation) => Future.any<T>([
      operation,
      cancellation.future.then<T>((_) => throw _UserCanceledConnection()),
    ]).timeout(const Duration(seconds: 35));
    void closeDialog() {
      if (navigator.mounted && dialog.isActive) navigator.removeRoute(dialog);
    }

    void throwIfCanceled() {
      if (canceledByUser || !mounted) {
        throw _UserCanceledConnection();
      }
    }

    // 显示连接中弹框
    dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return PopScope(canPop: false, child: AlertDialog(scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<String>(valueListenable: phase, builder: (_, value, __) => Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
              const SizedBox(height: 8),
              Text(device.platformName, style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 12),
              const Text(
                'Step 1: Pair & Connect → Confirm connection\n\n'
                'Step 2: Pair & Connect again → Enter password: 116321\n\n'
                'If you changed the device password, use your current password.',
                style: TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
              const SizedBox(
                height: 40,
                width: 40,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Colors.blue,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () {
                    if (canceledByUser) return;
                    canceledByUser = true;
                    if (!cancellation.isCompleted) cancellation.complete();
                    closeDialog();
                  },
                  child: const Text('Cancel', style: TextStyle(fontSize: 14)),
                ),
              ),
            ],
          ),
        ));
      },
    );

    unawaited(navigator.push<void>(dialog));
    unawaited(dialog.completed.then<void>((_) => phase.dispose()));
    try {
      await guarded(_cleanup);
      throwIfCanceled();
      scanHeld = true;
      await guarded(BleScanCoordinator.instance.holdForConnection());
      throwIfCanceled();
      transportStarted = true;
      // 先断开可能残留连接
      try {
        await guarded(device.disconnect(queue: false).timeout(const Duration(seconds: 3)));
        await Future.delayed(const Duration(milliseconds: 300)); // 等待链路释放
      } catch (_) {}
      throwIfCanceled();

      // 2️⃣ 移除残留配对（仅 Android）
      try {
        if (Platform.isAndroid) {
        BluetoothBondState state = await guarded(device.bondState.first);
        if (state == BluetoothBondState.bonded) {
          print("移除旧配对中...");
          await guarded(device.removeBond());
          await Future.delayed(const Duration(milliseconds: 500)); // 等待解除
        }
        }
      } catch (_) {}
      throwIfCanceled();

      await initialConnection(
        canceled: () => canceledByUser || !mounted,
        attempt: (n) => phase.value = n == 1 ? 'Connecting…' : 'Connecting · attempt 2 of 2…',
        connect: () async {
          await guarded(device.connectAndUpdateStream());
          throwIfCanceled();
          await guarded(device.connectionState.firstWhere((s) => s == BluetoothConnectionState.connected));
        },
        cleanup: () async {
          await guarded(device.disconnect(queue: false).timeout(const Duration(seconds: 3)));
          await Future<void>.delayed(const Duration(milliseconds: 700));
          throwIfCanceled();
        },
      );
      throwIfCanceled();
      phase.value = 'Checking pairing…';
      // Pairing is an Android-specific wait; Windows connects directly.
      if (Platform.isAndroid) {
      try {
        await guarded(Future<void>.delayed(const Duration(milliseconds: 500)));
        throwIfCanceled();
        final bond = await guarded(device.bondState.first);
        if (bond == BluetoothBondState.bonding) {
          await guarded(device.bondState
              .firstWhere((s) => s != BluetoothBondState.bonding)
              .timeout(const Duration(seconds: 20)));
        }
      } catch (_) {}
      throwIfCanceled();

      }
      throwIfCanceled();
      // discover
      phase.value = 'Reading device services…';
      final services = await guarded(device.discoverServices());
      throwIfCanceled();

      if (!mounted) return;
      phase.value = 'Ready';
      closeDialog();
      opened = true;
      if (explore) {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GenericBlePage(device: device, services: services, advertising: advertising)));
        await device.disconnect(queue: false).timeout(const Duration(seconds: 3));
        return;
      }
      await context.push(
        '/home/peripheral_characteristics',
        extra: {
          'device': device,
          'services': services,
          'descCache': <String, String?>{},
          'advertisement': scanResult,
        },
      );
    } catch (e) {
      if (e is _UserCanceledConnection || canceledByUser) {
        return;
      }
      if (!mounted) return;
      closeDialog();
      debugPrint("Connect Error ${device.advName}: $e");
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(seconds: 15), content: Text('Connection failed. $supportInstructions'), action: SnackBarAction(label: 'Copy diagnostics', onPressed: () => Clipboard.setData(ClipboardData(text: redactDiagnostic('Connection failed at ${DateTime.now().toIso8601String()}\nDevice: ${device.platformName} (${device.remoteId.str})\n$e'))))));
    } finally {
      closeDialog();
      if (transportStarted && (!opened || canceledByUser || !device.isConnected)) {
        _cleanup = device.disconnect(queue: false, timeout: 3)
            .timeout(const Duration(seconds: 4)).catchError((_) {});
      }
      _openingDevice = false;
      if (scanHeld) {
        BleScanCoordinator.instance.releaseConnectionHold();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (resumeScan && mounted && session == _connectionSession && !device.isConnected) {
          try { await BleScanCoordinator.instance.start(BleScanCoordinator.devicesOwner); } catch (_) {}
        }
      }
    }
  }

  String _scanName(ScanResult result) => result.advertisementData.advName.isNotEmpty
      ? result.advertisementData.advName
      : result.device.platformName.isNotEmpty
          ? result.device.platformName
          : 'Unnamed BLE device';

  Widget rssiIcon(int rssi) {
    // 将 RSSI 映射为 0~5 级信号
    int level = 0;
    if (rssi >= -45) {
      level = 5;
    } else if (rssi >= -55) {
      level = 4;
    } else if (rssi >= -65) {
      level = 3;
    } else if (rssi >= -75) {
      level = 2;
    } else if (rssi >= -85) {
      level = 1;
    } else {
      level = 0;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end, // 底部对齐
      children: [
        // 信号条图标
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(5, (index) {
            return Container(
              width: 2,
              height: (index + 1) * 3.0,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: index < level ? Colors.blue : Colors.grey[300],
                borderRadius: BorderRadius.circular(1),
              ),
            );
          }),
        ),
        const SizedBox(height: 2),
        // RSSI 数值
        Text(
          rssi.toString(),
          style: const TextStyle(fontSize: 10, color: Colors.grey),
        ),
      ],
    );
  }
}
