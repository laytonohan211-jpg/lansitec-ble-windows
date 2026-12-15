import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/modules/guided/device_setup_page.dart';
import 'package:flutter_blue/modules/guided/device_profile.dart';
import 'package:flutter_blue/modules/guided/protocol.dart';
import 'device_setup_test.dart' show Setting;
import 'feedback_test.dart' show FakeDevice, FakeService;

class SavedNetworkField extends Setting {
  SavedNetworkField(super.id);
  String saved = 'old';
  bool failRead = false;
  @override Future<List<int>> read({int timeout = 15}) async {
    if (failRead) throw TimeoutException('firmware busy');
    return utf8.encode(saved);
  }
  @override Future<void> write(List<int> value, {bool withoutResponse = false, bool allowLongWrite = false, int timeout = 15}) async {
    sent.add(List.of(value)); saved = utf8.decode(value);
  }
}

void main() {
  for (final field in {'ff0d':'APN Name', 'ff05':'HostName(URL/IP)'}.entries) {
    testWidgets('${field.value}: verify write, reread, retain unverified draft after timeout', (tester) async {
      final device=FakeDevice(), c=SavedNetworkField(field.key);
      await tester.pumpWidget(MaterialApp(home: DeviceSetupPage(device:device,
        services:[FakeService([c])], radioFamily:RadioFamily.cat1,
        initialModel:models[3], persist:false)));
      await tester.pumpAndSettle();
      final dynamic state=tester.state(find.byType(DeviceSetupPage));
      state.networkDrafts[field.value]='new-value';
      final Future<void> apply=state.run(() async { await state.applyDrafts('0001'); });
      await tester.pumpAndSettle(); await apply;
      expect(c.sent.length,1);
      expect(state.networkCurrent[field.value],'new-value');
      expect(state.networkDrafts,isEmpty);
      final Future<void> refresh=state.run(() async { await state.readCurrentSettings(networkOnly: true); });
      await tester.pumpAndSettle(); await refresh;
      expect(state.networkCurrent[field.value],'new-value');
      c.failRead=true;
      state.networkDrafts[field.value]='not-verified';
      final Future<void> failed=state.run(() async { await state.applyDrafts('0002'); });
      await tester.pumpAndSettle(); await failed;
      expect(c.sent.length,2,reason:'No automatic write replay');
      expect(state.networkCurrent.containsKey(field.value),false);
      expect(state.networkDrafts[field.value],'not-verified');
      expect(state.busy,false);
      c.failRead=false;
      final Future<void> recovered=state.run(() async { await state.readCurrentSettings(networkOnly: true); });
      await tester.pumpAndSettle(); await recovered;
      expect(state.networkCurrent[field.value],'not-verified');
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox());
      await device.changes.close(); await c.values.close();
    });
  }
}
