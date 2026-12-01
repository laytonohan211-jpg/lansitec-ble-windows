import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/modules/peripherals/peripherals_page.dart';
import 'package:flutter_blue/modules/peripherals/bloc/filter_bloc.dart';
import 'feedback_test.dart' show FakeDevice;
class HangingDisconnectDevice extends FakeDevice {
  @override
  Future<void> disconnect({int timeout = 35, bool queue = true, int androidDelay = 2000}) => Completer<void>().future;
}
void main() {
  testWidgets('Cancel releases connection UI while transport is pending and permits another attempt', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final device = HangingDisconnectDevice()..connected = false;
    await tester.pumpWidget(MaterialApp(home: BlocProvider(create: (_) => FilterBloc(), child: const PeripheralsPage())));
    final dynamic state = tester.state(find.byType(PeripheralsPage));
    state.onConnectPressed(device);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Connecting…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Connecting…'), findsNothing);
    state.onConnectPressed(device);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Connecting…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(); await tester.pump(const Duration(seconds: 36));
    await tester.pumpWidget(const SizedBox());
    await device.changes.close();
  });
}

