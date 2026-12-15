import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/utils/lansitec_scan.dart';
import 'package:flutter_blue/utils/initial_connection.dart';

void main() {
  test('vendor filter covers documented aliases but not generic BLE IDs', () {
    for (final name in ['LS_Beacon_V24','Ls_LTE_Tracking_Tag_7510','LansitecLoRaBleGw_0050','ls-nb-tracker','ls beacon']) {
      expect(isLansitecAdvertisement(name, {}), true, reason: name);
    }
    expect(isLansitecAdvertisement('Bose', {0x004c: [2,21]}), false);
    expect(isLansitecAdvertisement('Elsewhere', {}), false);
    final data = [2,22,0xf2,0xa5,0x2d,0x43,0xe0,0xab,0x48,0x9c,0xb6,0x4c,0x4a,0x83,0,0x14,0x67,0x20,0,16,0xd4,0x5b,0xbb,99];
    expect(isLansitecAdvertisement('', {0x004c:data}), true);
    data[2]=0;
    expect(isLansitecAdvertisement('', {0x004c:data}), false);
  });
  test('initial connection retries once after cleanup, never a third time', () async {
    final calls=<String>[];
    await expectLater(initialConnection(connect: () async { calls.add('connect'); throw StateError('down'); },
      cleanup: () async { calls.add('cleanup'); }, canceled: () => false,
      attempt: (n) => calls.add('attempt$n')), throwsStateError);
    expect(calls, ['attempt1','connect','cleanup','attempt2','connect']);
  });
  test('cancel during cleanup prevents the second attempt', () async {
    var canceled=false, attempts=0;
    await initialConnection(connect: () async { attempts++; throw StateError('down'); },
      cleanup: () async { canceled=true; }, canceled: () => canceled, attempt: (_) {});
    expect(attempts,1);
  });
  test('successful initial connection never retries', () async {
    var calls=0;
    await initialConnection(connect: () async { calls++; }, cleanup: () async { fail('cleanup'); },
      canceled: () => false, attempt: (_) {});
    expect(calls,1);
  });
}
