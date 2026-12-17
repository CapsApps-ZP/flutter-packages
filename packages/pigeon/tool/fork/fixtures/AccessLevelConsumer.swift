// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Compiled from outside the module generated from access_level_public.dart, so
// every reference below needs a public declaration. Deliberately avoids
// @testable.

import AccessLevelFixture
import Flutter

final class Host: HostService {
  func ping() throws {}

  func echo(payload: Payload) throws -> Payload {
    var copy = payload
    copy.count = (payload.count ?? 0) + 1
    return copy
  }

  func lookup(key: String) async throws -> String { key }

  func events() -> AsyncThrowingStream<Event, Error> {
    AsyncThrowingStream { continuation in
      continuation.yield(NumberEvent(value: 1))
      continuation.finish()
    }
  }

  func lines(count: Int64, sink: AccessLevelFixturePigeonEventSink<String>) -> (() -> Void)? {
    sink.success("line")
    sink.error(code: "c", message: "m", details: nil)
    sink.endOfStream()
    return nil
  }
}

final class Delegate: PigeonApiDelegateFixtureNative {
  func pigeonDefaultConstructor(pigeonApi: PigeonApiFixtureNative, label: String) throws
    -> FixtureNative
  { FixtureNative() }

  func label(pigeonApi: PigeonApiFixtureNative, pigeonInstance: FixtureNative) throws -> String {
    ""
  }

  func greet(pigeonApi: PigeonApiFixtureNative, pigeonInstance: FixtureNative, name: String) throws
    -> String
  { name }
}

// Subclassing needs the open class and its public init.
final class OpenDelegate: PigeonApiDelegateOpenNative {}

final class ProxyDelegate: AccessLevelFixturePigeonProxyApiDelegate {
  func pigeonApiFixtureNative(_ registrar: AccessLevelFixturePigeonProxyApiRegistrar)
    -> PigeonApiFixtureNative
  { PigeonApiFixtureNative(pigeonRegistrar: registrar, delegate: Delegate()) }
}

@MainActor
func exercise(messenger: FlutterBinaryMessenger) async throws {
  HostServiceSetup.setUp(binaryMessenger: messenger, api: Host(), messageChannelSuffix: "s")

  let payload = Payload(name: "n", count: 1, color: .red)
  let sameFields = (payload.name, payload.count, payload.color, Color.allCases, Color(rawValue: 1))
  _ = (sameFields, payload == payload, payload.description, Set([payload]))
  let empty = Empty()
  _ = (empty == Empty(), empty.description, Set([empty]))
  let event: Event = NumberEvent(value: 2)
  _ = (event, NumberEvent(value: 3).value)

  let flutter = FlutterService(binaryMessenger: messenger, messageChannelSuffix: "s")
  let viaProtocol: FlutterServiceProtocol = flutter
  try await viaProtocol.notify(empty: empty)
  _ = try await flutter.fetch(color: .green)
  let tagged = Tagged(id: 1, label: "l")
  _ = (tagged == Tagged(id: 1, label: "l"), tagged.id, tagged.label)
  flutter.tag(tagged: tagged) { result in
    if case .success(let echoed) = result { _ = echoed.id }
  }

  let proxyDelegate = ProxyDelegate()
  let registrar = AccessLevelFixturePigeonProxyApiRegistrar(
    binaryMessenger: messenger, apiDelegate: proxyDelegate)
  registrar.ignoreCallsToDart = true
  registrar.setUp()
  let native = proxyDelegate.pigeonApiFixtureNative(registrar)
  let protocolView: PigeonApiProtocolFixtureNative = native
  protocolView.onMessage(pigeonInstance: FixtureNative(), message: "m") { result in
    if case .failure(let error) = result {
      _ = (error.code, error.message, error.details, error.localizedDescription)
    }
  }
  // Not implemented by ProxyDelegate, so this calls the defaulted method.
  let defaulted: PigeonApiOpenNative = proxyDelegate.pigeonApiOpenNative(registrar)
  let custom = PigeonApiOpenNative(pigeonRegistrar: registrar, delegate: OpenDelegate())
  let plain = PigeonApiOpenNative(pigeonRegistrar: registrar, delegate: PigeonApiDelegateOpenNative())
  _ = (defaulted, custom, plain)
  registrar.tearDown()

  _ = PigeonError(code: "c", message: nil, details: nil)
}
