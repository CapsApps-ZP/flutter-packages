# Pigeon TypeScript Generator Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a first-class, models-only TypeScript output to this Pigeon fork that emits plain-TS interfaces + hand-written, validating `toJson`/`fromJson` (zero runtime deps) from the same `.dart` contract as every other language.

**Architecture:** A new language generator (`lib/src/typescript/`) plugged into Pigeon exactly like Kotlin/Swift — a `typescriptOut` path, a `TypeScriptOptions`/`InternalTypeScriptOptions` pair, and a registered `TypeScriptGeneratorAdapter`. The generator extends `Generator<InternalTypeScriptOptions>` directly (not `StructuredGenerator`) and emits only enums + data classes + JSON helpers. Output is JSON-native (runtime == wire): `Uint8List`→base64 `string`, `Map`→`Record<string,V>`. `fromJson` validates (throws `PigeonJsonError`) but tolerates unknown keys (forward-compat); `toJson` rebuilds the wire object in Dart field order for byte-identical output.

**Tech Stack:** Dart (the generator + unit tests); the generated artifact is plain TypeScript with no third-party runtime dependency. A local Node/TS toolchain is used only to run the kitchen round-trip test (not a CI gate).

**Spec:** `packages/pigeon/docs/superpowers/specs/2026-09-01-pigeon-typescript-generator-design.md`

## Global Constraints

- **Fork discipline:** all real logic in NEW files (`lib/src/typescript/*`, `test/typescript_generator_test.dart`); touches to existing files are small and additive, mirroring the `kotlinOut`/`KotlinGeneratorAdapter` pattern verbatim. Keeps rebases onto upstream cheap.
- **Do NOT bump** `pubspec.yaml` `version`, `lib/src/generator_tools.dart` `pigeonVersion`, or `CHANGELOG.md` (fork consumed by git ref; `version_test` must stay green).
- **JSON contract (byte-identical across Kotlin/Swift/Dart/TS):** map keys = Dart field name verbatim; enum = Dart constant name string; `Map` keys stringified; nullable key always present (`null`, never omitted); `Uint8List` = base64; `Int32List`/`Int64List`/`Float64List` = JSON number array; nested class = nested object; sealed hierarchy = `"type"` discriminator (Pigeon class name) **as the first key**.
- **Representation = JSON-native (🅐):** runtime type == wire type. No `Uint8Array`/`Map`/`Int32Array` rich types (deferred).
- **`fromJson` throws** `PigeonJsonError` (fail-fast) on invalid input; **tolerates unknown extra keys**; treats `T?` as key-present-value-may-be-null.
- **Shared branch:** `pigeon/json_serialization` is a shared working tree with a concurrent session. NEVER `git checkout`/broad-revert files; scope every `git add` to an explicit path list.
- **Formatter caveat:** on this machine `flutter_plugin_tools format` is env-broken; `dart run tool/generate.dart` exits non-zero after writing code. The code is still generated. Run `dart format` on specific Dart files directly if needed.

---

### Task 1: Options + generator scaffold + validation-helper prologue

**Files:**
- Create: `lib/src/typescript/typescript_generator.dart`
- Create: `lib/src/typescript/typescript_emitter.dart`
- Test: `test/typescript_generator_test.dart`

**Interfaces:**
- Produces: `TypeScriptOptions` (public, `fromMap`/`toMap`/`merge`), `InternalTypeScriptOptions extends InternalOptions` (field `String typescriptOut`, ctor `InternalTypeScriptOptions.fromTypeScriptOptions`), `TypeScriptGenerator extends Generator<InternalTypeScriptOptions>` with `generate(...)`, and `void writeTypeScript(InternalTypeScriptOptions, Root, Indent)`.

- [ ] **Step 1: Write the failing test**

```dart
// test/typescript_generator_test.dart
import 'package:pigeon/src/ast.dart';
import 'package:pigeon/src/typescript/typescript_generator.dart';
import 'package:test/test.dart';

const String DEFAULT_PACKAGE_NAME = 'test_package';

String generate(Root root) {
  final StringBuffer sink = StringBuffer();
  const TypeScriptGenerator().generate(
    const InternalTypeScriptOptions(typescriptOut: 'models.ts'),
    root,
    sink,
    dartPackageName: DEFAULT_PACKAGE_NAME,
  );
  return sink.toString();
}

void main() {
  group('prologue', () {
    final Root root = Root(apis: <Api>[], classes: <Class>[], enums: <Enum>[]);

    test('emits PigeonJsonError and validation helpers', () {
      final String code = generate(root);
      expect(code, contains('export class PigeonJsonError extends Error {}'));
      expect(code, contains('function asObject(v: unknown): Record<string, unknown>'));
      expect(code, contains('function asInt(v: unknown): number'));
      expect(code, contains('function asString(v: unknown): string'));
      expect(code, contains('function nullable<T>('));
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n prologue`
Expected: FAIL — `typescript_generator.dart` does not exist / no `TypeScriptGenerator`.

- [ ] **Step 3: Write the generator + options (`typescript_generator.dart`)**

```dart
// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Fork-specific extension (not part of upstream Pigeon): a models-only
// TypeScript generator. Emits plain-TS interfaces + hand-written validating
// `toJson`/`fromJson` (zero runtime deps) matching the shared JSON contract.

import '../ast.dart';
import '../generator.dart';
import '../generator_tools.dart';
import 'typescript_emitter.dart';

/// Options that control how TypeScript code will be generated.
class TypeScriptOptions {
  /// Creates a [TypeScriptOptions] object.
  const TypeScriptOptions({this.copyrightHeader});

  /// A copyright header that will get prepended to generated code.
  final Iterable<String>? copyrightHeader;

  /// Creates a [TypeScriptOptions] from a Map representation where:
  /// `x = TypeScriptOptions.fromMap(x.toMap())`.
  static TypeScriptOptions fromMap(Map<String, Object> map) {
    return TypeScriptOptions(
      copyrightHeader: map['copyrightHeader'] as Iterable<String>?,
    );
  }

  /// Converts a [TypeScriptOptions] to a Map representation where:
  /// `x = TypeScriptOptions.fromMap(x.toMap())`.
  Map<String, Object> toMap() {
    return <String, Object>{
      if (copyrightHeader != null) 'copyrightHeader': copyrightHeader!,
    };
  }

  /// Overrides any non-null parameters from [options] into this to make a new
  /// [TypeScriptOptions].
  TypeScriptOptions merge(TypeScriptOptions options) {
    return TypeScriptOptions.fromMap(mergeMaps(toMap(), options.toMap()));
  }
}

/// The internal options used by the TypeScript generator.
class InternalTypeScriptOptions extends InternalOptions {
  /// Creates an [InternalTypeScriptOptions] object.
  const InternalTypeScriptOptions({
    required this.typescriptOut,
    this.copyrightHeader,
  });

  /// Creates [InternalTypeScriptOptions] from [TypeScriptOptions].
  InternalTypeScriptOptions.fromTypeScriptOptions(
    TypeScriptOptions options, {
    required this.typescriptOut,
    Iterable<String>? copyrightHeader,
  }) : copyrightHeader = options.copyrightHeader ?? copyrightHeader;

  /// Path to the TypeScript file that will be generated.
  final String typescriptOut;

  /// A copyright header that will get prepended to generated code.
  final Iterable<String>? copyrightHeader;
}

/// A [Generator] that emits models-only TypeScript.
class TypeScriptGenerator extends Generator<InternalTypeScriptOptions> {
  /// Constructor.
  const TypeScriptGenerator();

  @override
  void generate(
    InternalTypeScriptOptions generatorOptions,
    Root root,
    StringSink sink, {
    required String dartPackageName,
  }) {
    final Indent indent = Indent(sink);
    writeTypeScript(generatorOptions, root, indent);
  }
}
```

- [ ] **Step 4: Write the emitter prologue (`typescript_emitter.dart`)**

```dart
// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Fork-specific: emits the TypeScript source for the models-only generator.
// Output is JSON-native (runtime == wire): `fromJson` validates and throws
// `PigeonJsonError` on bad input but tolerates unknown keys; `toJson` rebuilds
// the wire object in Dart field-declaration order for byte-identical output.

import '../ast.dart';
import '../generator_tools.dart';
import 'typescript_generator.dart';

/// Writes the whole TypeScript file for [root] to [indent].
void writeTypeScript(
  InternalTypeScriptOptions options,
  Root root,
  Indent indent,
) {
  _writeProlog(options, indent);
  // Enums and classes are filled in by later tasks.
}

void _writeProlog(InternalTypeScriptOptions options, Indent indent) {
  if (options.copyrightHeader != null) {
    for (final String line in options.copyrightHeader!) {
      if (line.isEmpty) {
        indent.writeln('//');
      } else {
        indent.writeln('// $line');
      }
    }
  }
  indent.writeln('// Generated by Pigeon. Do not edit by hand.');
  indent.newln();
  indent.writeln('export class PigeonJsonError extends Error {}');
  indent.newln();
  indent.writeln(
    'function asObject(v: unknown): Record<string, unknown> {',
  );
  indent.writeln(
    "  if (v === null || typeof v !== 'object' || Array.isArray(v)) "
    "throw new PigeonJsonError('expected object');",
  );
  indent.writeln('  return v as Record<string, unknown>;');
  indent.writeln('}');
  indent.writeln('function asString(v: unknown): string {');
  indent.writeln(
    "  if (typeof v !== 'string') throw new PigeonJsonError('expected string');",
  );
  indent.writeln('  return v;');
  indent.writeln('}');
  indent.writeln('function asNumber(v: unknown): number {');
  indent.writeln(
    "  if (typeof v !== 'number') throw new PigeonJsonError('expected number');",
  );
  indent.writeln('  return v;');
  indent.writeln('}');
  indent.writeln('function asInt(v: unknown): number {');
  indent.writeln(
    "  if (typeof v !== 'number' || !Number.isInteger(v)) "
    "throw new PigeonJsonError('expected integer');",
  );
  indent.writeln('  return v;');
  indent.writeln('}');
  indent.writeln('function asBool(v: unknown): boolean {');
  indent.writeln(
    "  if (typeof v !== 'boolean') throw new PigeonJsonError('expected boolean');",
  );
  indent.writeln('  return v;');
  indent.writeln('}');
  indent.writeln('function asArray(v: unknown): unknown[] {');
  indent.writeln(
    "  if (!Array.isArray(v)) throw new PigeonJsonError('expected array');",
  );
  indent.writeln('  return v;');
  indent.writeln('}');
  indent.writeln(
    'function asRecord(v: unknown): Record<string, unknown> { return asObject(v); }',
  );
  indent.writeln(
    'function mapValues<V>(o: Record<string, unknown>, f: (x: unknown) => V): Record<string, V> {',
  );
  indent.writeln('  const out: Record<string, V> = {};');
  indent.writeln('  for (const k of Object.keys(o)) out[k] = f(o[k]);');
  indent.writeln('  return out;');
  indent.writeln('}');
  indent.writeln(
    'function nullable<T>(v: unknown, f: (x: unknown) => T): T | null {',
  );
  indent.writeln('  return v === null || v === undefined ? null : f(v);');
  indent.writeln('}');
  indent.newln();
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `dart test test/typescript_generator_test.dart -n prologue` then `dart analyze lib/src/typescript`
Expected: PASS; analyzer clean.

- [ ] **Step 6: Commit**

```bash
git add lib/src/typescript/typescript_generator.dart lib/src/typescript/typescript_emitter.dart test/typescript_generator_test.dart
git commit -m "feat(pigeon): scaffold TypeScript generator + validation prologue"
```

---

### Task 2: Enums

**Files:**
- Modify: `lib/src/typescript/typescript_emitter.dart` (add `_writeEnum`, call it from `writeTypeScript`)
- Test: `test/typescript_generator_test.dart`

**Interfaces:**
- Consumes: `writeTypeScript`, `Indent` from Task 1.
- Produces: per-enum `type <Name> = '<a>' | '<b>'`, `<name>FromJson(v): <Name>` (throws), `<name>ToJson(x): string`. Helper `_lowerFirst(String)`.

- [ ] **Step 1: Write the failing test**

```dart
// add inside main()
group('enums', () {
  final Enum season = Enum(
    name: 'Season',
    members: <EnumMember>[
      EnumMember(name: 'spring'),
      EnumMember(name: 'readyToPlay'),
    ],
  );
  final Root root = Root(apis: <Api>[], classes: <Class>[], enums: <Enum>[season]);

  test('emits a string-union type by Dart constant name', () {
    final String code = generate(root);
    expect(code, contains("export type Season = 'spring' | 'readyToPlay';"));
  });

  test('fromJson validates membership and throws otherwise', () {
    final String code = generate(root);
    expect(code, contains('export function seasonFromJson(v: unknown): Season {'));
    expect(code, contains("throw new PigeonJsonError(`invalid Season: ${String(v)}`);"));
  });

  test('toJson is identity', () {
    final String code = generate(root);
    expect(code, contains('export function seasonToJson(x: Season): string { return x; }'));
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n enums`
Expected: FAIL — no enum output emitted.

- [ ] **Step 3: Implement `_writeEnum` and wire it in**

```dart
// in writeTypeScript, after _writeProlog:
for (final Enum anEnum in root.enums) {
  _writeEnum(indent, anEnum);
}

// new helpers:
String _lowerFirst(String v) =>
    v.isEmpty ? v : '${v[0].toLowerCase()}${v.substring(1)}';

void _writeEnum(Indent indent, Enum anEnum) {
  final String name = anEnum.name;
  final String union =
      anEnum.members.map((EnumMember m) => "'${m.name}'").join(' | ');
  final String members =
      anEnum.members.map((EnumMember m) => "'${m.name}'").join(', ');
  indent.writeln('export type $name = $union;');
  indent.writeln(
    'const _${_lowerFirst(name)}Members: readonly $name[] = [$members];',
  );
  indent.writeln('export function ${_lowerFirst(name)}FromJson(v: unknown): $name {');
  indent.writeln(
    "  if (typeof v === 'string' && "
    '(_${_lowerFirst(name)}Members as readonly string[]).includes(v)) '
    'return v as $name;',
  );
  indent.writeln('  throw new PigeonJsonError(`invalid $name: \${String(v)}`);');
  indent.writeln('}');
  indent.writeln(
    'export function ${_lowerFirst(name)}ToJson(x: $name): string { return x; }',
  );
  indent.newln();
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `dart test test/typescript_generator_test.dart -n enums` and `dart analyze lib/src/typescript`
Expected: PASS; analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/src/typescript/typescript_emitter.dart test/typescript_generator_test.dart
git commit -m "feat(pigeon): TypeScript enum emit (string union + validating fromJson)"
```

---

### Task 3: Concrete classes — scalars, enum & nested-class fields, `from/toJson`, `*String`

**Files:**
- Modify: `lib/src/typescript/typescript_emitter.dart` (add `_writeClass`, `_tsType`, `_fromJsonExpr`, `_toJsonExpr`; call `_writeClass` from `writeTypeScript`)
- Test: `test/typescript_generator_test.dart`

**Interfaces:**
- Consumes: `_lowerFirst`, `writeTypeScript` from Task 2.
- Produces: `_tsType(TypeDeclaration): String`, `_fromJsonExpr(String rawExpr, TypeDeclaration): String`, `_toJsonExpr(String expr, TypeDeclaration): String` (scalars + enum + class only; collections in Task 4). Per-class `interface <Name>`, `<name>FromJson`, `<name>ToJson`, `<name>FromJsonString`, `<name>ToJsonString`. Uses `getFieldsInSerializationOrder(Class)` from `ast.dart`.

- [ ] **Step 1: Write the failing test**

```dart
group('concrete class', () {
  TypeDeclaration td(String name, {bool nullable = false, Enum? associatedEnum, Class? associatedClass}) =>
      TypeDeclaration(baseName: name, isNullable: nullable, associatedEnum: associatedEnum, associatedClass: associatedClass);

  final Enum season = Enum(name: 'Season', members: <EnumMember>[EnumMember(name: 'spring')]);
  final Class address = Class(name: 'Address', fields: <NamedType>[NamedType(name: 'city', type: td('String'))]);
  final Class person = Class(
    name: 'Person',
    fields: <NamedType>[
      NamedType(name: 'name', type: td('String')),
      NamedType(name: 'age', type: td('int')),
      NamedType(name: 'height', type: td('double', nullable: true)),
      NamedType(name: 'season', type: td('Season', associatedEnum: season)),
      NamedType(name: 'address', type: td('Address', associatedClass: address)),
    ],
  );
  final Root root = Root(apis: <Api>[], classes: <Class>[person, address], enums: <Enum>[season]);

  test('emits interface with mapped field types', () {
    final String code = generate(root);
    expect(code, contains('export interface Person {'));
    expect(code, contains('  name: string;'));
    expect(code, contains('  age: number;'));
    expect(code, contains('  height: number | null;'));
    expect(code, contains('  season: Season;'));
    expect(code, contains('  address: Address;'));
  });

  test('fromJson validates each field, tolerating unknown keys', () {
    final String code = generate(root);
    expect(code, contains('export function personFromJson(raw: unknown): Person {'));
    expect(code, contains('const o = asObject(raw);'));
    expect(code, contains("name: asString(o['name']),"));
    expect(code, contains("age: asInt(o['age']),"));
    expect(code, contains("height: nullable(o['height'], (v) => asNumber(v)),"));
    expect(code, contains("season: seasonFromJson(o['season']),"));
    expect(code, contains("address: addressFromJson(o['address']),"));
  });

  test('toJson rebuilds in field order; nested class recurses', () {
    final String code = generate(root);
    expect(code, contains('export function personToJson(x: Person): unknown {'));
    expect(code, contains('return {'));
    expect(code, contains('    name: x.name,'));
    expect(code, contains('    address: addressToJson(x.address),'));
  });

  test('emits string variants', () {
    final String code = generate(root);
    expect(code, contains('export const personFromJsonString = (s: string): Person => personFromJson(JSON.parse(s));'));
    expect(code, contains('export const personToJsonString = (x: Person): string => JSON.stringify(personToJson(x));'));
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n "concrete class"`
Expected: FAIL — no class output.

- [ ] **Step 3: Implement `_tsType`, `_fromJsonExpr`, `_toJsonExpr` (scalars + enum + class), and `_writeClass`**

```dart
// in writeTypeScript, after the enum loop:
for (final Class c in root.classes) {
  _writeClass(indent, root, c);
}

/// The TS runtime type for [type] (JSON-native representation).
String _tsType(TypeDeclaration type) {
  final String q = type.isNullable ? ' | null' : '';
  if (type.isEnum || type.isClass) {
    return '${type.baseName}$q';
  }
  switch (type.baseName) {
    case 'int':
    case 'double':
      return 'number$q';
    case 'String':
      return 'string$q';
    case 'bool':
      return 'boolean$q';
    case 'Uint8List':
      return 'string$q';
    // List/Map/typed-data handled in Task 4.
    default:
      return 'unknown$q';
  }
}

/// A TS expression parsing [rawExpr] into a value of [type].
String _fromJsonExpr(String rawExpr, TypeDeclaration type) {
  if (type.isNullable) {
    final TypeDeclaration nonNull = _asNonNull(type);
    return 'nullable($rawExpr, (v) => ${_fromJsonExpr('v', nonNull)})';
  }
  if (type.isEnum || type.isClass) {
    return '${_lowerFirst(type.baseName)}FromJson($rawExpr)';
  }
  switch (type.baseName) {
    case 'int':
      return 'asInt($rawExpr)';
    case 'double':
      return 'asNumber($rawExpr)';
    case 'String':
      return 'asString($rawExpr)';
    case 'bool':
      return 'asBool($rawExpr)';
    case 'Uint8List':
      return 'asString($rawExpr)';
    default:
      return rawExpr; // Object/dynamic passthrough.
  }
}

/// A TS expression converting [expr] (of [type]) into a JSON-safe value.
/// Identity for everything except types that contain a class (need recursion).
String _toJsonExpr(String expr, TypeDeclaration type) {
  if (type.isClass) {
    return type.isNullable
        ? '$expr === null ? null : ${_lowerFirst(type.baseName)}ToJson($expr)'
        : '${_lowerFirst(type.baseName)}ToJson($expr)';
  }
  // Enums and scalars are already JSON-safe in the JSON-native representation.
  // List/Map recursion is added in Task 4.
  return expr;
}

/// Strips nullability from [type] (keeps typeArguments/associations).
TypeDeclaration _asNonNull(TypeDeclaration type) => TypeDeclaration(
  baseName: type.baseName,
  isNullable: false,
  typeArguments: type.typeArguments,
  associatedEnum: type.associatedEnum,
  associatedClass: type.associatedClass,
);

void _writeClass(Indent indent, Root root, Class classDefinition) {
  final String name = classDefinition.name;
  final String lower = _lowerFirst(name);
  final List<NamedType> fields =
      getFieldsInSerializationOrder(classDefinition).toList();

  // interface
  indent.writeln('export interface $name {');
  for (final NamedType f in fields) {
    indent.writeln('  ${f.name}: ${_tsType(f.type)};');
  }
  indent.writeln('}');

  // fromJson
  indent.writeln('export function ${lower}FromJson(raw: unknown): $name {');
  indent.writeln('  const o = asObject(raw);');
  indent.writeln('  return {');
  for (final NamedType f in fields) {
    indent.writeln("    ${f.name}: ${_fromJsonExpr("o['${f.name}']", f.type)},");
  }
  indent.writeln('  };');
  indent.writeln('}');

  // toJson (rebuilds in field order → byte-identical)
  indent.writeln('export function ${lower}ToJson(x: $name): unknown {');
  indent.writeln('  return {');
  for (final NamedType f in fields) {
    indent.writeln('    ${f.name}: ${_toJsonExpr('x.${f.name}', f.type)},');
  }
  indent.writeln('  };');
  indent.writeln('}');

  // string variants
  indent.writeln(
    'export const ${lower}FromJsonString = (s: string): $name => ${lower}FromJson(JSON.parse(s));',
  );
  indent.writeln(
    'export const ${lower}ToJsonString = (x: $name): string => JSON.stringify(${lower}ToJson(x));',
  );
  indent.newln();
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `dart test test/typescript_generator_test.dart -n "concrete class"` and `dart analyze lib/src/typescript`
Expected: PASS; analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/src/typescript/typescript_emitter.dart test/typescript_generator_test.dart
git commit -m "feat(pigeon): TypeScript concrete-class emit (interface + validating from/toJson)"
```

---

### Task 4: Collections, maps, typed-data & nested nullables

**Files:**
- Modify: `lib/src/typescript/typescript_emitter.dart` (extend `_tsType`/`_fromJsonExpr`/`_toJsonExpr` for `List`/`Map`/typed-data)
- Test: `test/typescript_generator_test.dart`

**Interfaces:**
- Consumes: `_tsType`/`_fromJsonExpr`/`_toJsonExpr`/`_asNonNull` from Task 3; `mapValues`/`asArray`/`asRecord` helpers from Task 1.
- Produces: recursion over `type.typeArguments` for `List<T>`, `Map<K,V>`; typed-data mapping.

- [ ] **Step 1: Write the failing test**

```dart
group('collections', () {
  TypeDeclaration td(String name, {bool nullable = false, List<TypeDeclaration> args = const <TypeDeclaration>[], Class? associatedClass}) =>
      TypeDeclaration(baseName: name, isNullable: nullable, typeArguments: args, associatedClass: associatedClass);

  final Class inner = Class(name: 'Inner', fields: <NamedType>[NamedType(name: 'v', type: td('int'))]);
  final Class holder = Class(
    name: 'Holder',
    fields: <NamedType>[
      NamedType(name: 'tags', type: td('List', args: <TypeDeclaration>[td('String')])),
      NamedType(name: 'scores', type: td('Map', args: <TypeDeclaration>[td('int'), td('double')])),
      NamedType(name: 'avatar', type: td('Uint8List')),
      NamedType(name: 'i32', type: td('Int32List')),
      NamedType(name: 'f64', type: td('Float64List')),
      NamedType(name: 'nested', type: td('List', args: <TypeDeclaration>[td('List', args: <TypeDeclaration>[td('int')])])),
      NamedType(name: 'inners', type: td('List', args: <TypeDeclaration>[td('Inner', associatedClass: inner)])),
      NamedType(name: 'nInners', type: td('List', args: <TypeDeclaration>[td('Inner', nullable: true, associatedClass: inner)])),
    ],
  );
  final Root root = Root(apis: <Api>[], classes: <Class>[holder, inner], enums: <Enum>[]);

  test('maps runtime types', () {
    final String code = generate(root);
    expect(code, contains('  tags: string[];'));
    expect(code, contains('  scores: Record<string, number>;'));
    expect(code, contains('  avatar: string;'));
    expect(code, contains('  i32: number[];'));
    expect(code, contains('  nested: number[][];'));
    expect(code, contains('  inners: Inner[];'));
    expect(code, contains('  nInners: (Inner | null)[];'));
  });

  test('fromJson recurses', () {
    final String code = generate(root);
    expect(code, contains("tags: asArray(o['tags']).map((v) => asString(v)),"));
    expect(code, contains("scores: mapValues(asRecord(o['scores']), (v) => asNumber(v)),"));
    expect(code, contains("avatar: asString(o['avatar']),"));
    expect(code, contains("i32: asArray(o['i32']).map((v) => asInt(v)),"));
    expect(code, contains("f64: asArray(o['f64']).map((v) => asNumber(v)),"));
    expect(code, contains("nested: asArray(o['nested']).map((v) => asArray(v).map((v) => asInt(v))),"));
    expect(code, contains("inners: asArray(o['inners']).map((v) => innerFromJson(v)),"));
    expect(code, contains("nInners: asArray(o['nInners']).map((v) => nullable(v, (v) => innerFromJson(v))),"));
  });

  test('toJson recurses only for class-containing collections', () {
    final String code = generate(root);
    expect(code, contains('    tags: x.tags,'));
    expect(code, contains('    inners: x.inners.map((v) => innerToJson(v)),'));
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n collections`
Expected: FAIL — `unknown` types / non-recursed expressions.

- [ ] **Step 3: Extend the three mapping functions**

```dart
// _tsType: add before the `default:` branch
    case 'Int32List':
    case 'Int64List':
    case 'Float64List':
      return 'number[]$q';
    case 'List':
      return '${_tsListElem(type.typeArguments.first)}[]$q';
    case 'Map':
      return 'Record<string, ${_tsType(type.typeArguments[1])}>$q';

// helper so `(Inner | null)[]` parenthesizes a nullable element:
String _tsListElem(TypeDeclaration element) {
  final String elem = _tsType(element);
  return element.isNullable ? '($elem)' : elem;
}

// _fromJsonExpr: add before the `default:` branch (non-null section)
    case 'Int32List':
    case 'Int64List':
      return 'asArray($rawExpr).map((v) => asInt(v))';
    case 'Float64List':
      return 'asArray($rawExpr).map((v) => asNumber(v))';
    case 'List':
      final TypeDeclaration el = type.typeArguments.first;
      return 'asArray($rawExpr).map((v) => ${_fromJsonExpr('v', el)})';
    case 'Map':
      final TypeDeclaration val = type.typeArguments[1];
      return 'mapValues(asRecord($rawExpr), (v) => ${_fromJsonExpr('v', val)})';

// _toJsonExpr: handle List/Map that CONTAIN a class; else identity
//   (place this logic before the final `return expr;`)
  switch (type.baseName) {
    case 'List':
      final TypeDeclaration el = type.typeArguments.first;
      if (_needsToJson(el)) {
        return '$expr.map((v) => ${_toJsonExpr('v', el)})';
      }
      return expr;
    case 'Map':
      final TypeDeclaration val = type.typeArguments[1];
      if (_needsToJson(val)) {
        return 'mapValues($expr as Record<string, unknown>, (v) => ${_toJsonExpr('v', val)})';
      }
      return expr;
    default:
      return expr;
  }

/// Whether [type] needs any toJson transform (i.e. contains a class).
bool _needsToJson(TypeDeclaration type) {
  if (type.isClass) {
    return true;
  }
  if (type.baseName == 'List') {
    return _needsToJson(type.typeArguments.first);
  }
  if (type.baseName == 'Map') {
    return _needsToJson(type.typeArguments[1]);
  }
  return false;
}
```

Note: the nullable branch of `_toJsonExpr` already recurses via `_asNonNull`; ensure the nullable guard added in Task 3 runs first (a nullable `List<Inner>` becomes `x.f === null ? null : x.f.map(...)`). Adjust the Task-3 nullable guard in `_toJsonExpr` to wrap any `_needsToJson(nonNull)` type, not only `isClass`:

```dart
// replace the isClass-only guard at the top of _toJsonExpr with:
  if (type.isNullable) {
    final TypeDeclaration nonNull = _asNonNull(type);
    if (!_needsToJson(nonNull)) {
      return expr; // nullable scalar/enum → identity
    }
    return '$expr === null ? null : ${_toJsonExpr(expr, nonNull)}';
  }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `dart test test/typescript_generator_test.dart` (whole file) and `dart analyze lib/src/typescript`
Expected: PASS (all groups); analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/src/typescript/typescript_emitter.dart test/typescript_generator_test.dart
git commit -m "feat(pigeon): TypeScript collections/maps/typed-data emit"
```

---

### Task 5: Sealed hierarchies → discriminated union

**Files:**
- Modify: `lib/src/typescript/typescript_emitter.dart` (add `_writeSealedBase`; add `type` discriminator to `_writeClass` for subclasses; branch in `writeTypeScript`)
- Test: `test/typescript_generator_test.dart`

**Interfaces:**
- Consumes: `_writeClass`, `writeTypeScript` from Task 4; `Class.isSealed`, `Class.superClassName` from `ast.dart`.
- Produces: for a sealed base — `type <Base> = <Sub1> | <Sub2>`, `<base>FromJson` (switch on `type`), `<base>ToJson` (switch on `x.type`). For subclasses — interface gains `type: '<Name>'` first; `from/toJson` emit/validate `type` first.

- [ ] **Step 1: Write the failing test**

```dart
group('sealed', () {
  TypeDeclaration td(String name, {bool nullable = false, Class? associatedClass}) =>
      TypeDeclaration(baseName: name, isNullable: nullable, associatedClass: associatedClass);

  final Class base = Class(name: 'GameScore', fields: <NamedType>[], isSealed: true);
  final Class shake = Class(
    name: 'ShakeGameScore',
    superClassName: 'GameScore',
    superClass: base,
    fields: <NamedType>[NamedType(name: 'shakes', type: td('int'))],
  );
  final Class endless = Class(
    name: 'EndlessGameScore',
    superClassName: 'GameScore',
    superClass: base,
    fields: <NamedType>[NamedType(name: 'points', type: td('int'))],
  );
  final Root root = Root(apis: <Api>[], classes: <Class>[base, shake, endless], enums: <Enum>[]);

  test('base emits a union type and dispatch on type', () {
    final String code = generate(root);
    expect(code, contains('export type GameScore = ShakeGameScore | EndlessGameScore;'));
    expect(code, contains('export function gameScoreFromJson(raw: unknown): GameScore {'));
    expect(code, contains("switch (o['type']) {"));
    expect(code, contains("case 'ShakeGameScore': return shakeGameScoreFromJson(o);"));
    expect(code, contains('throw new PigeonJsonError(`unknown GameScore type: ${String(o[\'type\'])}`);'));
    expect(code, contains('export function gameScoreToJson(x: GameScore): unknown {'));
    expect(code, contains('switch (x.type) {'));
    expect(code, contains("case 'ShakeGameScore': return shakeGameScoreToJson(x);"));
  });

  test('subclass carries the type discriminator first', () {
    final String code = generate(root);
    expect(code, contains('export interface ShakeGameScore {'));
    expect(code, contains("  type: 'ShakeGameScore';"));
    expect(code, contains("    type: 'ShakeGameScore',")); // toJson, first key
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n sealed`
Expected: FAIL — sealed base currently routed through `_writeClass` (empty interface), no union / dispatch.

- [ ] **Step 3: Branch on `isSealed`; emit the discriminator**

```dart
// in writeTypeScript, replace the class loop body:
for (final Class c in root.classes) {
  if (c.isSealed) {
    _writeSealedBase(indent, root, c);
  } else {
    _writeClass(indent, root, c);
  }
}

// in _writeClass, compute the discriminator and prepend it:
final bool isSubclass = classDefinition.superClassName != null;
// interface: after `export interface $name {` and before the field loop:
if (isSubclass) {
  indent.writeln("  type: '$name';");
}
// fromJson: after `return {` and before the field loop:
if (isSubclass) {
  indent.writeln("    type: '$name',");
}
// toJson: after `return {` and before the field loop:
if (isSubclass) {
  indent.writeln("    type: '$name',");
}

// new function:
void _writeSealedBase(Indent indent, Root root, Class base) {
  final String name = base.name;
  final String lower = _lowerFirst(name);
  final List<Class> subs = root.classes
      .where((Class c) => c.superClassName == name)
      .toList();
  if (subs.isEmpty) {
    return;
  }
  indent.writeln(
    'export type $name = ${subs.map((Class c) => c.name).join(' | ')};',
  );
  indent.writeln('export function ${lower}FromJson(raw: unknown): $name {');
  indent.writeln('  const o = asObject(raw);');
  indent.writeln("  switch (o['type']) {");
  for (final Class sub in subs) {
    indent.writeln(
      "    case '${sub.name}': return ${_lowerFirst(sub.name)}FromJson(o);",
    );
  }
  indent.writeln(
    '    default: throw new PigeonJsonError('
    '`unknown $name type: \${String(o[\'type\'])}`);',
  );
  indent.writeln('  }');
  indent.writeln('}');
  indent.writeln('export function ${lower}ToJson(x: $name): unknown {');
  indent.writeln('  switch (x.type) {');
  for (final Class sub in subs) {
    indent.writeln(
      "    case '${sub.name}': return ${_lowerFirst(sub.name)}ToJson(x);",
    );
  }
  indent.writeln('  }');
  indent.writeln('}');
  indent.writeln(
    'export const ${lower}FromJsonString = (s: string): $name => ${lower}FromJson(JSON.parse(s));',
  );
  indent.writeln(
    'export const ${lower}ToJsonString = (x: $name): string => JSON.stringify(${lower}ToJson(x));',
  );
  indent.newln();
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `dart test test/typescript_generator_test.dart` (whole file) and `dart analyze lib/src/typescript`
Expected: PASS (all groups); analyzer clean.

- [ ] **Step 5: Commit**

```bash
git add lib/src/typescript/typescript_emitter.dart test/typescript_generator_test.dart
git commit -m "feat(pigeon): TypeScript sealed hierarchies (discriminated union)"
```

---

### Task 6: Wire the generator into Pigeon (`typescriptOut`) + tool generation

**Files:**
- Modify: `lib/src/pigeon_lib.dart` (add `PigeonOptions.typescriptOut` + `typescriptOptions`; `fromMap`; `toMap`; register `TypeScriptGeneratorAdapter()` in the adapter list ~line 721)
- Modify: `lib/src/pigeon_lib_internal.dart` (add `InternalPigeonOptions.typescriptOptions` field + merge; add `TypeScriptGeneratorAdapter` class)
- Modify: `lib/pigeon.dart` (export `TypeScriptOptions`)
- Modify: `tool/shared/generation.dart` (`runPigeon` gains `typescriptOut`; add a `json_kitchen` TypeScript arm)
- Modify: `platform_tests/test_plugin/.gitignore` (ignore the generated `JsonKitchen.gen.ts`)
- Test: `test/typescript_generator_test.dart` (add an integration group)

**Interfaces:**
- Consumes: `TypeScriptGenerator`, `TypeScriptOptions`, `InternalTypeScriptOptions` from Tasks 1–5.
- Produces: `PigeonOptions.typescriptOut` (`String?`), `PigeonOptions.typescriptOptions` (`TypeScriptOptions?`), `InternalPigeonOptions.typescriptOptions` (`InternalTypeScriptOptions?`), `TypeScriptGeneratorAdapter`.

- [ ] **Step 1: Write the failing test**

```dart
// Add at the top of test/typescript_generator_test.dart:
import 'package:pigeon/src/pigeon_lib.dart';

// New group:
group('PigeonOptions wiring', () {
  test('typescriptOut round-trips through toMap/fromMap', () {
    const PigeonOptions options = PigeonOptions(
      typescriptOut: 'gen/models.ts',
      typescriptOptions: TypeScriptOptions(),
    );
    final PigeonOptions restored = PigeonOptions.fromMap(options.toMap());
    expect(restored.typescriptOut, 'gen/models.ts');
    expect(restored.typescriptOptions, isNotNull);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dart test test/typescript_generator_test.dart -n "PigeonOptions wiring"`
Expected: FAIL — `PigeonOptions` has no `typescriptOut`.

- [ ] **Step 3: Add the public option to `PigeonOptions`**

In `lib/src/pigeon_lib.dart`, add the constructor params (after `kotlinOptions`), the fields, the `fromMap` entries, and the `toMap` entries — mirroring `kotlinOut`/`kotlinOptions` exactly:

```dart
// constructor (after this.kotlinOptions,)
    this.typescriptOut,
    this.typescriptOptions,

// fields (after `final KotlinOptions? kotlinOptions;`)
  /// Path to the TypeScript file that will be generated.
  final String? typescriptOut;

  /// Options that control how TypeScript will be generated.
  final TypeScriptOptions? typescriptOptions;

// fromMap (after the kotlinOptions entry)
      typescriptOut: map['typescriptOut'] as String?,
      typescriptOptions:
          map.containsKey('typescriptOptions')
              ? TypeScriptOptions.fromMap(
                map['typescriptOptions']! as Map<String, Object>,
              )
              : null,

// toMap (after the kotlinOptions entry)
      if (typescriptOut != null) 'typescriptOut': typescriptOut!,
      if (typescriptOptions != null)
        'typescriptOptions': typescriptOptions!.toMap(),
```

Add the import at the top of `pigeon_lib.dart` if `TypeScriptOptions` is not already visible (it is re-exported via `pigeon.dart`, but `pigeon_lib.dart` needs a direct import):

```dart
import 'typescript/typescript_generator.dart';
```

Register the adapter in the default list (~line 721):

```dart
          KotlinGeneratorAdapter(),
          TypeScriptGeneratorAdapter(),
```

- [ ] **Step 4: Add the internal option + adapter to `pigeon_lib_internal.dart`**

```dart
// In InternalPigeonOptions constructor params (after this.kotlinOptions,) — NOT required (nullable):
    this.typescriptOptions,

// In _fromPigeonOptionsWithHeader, after the kotlinOptions merge block:
      typescriptOptions =
          options.typescriptOut == null
              ? null
              : InternalTypeScriptOptions.fromTypeScriptOptions(
                options.typescriptOptions ?? const TypeScriptOptions(),
                typescriptOut: options.typescriptOut!,
                copyrightHeader: copyrightHeader,
              ),

// Field (after `final InternalKotlinOptions? kotlinOptions;`)
  /// Options that control how TypeScript will be generated.
  final InternalTypeScriptOptions? typescriptOptions;

// New adapter (near KotlinGeneratorAdapter):
/// A [GeneratorAdapter] that generates TypeScript source code.
class TypeScriptGeneratorAdapter implements GeneratorAdapter {
  /// Constructor for [TypeScriptGeneratorAdapter].
  TypeScriptGeneratorAdapter({
    this.fileTypeList = const <FileType>[FileType.na],
  });

  @override
  List<FileType> fileTypeList;

  @override
  void generate(
    StringSink sink,
    InternalPigeonOptions options,
    Root root,
    FileType fileType,
  ) {
    if (options.typescriptOptions == null) {
      return;
    }
    const TypeScriptGenerator generator = TypeScriptGenerator();
    generator.generate(
      options.typescriptOptions!,
      root,
      sink,
      dartPackageName: options.dartPackageName,
    );
  }

  @override
  IOSink? shouldGenerate(InternalPigeonOptions options, FileType _) =>
      _openSink(
        options.typescriptOptions?.typescriptOut,
        basePath: options.basePath ?? '',
      );

  @override
  List<Error> validate(InternalPigeonOptions options, Root root) => <Error>[];
}
```

Add the import at the top of `pigeon_lib_internal.dart`:

```dart
import 'typescript/typescript_generator.dart';
```

- [ ] **Step 5: Export from `lib/pigeon.dart`**

```dart
// after the kotlin export block:
export 'src/typescript/typescript_generator.dart' show TypeScriptOptions;
```

- [ ] **Step 6: Run wiring test + analyzer**

Run: `dart test test/typescript_generator_test.dart -n "PigeonOptions wiring"` and `dart analyze lib`
Expected: PASS; analyzer clean.

- [ ] **Step 7: Wire the kitchen generation in `tool/shared/generation.dart`**

Add a `typescriptOut` parameter to `runPigeon` (near the `kotlinOut`/`swiftOut` params) and pass it into the `PigeonOptions`:

```dart
// param list:
  String? typescriptOut,

// in the PigeonOptions(...) construction (near kotlinOut/kotlinOptions):
    typescriptOut: typescriptOut,
    typescriptOptions:
        typescriptOut == null ? null : const TypeScriptOptions(),
```

Add a `json_kitchen` TypeScript arm at the end of `generateTestPigeons`, mirroring the Swift arm (~line 246). The existing arms use `outputBase = p.join(baseDir, 'platform_tests', 'test_plugin')`; the TS harness is a sibling dir, so define a base for it and write there. Place this arm before the final `return 0;` (and its non-zero guard):

```dart
  // TypeScript half of the same kitchen-sink, generated into the local TS
  // round-trip harness (platform_tests/typescript_test). Byte-identical JSON
  // from the one contract; zero runtime deps in the emitted code.
  final String tsOutputBase = p.join(baseDir, 'platform_tests', 'typescript_test');
  final int jsonKitchenTsCode = await runPigeon(
    input: './pigeons/json_kitchen.dart',
    dartPackageName: 'pigeon_integration_tests',
    suppressVersion: true,
    typescriptOut: p.join(tsOutputBase, 'gen', 'json_kitchen.gen.ts'),
  );
  if (jsonKitchenTsCode != 0) {
    return jsonKitchenTsCode;
  }
```

(`baseDir` and the `p` path import are already in scope in `generateTestPigeons` — the Kotlin/Swift arms use `outputBase`, built from the same `baseDir`/`p`.)

- [ ] **Step 8: Gitignore the generated TS artifact**

Create `platform_tests/typescript_test/.gitignore` now (the harness dir is new; the generated `gen/` must be ignored before Step 9 writes into it):

```
node_modules/
gen/
```

- [ ] **Step 9: Generate and verify the file appears**

Run: `dart run tool/generate.dart --files=test`
Expected: exits non-zero at the format step (known env issue) but the `.ts` file is written. Confirm it exists and starts with the Pigeon banner + `PigeonJsonError`.

Run: `dart analyze lib` and `dart test test/typescript_generator_test.dart`
Expected: analyzer clean; all generator tests pass.

- [ ] **Step 10: Commit**

```bash
git add lib/src/pigeon_lib.dart lib/src/pigeon_lib_internal.dart lib/pigeon.dart tool/shared/generation.dart test/typescript_generator_test.dart platform_tests/typescript_test/.gitignore
git commit -m "feat(pigeon): register TypeScript generator (typescriptOut) + kitchen wiring"
```

---

### Task 7: Kitchen round-trip + cross-language byte-identity (local, not CI)

**Files:**
- Create: `platform_tests/typescript_test/package.json`
- Create: `platform_tests/typescript_test/tsconfig.json`
- Create: `platform_tests/typescript_test/json_kitchen.roundtrip.test.ts`
- Create: `platform_tests/typescript_test/json_kitchen.golden.json` (committed canonical golden, OUTSIDE the gitignored `gen/`; see Self-Review (a))
- (Already created in Task 6 Step 8: `platform_tests/typescript_test/.gitignore`)
- Generated (gitignored): `platform_tests/typescript_test/gen/json_kitchen.gen.ts`

**Interfaces:**
- Consumes: the generated `gen/json_kitchen.gen.ts` (from the Task 6 `typescriptOut` arm pointed here) — exports `ksAllFromJson`/`ksAllToJson`/`ksAllToJsonString`/`ksShapeFromJson`, etc.

- [ ] **Step 1: Point the kitchen generation at this dir**

Confirm the Task 6 Step 7 arm writes to `platform_tests/typescript_test/gen/json_kitchen.gen.ts`. Run `dart run tool/generate.dart --files=test` and confirm the file is present (ignore the format-step non-zero exit).

- [ ] **Step 2: Add the harness config**

```json
// package.json
{
  "name": "pigeon-typescript-kitchen",
  "private": true,
  "type": "module",
  "scripts": { "test": "vitest run" },
  "devDependencies": { "typescript": "^5.4.0", "vitest": "^1.6.0" }
}
```

```json
// tsconfig.json
{
  "compilerOptions": {
    "target": "ES2020",
    "module": "ESNext",
    "moduleResolution": "bundler",
    "strict": true,
    "noEmit": true
  }
}
```

- [ ] **Step 3: Write the round-trip + validator test**

```ts
// json_kitchen.roundtrip.test.ts
import { describe, it, expect } from 'vitest';
import {
  ksAllFromJson, ksAllToJson, ksAllToJsonString, ksAllFromJsonString,
  ksShapeFromJson, PigeonJsonError, type KsAll,
} from './gen/json_kitchen.gen';

// A fully-populated KsAll fixture in the WIRE (JSON-native) shape.
const ksAll: KsAll = {
  i: 1, d: 2.5, s: 'x', b: true,
  bytes: 'AQID',            // base64
  i32: [1, 2], i64: [3, 4], f64: [1.5, 2.5],
  e: 'betaTwo',
  inner: { value: 7 },
  intList: [1, 2], strList: ['a', 'b'],
  strIntMap: { a: 1 }, intDoubleMap: { '1': 2.5 },
  nestedInts: [[1, 2]], mapOfLists: { a: [1] },
  enumList: ['alpha'], innerList: [{ value: 1 }],
  enumKeyMap: { alpha: 1 }, innerValMap: { a: { value: 2 } },
  shape: { type: 'KsCircle', radius: 1 },
  shapes: [{ type: 'KsSquare', side: 2 }],
  nInt: null, nStr: null, nEnum: null, nInner: null, nBytes: null,
  nStrList: null, nMap: null, nInnerElemList: [null], nValMap: { a: null },
  nShape: null,
};

// Canonical (sorted-keys) serializer + number normalization (1.0 -> 1),
// mirroring the Swift kitchen test's comparison strategy.
function canonical(v: unknown): string {
  return JSON.stringify(v, (_k, val) =>
    val && typeof val === 'object' && !Array.isArray(val)
      ? Object.fromEntries(Object.keys(val).sort().map((k) => [k, (val as Record<string, unknown>)[k]]))
      : val,
  );
}

describe('KsAll round-trip', () => {
  it('toJsonString -> fromJsonString -> deep-equal', () => {
    const round = ksAllFromJsonString(ksAllToJsonString(ksAll));
    expect(round).toEqual(ksAll);
  });

  it('nullable keys are present with null (not omitted)', () => {
    const obj = ksAllToJson(ksAll) as Record<string, unknown>;
    expect('nInt' in obj).toBe(true);
    expect(obj.nInt).toBeNull();
  });

  it('tolerates unknown extra keys', () => {
    const withExtra = { ...(ksAllToJson(ksAll) as object), unexpected: 123 };
    expect(() => ksAllFromJson(withExtra)).not.toThrow();
  });

  it('rejects malformed input with PigeonJsonError', () => {
    expect(() => ksAllFromJson({ ...(ksAllToJson(ksAll) as object), i: 'nope' })).toThrow(PigeonJsonError);
  });

  it('dispatches sealed types on the discriminator', () => {
    expect(ksShapeFromJson({ type: 'KsCircle', radius: 3 })).toEqual({ type: 'KsCircle', radius: 3 });
    expect(() => ksShapeFromJson({ type: 'Nope' })).toThrow(PigeonJsonError);
  });
});

// Cross-language byte-identity (local): compare canonical JSON against a golden
// captured from the Dart/Kotlin/Swift kitchen for the SAME fixture values.
// Store the golden as gen/json_kitchen.golden.json (produced once from the Dart
// round-trip test's toJsonString output, canonicalized) and assert equality.
```

- [ ] **Step 4: Run the harness locally**

Run: `cd platform_tests/typescript_test && npm install && npm test`
Expected: all round-trip + validator tests PASS.

Note (local-only): this needs a Node/TS toolchain and is NOT a CI gate — same status as the Kotlin/Swift kitchen tests per `CLAUDE.md`. If the toolchain is unavailable, `log` that this step was skipped rather than marking it passed.

- [ ] **Step 5: Commit**

```bash
git add platform_tests/typescript_test/package.json platform_tests/typescript_test/tsconfig.json platform_tests/typescript_test/json_kitchen.roundtrip.test.ts platform_tests/typescript_test/json_kitchen.golden.json
git commit -m "test(pigeon): TypeScript kitchen round-trip + validator harness (local)"
```

---

### Task 8: Document the generator in `packages/pigeon/CLAUDE.md`

**Files:**
- Modify: `packages/pigeon/CLAUDE.md` (new numbered section after `copyWith`)

- [ ] **Step 1: Add the fork-section documentation**

Add a section mirroring the `generateJson`/`copyWith` sections, covering: the new files (`lib/src/typescript/typescript_generator.dart`, `typescript_emitter.dart`, `test/typescript_generator_test.dart`, `platform_tests/typescript_test/*`), the additive edits (the `typescriptOut`/`typescriptOptions` on `PigeonOptions`/`InternalPigeonOptions`, the `TypeScriptGeneratorAdapter` + adapter-list entry, the `pigeon.dart` export, the `generation.dart` kitchen arm), the JSON-native representation + throw-on-invalid + tolerate-unknown-keys semantics, and the rebase notes (new files replay clean; existing-file touches are the only conflict spots).

```markdown
## 5. TypeScript generator — models-only, zero-dep

First-class `typescriptOut` output emitting plain-TS interfaces + hand-written
validating `toJson`/`fromJson` (no runtime deps) from the same contract as the
other languages. Representation is JSON-native (runtime == wire): `Uint8List`→
base64 `string`, `Map`→`Record<string,V>`, enums→string unions, sealed→
discriminated union on a `"type"` first-key. `fromJson` throws `PigeonJsonError`
on invalid input but tolerates unknown keys (forward-compat); `toJson` rebuilds
in Dart field order for byte-identical JSON.

### New files — replay as-is on rebase, never conflict
- `lib/src/typescript/typescript_generator.dart` (options + generator class)
- `lib/src/typescript/typescript_emitter.dart` (the emitter)
- `test/typescript_generator_test.dart` (unit tests — CI gate)
- `platform_tests/typescript_test/*` (local round-trip harness — not CI)

### Additive edits to existing files — the ONLY conflict-prone spots
- `lib/src/pigeon_lib.dart`: `PigeonOptions.typescriptOut` + `typescriptOptions`
  (ctor/fields/fromMap/toMap); `TypeScriptGeneratorAdapter()` in the adapter list.
- `lib/src/pigeon_lib_internal.dart`: `InternalPigeonOptions.typescriptOptions`
  + merge; `TypeScriptGeneratorAdapter` class.
- `lib/pigeon.dart`: export `TypeScriptOptions`.
- `tool/shared/generation.dart`: `typescriptOut` on `runPigeon` + a `json_kitchen`
  TS arm.
```

- [ ] **Step 2: Verify**

Run: `dart analyze lib` and `dart test test/typescript_generator_test.dart`
Expected: analyzer clean; all tests pass. (Docs-only change; no new behavior.)

- [ ] **Step 3: Commit**

```bash
git add packages/pigeon/CLAUDE.md
git commit -m "docs(pigeon): document the TypeScript generator fork section"
```

---

## Self-Review notes

- **Spec coverage:** §2 (first-class, models-only) → Tasks 1,6. §3.1–3.3 (plain-TS + validators + throw + tolerate-unknown + canonical toJson) → Tasks 1,3,4. §3.4 (enums) → Task 2. §3.5 (sealed) → Task 5. §3.6 (map-key-as-string, int64) → Tasks 4 (map keys read as strings via `asRecord`/`Record<string,V>`; int64 → `number[]`). §4 (integration + files) → Tasks 1,6. §5 (tests) → Tasks 1–5 (unit, CI gate), Task 7 (round-trip + validators + byte-identity, local). §6/§7/§8 → Task 8 + Global Constraints.
- **Type consistency:** emitter helper names are stable across tasks — `_tsType`, `_fromJsonExpr`, `_toJsonExpr`, `_asNonNull`, `_needsToJson`, `_lowerFirst`, `_writeEnum`, `_writeClass`, `_writeSealedBase`, `writeTypeScript`. Generated function names follow `<lowerFirstClass>FromJson`/`ToJson`/`FromJsonString`/`ToJsonString`; enums `<lowerFirstEnum>FromJson`/`ToJson`.
- **Open confirmations for the executor:** (a) the cross-language golden JSON for the Task 7 byte-identity check is captured once from the Dart kitchen round-trip output (canonicalized) and committed as `platform_tests/typescript_test/json_kitchen.golden.json` (outside the gitignored `gen/`); (b) the generated `gen/` dir is covered by `platform_tests/typescript_test/.gitignore` (created in Task 6 Step 8) — no existing `.gitignore` edit needed since the harness dir is new.
