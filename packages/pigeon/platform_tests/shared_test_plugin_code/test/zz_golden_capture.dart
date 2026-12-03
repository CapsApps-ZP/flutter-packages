// TEMPORARY golden-capture helper — NOT committed. Prints the raw Dart
// `toJsonString()` wire bytes for the kitchen fixtures so they can be frozen as
// the cross-language golden consumed by the TypeScript harness. The fixture
// builders are copied verbatim from json_kitchen_roundtrip_test.dart.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_test_plugin_code/src/generated/json_kitchen.gen.dart';

void main() {
  test('capture goldens', () {
    // ignore: avoid_print
    print('===GOLDEN:ksAll===');
    // ignore: avoid_print
    print(_makeKsAll().toJsonString());
    // ignore: avoid_print
    print('===GOLDEN:ksAllNulls===');
    // ignore: avoid_print
    print(_makeKsAllNulls().toJsonString());
    // ignore: avoid_print
    print('===GOLDEN:ksCircle===');
    // ignore: avoid_print
    print(KsCircle(radius: 3.25).toJsonString());
    // ignore: avoid_print
    print('===GOLDEN:ksSquare===');
    // ignore: avoid_print
    print(KsSquare(side: 8).toJsonString());
    // ignore: avoid_print
    print('===GOLDEN:end===');
  });
}

KsAll _makeKsAll() => KsAll(
  i: 1,
  d: 2.5,
  s: 'three',
  b: true,
  bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
  i32: Int32List.fromList(<int>[10, 20, 30]),
  i64: Int64List.fromList(<int>[100, 200]),
  f64: Float64List.fromList(<double>[1.5, 2.5, 3.5]),
  e: KsEnum.betaTwo,
  inner: KsInner(value: 11),
  intList: <int>[1, 2, 3],
  strList: <String>['a', 'b'],
  strIntMap: <String, int>{'x': 1, 'y': 2},
  intDoubleMap: <int, double>{1: 1.1, 2: 2.2},
  nestedInts: <List<int>>[
    <int>[1, 2],
    <int>[3],
  ],
  mapOfLists: <String, List<int>>{
    'p': <int>[1, 2],
    'q': <int>[3],
  },
  enumList: <KsEnum>[KsEnum.alpha, KsEnum.betaTwo],
  innerList: <KsInner>[KsInner(value: 21), KsInner(value: 22)],
  enumKeyMap: <KsEnum, int>{KsEnum.alpha: 1, KsEnum.betaTwo: 2},
  innerValMap: <String, KsInner>{'m': KsInner(value: 31)},
  shape: KsCircle(radius: 9.9),
  shapes: <KsShape>[KsCircle(radius: 1.0), KsSquare(side: 5)],
  nInt: 42,
  nStr: 'notnull',
  nEnum: KsEnum.alpha,
  nInner: KsInner(value: 51),
  nBytes: Uint8List.fromList(<int>[9, 8, 7]),
  nStrList: <String>['s1', 's2'],
  nMap: <String, int>{'k': 9},
  nInnerElemList: <KsInner?>[KsInner(value: 61), null],
  nValMap: <String, int?>{'a': 1, 'b': null},
  nShape: KsSquare(side: 3),
);

KsAll _makeKsAllNulls() => KsAll(
  i: 1,
  d: 2.5,
  s: 'three',
  b: false,
  bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
  i32: Int32List.fromList(<int>[10, 20, 30]),
  i64: Int64List.fromList(<int>[100, 200]),
  f64: Float64List.fromList(<double>[1.5, 2.5, 3.5]),
  e: KsEnum.alpha,
  inner: KsInner(value: 11),
  intList: <int>[1, 2, 3],
  strList: <String>['a', 'b'],
  strIntMap: <String, int>{'x': 1, 'y': 2},
  intDoubleMap: <int, double>{1: 1.1, 2: 2.2},
  nestedInts: <List<int>>[
    <int>[1, 2],
    <int>[3],
  ],
  mapOfLists: <String, List<int>>{
    'p': <int>[1, 2],
    'q': <int>[3],
  },
  enumList: <KsEnum>[KsEnum.alpha, KsEnum.betaTwo],
  innerList: <KsInner>[KsInner(value: 21), KsInner(value: 22)],
  enumKeyMap: <KsEnum, int>{KsEnum.alpha: 1, KsEnum.betaTwo: 2},
  innerValMap: <String, KsInner>{'m': KsInner(value: 31)},
  shape: KsSquare(side: 7),
  shapes: <KsShape>[KsCircle(radius: 1.0), KsSquare(side: 5)],
  nInt: null,
  nStr: null,
  nEnum: null,
  nInner: null,
  nBytes: null,
  nStrList: null,
  nMap: null,
  nInnerElemList: <KsInner?>[null, null],
  nValMap: <String, int?>{'a': null},
  nShape: null,
);
