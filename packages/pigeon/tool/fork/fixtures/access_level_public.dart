// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Input for check_swift_public_api.sh. Not a normal pigeons/ input: the script
// appends enough extra enums to force the codec overflow path, and passes
// --swift_out to choose the output location.

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(PigeonOptions(swiftOptions: SwiftOptions(accessLevel: 'public')))
enum Color { red, green }

class Payload {
  Payload({required this.name, this.count, this.color});

  String name;
  int? count;
  Color? color;
}

class Empty {}

@SwiftClass()
class Tagged {
  Tagged({required this.id, this.label});

  int id;
  String? label;
}

sealed class Event {}

class NumberEvent extends Event {
  NumberEvent({required this.value});

  int value;
}

@HostApi()
abstract class HostService {
  void ping();
  Payload echo(Payload payload);
  @async
  String lookup(String key);
  Stream<Event> events();
  @asyncCallback
  Stream<String> lines(int count);
}

@FlutterApi()
abstract class FlutterService {
  void notify(Empty empty);
  @async
  Payload fetch(Color color);
  @asyncCallback
  Tagged tag(Tagged tagged);
}

@ProxyApi()
abstract class FixtureNative {
  FixtureNative();

  late String label;

  String greet(String name);

  late void Function(String message)? onMessage;
}

// Nothing to implement, so its delegate is an open class and the registrar
// delegate gets a default implementation.
@ProxyApi()
abstract class OpenNative {}
