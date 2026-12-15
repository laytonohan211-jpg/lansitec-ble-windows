import 'dart:async';
import 'dart:io';
import 'package:flutter_blue/utils/app_version.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_blue/modules/guided/battery_info.dart';
import 'package:flutter_blue/modules/guided/snapshot.dart';
import 'package:flutter_blue/modules/guided/profile_selection.dart';
import 'package:flutter_blue/modules/guided/lorawan_protocol.dart';
import 'package:flutter_blue/modules/guided/lora_registration.dart';

void main() {
  test('diagnostic version matches package version', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('version: $appVersion+33'));
  });
  test('B003 V24 advertising uses final percent byte, never calibrated RSSI', () {
    final bytes=[0x02,0x16,0xF2,0xA5,0x2D,0x43,0xE0,0xAB,0x48,0x9C,0xB6,0x4C,0x4A,0x83,0x00,0x14,0x67,0x20,0x00,0x10,0xD4,0x5B,0xBB,0x63];
    expect(beaconAdvertisingPercent({0x4c:bytes}),'99%');
    expect(beaconAdvertisingPercent({0x4c:bytes.sublist(0,23)}),isNull);
    expect(beaconAdvertisingPercent({0x4c:[...bytes.take(23),101]}),isNull);
    expect(beaconAdvertisingPercent({0x1234:bytes}),isNull);
    expect(beaconAdvertisingPercent({0x4c:[2,0x15,...bytes.skip(2)]}),'99%');
  });
  test('V0215 battery is explicit, never inferred from voltage or unrelated percentages', () {
    expect(batteryFromLog('[2BB3]:Version(V0215)\n(Period,Idle,Offline,3.09V(12%))'), '12%');
    expect(batteryFromLog('Version(V0215)(Period,Running,Online,3.57V[100%])'), '100%');
    for (final invalid in ['3.09V', 'Progress 12%', '3.09V(112%)', '3.09V(12%) 3.57V(100%)', 'BB']) {
      expect(batteryFromLog(invalid), isNull);
    }
  });
  test('Compact LoRaBleGw is gateway; conflicting names stay manual', () {
    expect(detectLoRaModel('LansitecLoRaBleGw_000C'), LoRaModel.gateway);
    expect(detectLoRaModel('LansitecLoRaBadge_1681'), LoRaModel.badge);
    expect(detectLoRaModel('LansitecLoRaBleGw_Badge'), isNull);
  });
  test('documented gateway registration decodes only its two guided settings', () {
    expect(gatewayRegistration(utf8.encode('1620A030003C780B06\u0000\u0000')), {'ble': '300', 'heartbeat': '3600'});
    expect(gatewayRegistration([0x16,0x20,0xa0,0x30,0,0x3c,0x78,0x0b,6]), {'ble': '300', 'heartbeat': '3600'});
    for (final text in ['APP protocol', 'A20000', 'Configuration success', '1620A030003C000B06', '1620A030003C780B0600']) {
      expect(gatewayRegistration(utf8.encode(text)), isEmpty);
    }
  });
  test('tracking notification during settle avoids redundant read and paces next query', () async {
    final stream=StreamController<List<int>>.broadcast(sync:true);
    var readCalls=0;
    final writes=<DateTime>[];
    final timers=<Timer>[];
    final result=await queryTrackingOnce(model:'LTE Cat-1 Container Tracker',maxBytes:244,nextId:()=>1,
      requestedIds:[1,2],settle:const Duration(milliseconds:25),commandGap:const Duration(milliseconds:20),
      write:(cmd)async {
        writes.add(DateTime.now());
        timers.add(Timer(const Duration(milliseconds:5),()=>stream.add(utf8.encode(cmd=='B0010000'?'3630303130304630':'3630303230303738'))));
      },read:()async {readCalls++;return [];},notifications:stream.stream,notify:(_)async{},
      canNotify:true,alreadyNotifying:true,active:()=>true);
    expect(result.values,{1:'00F0',2:'0078'});
    expect(readCalls,0);
    expect(writes[1].difference(writes[0]).inMilliseconds,greaterThanOrEqualTo(40));
    for(final timer in timers) {timer.cancel();} await stream.close();
  });
  test('B003 transport failure retains first values, exact error and stops further writes', () async {
    final sent=<String>[];
    var response='';
    final result=await queryTrackingOnce(model:'LTE Cat-1 Container Tracker',maxBytes:244,nextId:()=>1,
      requestedIds:[1,2,3,4],settle:Duration.zero,commandGap:Duration.zero,
      write:(cmd)async {sent.add(cmd);if(cmd=='B0030000')throw StateError('ATT transport rejected');response=cmd=='B0010000'?'600100F0':'60020078';},
      read:()async=>utf8.encode(response),notifications:const Stream.empty(),notify:(_)async{},
      canNotify:false,alreadyNotifying:false,active:()=>true);
    expect(sent,['B0010000','B0020000','B0030000']);
    expect(result.values,{1:'00F0',2:'0078'});
    expect(result.stopReason,contains('write failed for B003'));
    expect(result.stopReason,contains('ATT transport rejected'));
  });
  test('registration query: unchanged cache and command echo are not current settings', () async {
    final result=await requestRegistration(model:LoRaModel.gateway,write:()async{},
      reads:{'ff84':()async=>utf8.encode('1620A030003C780B06')},
      baseline:{'ff84':utf8.encode('1620A030003C780B06')},
      notifications:const Stream.empty(),active:()=>true,wait:Duration.zero);
    expect(result.settings,isEmpty);
    expect(result.trace.join(),contains('unchanged'));
  });
  test('registration query receives new gateway data without configuration writes', () async {
    final stream=StreamController<(String,List<int>)>.broadcast(sync:true);
    var writes=0;
    final result=await requestRegistration(model:LoRaModel.gateway,
      write:()async {writes++;stream.add(('ff84',utf8.encode('1620A030003C780B06')));},
      reads:{},notifications:stream.stream,active:()=>true);
    expect(writes,1);expect(result.settings['heartbeat'],'3600');await stream.close();
  });
}
