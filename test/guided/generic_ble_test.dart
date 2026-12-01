import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/modules/peripherals/generic_ble_page.dart';
import 'feedback_test.dart' show FakeDevice, FakeService;
import 'lorawan_setup_test.dart' show LoRaField;
void main() {
  testWidgets('Explorer reads unknown readable fields without writes and continues after denied read', (tester) async {
    final device = FakeDevice();
    final fields = [LoRaField('ff01', fail: true), LoRaField('ff02'), LoRaField('ff03', readable: false)];
    await tester.pumpWidget(MaterialApp(home: GenericBlePage(device: device, services: [FakeService(fields)], advertising: 'Manufacturer data: 01 02')));
    await tester.pumpAndSettle();
    expect(fields[0].reads, 1); expect(fields[1].reads, 1); expect(fields[2].reads, 0);
    expect(fields.every((c) => c.sent.isEmpty), isTrue);
    expect(find.textContaining('EU868'), findsOneWidget);
    expect(find.text('Reading completed.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await device.changes.close();
  });
}
