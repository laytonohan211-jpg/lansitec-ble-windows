import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/modules/guided/lorawan_setup_page.dart';
import 'package:flutter_blue/modules/guided/lorawan_protocol.dart';
import 'feedback_test.dart' show FakeDevice, FakeService;
import 'lorawan_setup_test.dart' show LoRaField;

class RegistrationField extends LoRaField {
  RegistrationField() : super('ff84');
  @override Future<List<int>> read({int timeout=15}) async {
    reads++;
    return utf8.encode(sent.isEmpty ? 'APP protocol' : '1620A030003C780B06');
  }
}
void main() {
  testWidgets('gateway query populates empty fields and keeps user edits', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600,2000));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final device=FakeDevice(), c=RegistrationField();
    await tester.pumpWidget(MaterialApp(home:LoRaSetupPage(device:device,
      services:[FakeService([c])],initialModel:LoRaModel.gateway)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1),'60');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.ensureVisible(find.text('Read current configuration'));
    await tester.tap(find.text('Read current configuration'));
    await tester.pump();
    for (var i=0;i<12;i++) { await tester.pump(const Duration(milliseconds:500)); }
    final dynamic state=tester.state(find.byType(LoRaSetupPage));
    expect(state.busy,false,reason:'${state.registrationStatus}; trace=${state.registrationTrace}; reads=${c.reads}; sent=${c.sent.map(utf8.decode).toList()}');
    expect(c.sent.map(utf8.decode),['A20000']);
    final fields=tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller!.text,'3600');
    expect(fields[1].controller!.text,'60');
    expect(find.textContaining('Current configuration received:'),findsOneWidget);
    await tester.pumpWidget(const SizedBox()); await device.changes.close();
  });
}

