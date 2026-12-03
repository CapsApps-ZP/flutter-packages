# Pigeon TypeScript generator — design

- **Date:** 2026-09-01
- **Branch:** `pigeon/json_serialization`
- **Status:** Design approved (revised 2026-09-01 — **superstruct removed** in favor of zero-dependency plain-TS models + hand-written validating `fromJson`/`toJson`, per deeper review against the actual consumer). Ready for implementation planning.
- **Scope owner:** this Pigeon fork (CapsApps-ZP), not upstream `flutter/packages`

## 1. Context & motivation

This fork already adds an opt-in `generateJson` option to Pigeon's **Kotlin**,
**Swift**, and **Dart** generators, emitting `toJson`/`fromJson` (+ `*String`
variants) on generated data classes against a **shared JSON contract**. The
models are the single source of truth for a contract that is also consumed by a
**backend (GreenHive)**, which validates the JSON these mobile clients produce
and builds JSON to send back. The backend **requires validation** of that JSON —
it does not require any specific validation library.

Today the TS side of this contract is maintained outside this package. This
design adds a **TypeScript generator to Pigeon itself**, so the TS side is
generated from the same `.dart` contract as every other language — closing the
loop and removing a hand-maintained mirror.

**Out of scope (explicitly):** how the generated `.ts` is delivered to /
versioned / consumed by the backend, and any consumer-side concerns (archival,
kappsel-heuristics, etc.). This package's responsibility ends at emitting a
public, correct `.ts` output. Everything downstream is the backend team's
concern.

## 2. Chosen approach — first-class Pigeon language, models-only

TypeScript is a **brand-new language** for Pigeon (not present upstream). It is
added as a **first-class output**, exactly like Kotlin/Swift: a `typescriptOut`
path plus a registered `GeneratorAdapter`, configured via `@ConfigurePigeon`.

Rejected alternative: a bolt-on `tool/` script that emits TS out-of-band. It
would avoid touching `pigeon_lib.dart` but is non-idiomatic, duplicates
parsing/config, and its "smaller rebase" is illusory (moves the mess elsewhere).
Adding a language is inherently a larger fork change than a toggle; the
idiomatic path is worth it and follows a template proven 7× in this repo.

The generator is **models-only**: it emits enums + data classes + hand-written
`toJson`/`fromJson`. It deliberately ignores host/flutter APIs, codecs, and
proxy APIs — those are meaningless for a backend TS consumer (YAGNI).

## 3. Output design

### 3.1 Representation: plain TS + hand-written validators (zero runtime deps)

The generated output is **plain TypeScript with no third-party runtime
dependency**. For each type the generator emits:

- one `interface` / `type` (the model), and
- hand-written `fromJson` / `toJson` functions (+ `*String` variants) that carry
  the validation.

There is **no schema library** (superstruct or otherwise). The earlier
single-source-of-truth argument for superstruct (a derived type that cannot
drift from its validator) is satisfied a simpler way here: **the generator emits
both the interface AND the validator from the same Pigeon AST**, so they cannot
drift by construction. Since `fromJson` already performs the required
validation, a schema library adds a dependency without adding capability — and
its default strictness is actively wrong for this contract (see §3.3,
forward-compatibility).

Both runtime representations from the earlier draft still apply; we ship the
minimal one:

- **🅐 JSON-native (CHOSEN):** runtime shape == wire shape. `Uint8List` stays a
  base64 `string`; `Map<K,V>` stays `Record<string, V>`. Minimal code.
- **🅑 Rich runtime (deferred):** natural TS types (`Uint8Array`, `Map<number,…>`)
  with real encode/decode in `toJson`/`fromJson`. More code; the wire format is
  identical either way, so this is a pure future migration if the backend needs
  it.

```ts
export interface KsInner { value: number }

export function ksInnerFromJson(raw: unknown): KsInner {
  const o = asObject(raw);
  return { value: asInt(o['value']) };        // validates; ignores unknown keys
}
export function ksInnerToJson(x: KsInner): unknown {
  return { value: x.value };                   // canonical order
}
export const ksInnerFromJsonString = (s: string): KsInner => ksInnerFromJson(JSON.parse(s));
export const ksInnerToJsonString   = (x: KsInner): string => JSON.stringify(ksInnerToJson(x));
```

### 3.2 Type mapping (🅐)

| Dart | TS runtime type | `fromJson` reads via |
|---|---|---|
| `int` | `number` | `asInt` (`typeof number` + `Number.isInteger`) |
| `double` | `number` | `asNumber` (`typeof number`) |
| `String` | `string` | `asString` |
| `bool` | `boolean` | `asBool` |
| `Uint8List` | `string` (base64) | `asString` |
| `Int32List` / `Int64List` | `number[]` | `asArray(...).map(asInt)` |
| `Float64List` | `number[]` | `asArray(...).map(asNumber)` |
| `List<T>` | `T[]` | `asArray(...).map(<T>)` |
| `Map<K,V>` | `Record<string, V>` | `mapValues(asRecord(...), <V>)` |
| enum `E` | `'a' \| 'b'` | `eFromJson` (membership check) |
| class `C` | `C` | `cFromJson` (recursion) |
| sealed `S` | `Sub1 \| Sub2` | `sFromJson` (switch on `type`) |
| `T?` | `T \| null` | `nullable(v, <T>)` |

Recursion composes nesting, e.g. `List<KsInner?>` →
`asArray(o['x']).map((e) => nullable(e, ksInnerFromJson))`.

### 3.3 Validation, `toJson`, `fromJson` mechanics

A small set of validation helpers + a `PigeonJsonError` are emitted **once** at
the top of the file:

```ts
export class PigeonJsonError extends Error {}

function asObject(v: unknown): Record<string, unknown> {
  if (v === null || typeof v !== 'object' || Array.isArray(v)) throw new PigeonJsonError('expected object');
  return v as Record<string, unknown>;
}
function asInt(v: unknown): number {
  if (typeof v !== 'number' || !Number.isInteger(v)) throw new PigeonJsonError('expected integer');
  return v;
}
// asNumber / asString / asBool / asArray / asRecord / mapValues / nullable — analogous
function nullable<T>(v: unknown, f: (x: unknown) => T): T | null {
  return v === null || v === undefined ? null : f(v);
}
```

Four baked-in decisions:

1. **`fromJson` really validates.** It checks required keys are present with the
   right JS type (`typeof` / `Array.isArray`), enum values are members, recurses
   into class fields, and treats `T?` as "key present, value may be `null`". Bad
   input throws `PigeonJsonError` — the trust boundary for untrusted client JSON.
   This is *why* no schema library is needed: the validation lives here.
2. **Tolerant of unknown keys (forward-compatible).** `fromJson` reads the fields
   it knows and **ignores extras** — it never rejects an object for having
   additional keys. The contract evolves additively, so an older generated model
   must be able to read a newer payload. (This is exactly where superstruct's
   strict `s.object` would have been wrong: it rejects unknown keys, breaking
   forward-compat.)
3. **`toJson` is an explicit canonical rebuild** — it emits the wire object **in
   Dart field-declaration order** (`type` first for sealed subclasses, matching
   the Kotlin/Swift/Dart emitters). This guarantees a **byte-identical** string
   regardless of the key order the backend used when constructing the object.
4. **Stricter reads where free:** `int`→`asInt` (integer check), `double`→
   `asNumber`; `T?`→`nullable` (key present, value may be `null`).

### 3.4 Enums

Encoded by the **Dart constant name verbatim** (e.g. `betaTwo`, not
`BETA_TWO`). In 🅐 the runtime value *is* the string:

```ts
export type KsEnum = 'alpha' | 'betaTwo';
const ksEnumMembers: readonly KsEnum[] = ['alpha', 'betaTwo'];
export function ksEnumFromJson(v: unknown): KsEnum {
  if (typeof v === 'string' && (ksEnumMembers as readonly string[]).includes(v)) return v as KsEnum;
  throw new PigeonJsonError(`invalid KsEnum: ${String(v)}`);
}
export const ksEnumToJson = (x: KsEnum): string => x;
```

### 3.5 Sealed hierarchies → discriminated union (hand-written)

Confirmed against the generated Kotlin/Swift/Dart: the mobile side emits the
`type` discriminator (= the Pigeon class name) as the **first key**, and the
sealed base's `fromJson` switches on `pigeonMap["type"]`. TS honors this.

**Decision (left open by the handoff):** keep `type` **in the in-memory
interface** of each subclass. This is the idiomatic TS discriminated-union
pattern — it lets the backend `switch (x.type)` with exhaustiveness, and makes
`toJson` dispatch trivial. (`type` is validated on read and re-emitted first on
write.)

```ts
export interface KsCircle { type: 'KsCircle'; radius: number }
export interface KsSquare { type: 'KsSquare'; side: number }
export type KsShape = KsCircle | KsSquare;

export function ksCircleFromJson(raw: unknown): KsCircle {
  const o = asObject(raw);
  return { type: 'KsCircle', radius: asNumber(o['radius']) };
}
export function ksCircleToJson(x: KsCircle): unknown {
  return { type: 'KsCircle', radius: x.radius };   // type first
}
// … KsSquare analogous …

export function ksShapeFromJson(raw: unknown): KsShape {
  const o = asObject(raw);
  switch (o['type']) {                               // dispatch on discriminator
    case 'KsCircle': return ksCircleFromJson(o);
    case 'KsSquare': return ksSquareFromJson(o);
    default: throw new PigeonJsonError(`unknown KsShape type: ${String(o['type'])}`);
  }
}
export function ksShapeToJson(x: KsShape): unknown {
  switch (x.type) {                                  // exhaustive
    case 'KsCircle': return ksCircleToJson(x);
    case 'KsSquare': return ksSquareToJson(x);
  }
}
```

Hand-written `switch` also yields **precise error messages** (which member/why),
unlike a generic union validator.

### 3.6 Deliberate minimal-mode simplifications

- **Map keys** read as strings even for `Map<KsEnum,V>` / `Map<int,V>` (keys are
  stringified on the wire anyway). Enum-key-name validation is a possible later
  refinement in the map helper.
- **`Int64List` / `int64`** → `number[]` / `number`; values > 2^53 lose precision
  in JS. Inherent to JSON+JS and inherited from the contract (other languages
  emit plain numbers too). Documented, not fixed.

## 4. Integration points

### New files (replay-as-is on rebase; never conflict)

- `lib/src/typescript/typescript_generator.dart` — `TypeScriptGenerator`
  (extends `Generator<InternalTypeScriptOptions>` **directly**, not
  `StructuredGenerator`, since models-only), plus `TypeScriptOptions` /
  `InternalTypeScriptOptions`. `generate()` writes: prologue (generated banner +
  the emitted `PigeonJsonError` and `asObject`/`asInt`/… validation helpers; **no
  imports**) → enums → classes (interface + `from/toJson` + `*String`) → sealed
  unions.
- `test/typescript_generator_test.dart` — unit tests (primary dev loop).

### Additive edits to existing files (small, template-shaped — the only conflict-prone spots)

| File | Change | Mirrors |
|---|---|---|
| `lib/src/pigeon_lib.dart` | `PigeonOptions.typescriptOut` + `typescriptOptions` (ctor, fields, `fromMap`/`toMap`/`merge`); `TypeScriptGeneratorAdapter()` in the adapter list (~line 728) | `kotlinOut` / `KotlinGeneratorAdapter` |
| `lib/src/pigeon_lib_internal.dart` | `InternalPigeonOptions.typescriptOptions` + merge (like lines 86–91); new `TypeScriptGeneratorAdapter` (`generate` / `shouldGenerate`→`typescriptOut` / `validate`→`[]`) | `KotlinGeneratorAdapter` |
| `lib/pigeon.dart` | export `TypeScriptOptions` (so `@ConfigurePigeon` can reference it) | `KotlinOptions` export |
| `tool/shared/generation.dart` | a `json_kitchen` arm emitting `typescriptOut` (gitignored artifact) | swift/kotlin kitchen arm |

Consumer usage:
`@ConfigurePigeon(PigeonOptions(typescriptOut: 'gen/foo.ts', typescriptOptions: TypeScriptOptions()))`.

`TypeScriptOptions` starts minimal (JSON is always on for TS — it is the whole
point). Fields can be added later following the `KotlinOptions` pattern.

## 5. Testing strategy

1. **Unit tests** (`test/typescript_generator_test.dart`, **CI gate**) — build a
   `Root` with classes/enums/sealed, call `generate()`, assert on the output
   string: interfaces, `from/toJson` bodies, validation-helper calls, canonical
   key order in `toJson`, nullable-as-`nullable(…)`, enum membership check,
   discriminated-union `switch`. This is the dev loop (write real target tests,
   no throwaway dump scripts).
2. **TS round-trip + validator behavior** (local, like the other kitchens —
   **not** a CI gate) — generate `.ts` from `pigeons/json_kitchen.dart` and run
   it in a JS/TS runtime. The generated code has **zero third-party deps** (no
   superstruct install); a JS runtime (node + a TS runner) is still needed to
   execute it. Cover:
   - `toJsonString → fromJsonString → deepEqual` on a `KsAll` fixture;
   - **validator behavior** — valid input accepted; malformed input rejected
     (`PigeonJsonError`); **unknown keys tolerated**; sealed dispatch on the
     discriminator; nullable field present-with-`null`.
3. **Cross-language byte-identity golden** — TS `toJsonString(fixture)` compared
   **canonically** (sorted keys, as the Swift kitchen test did) against the
   reference JSON from Dart/Kotlin/Swift for the same fixtures. Closes the
   "byte-identical" guarantee. Addresses the number-format edge (`1.0`→`1`) via
   canonicalization + number normalization.
4. **Local gates:** `dart analyze lib` + `dart test test/typescript_generator_test.dart`.

## 6. Known costs & limitations

- **Zero third-party runtime deps** in the generated output — a plus for the
  backend (nothing to add to its dependency tree; nothing to vendor).
- **Hand-written validation = more emitter code.** The generator emits the
  validation helpers and per-field checks itself, which is more emitter logic
  than delegating to a library — and it must be covered by solid validator tests
  (§5.2). This is the accepted trade for zero-dep + forward-compat correctness.
- **A JS/TS runtime is still needed to *run* the round-trip test** (node + a TS
  runner), though no third-party packages are installed. Per `CLAUDE.md`, kitchen
  tests are "local integration tests, not CI gates"; the TS round-trip is
  likewise local. The generator and its Dart unit tests stay pure (no JS).
- **`int64` precision** in JS (see §3.6).

## 7. Rebase impact

Consistent with the fork philosophy: all real logic lives in **new files**
(`lib/src/typescript/…`, `test/typescript_generator_test.dart`) that replay
cleanly. Existing-file touches are small and additive (§4). A new section will
be added to `packages/pigeon/CLAUDE.md` documenting the TypeScript generator
alongside `generateJson` and `copyWith`. Do **not** bump
`pubspec.yaml`/`pigeonVersion`/`CHANGELOG.md` (fork consumed by git ref;
`version_test` stays green).

## 8. Future work

- **🅑 rich-runtime mode** if the backend needs `Uint8Array` / `Map` — a `toJson`/
  `fromJson` transform layer over the same (unchanged) wire format. Independent
  of representation-library choices.
- **Enum-key-name validation** for `Map<Enum,V>` in the hand-written map helper.
- Additional `TypeScriptOptions` (e.g. import style / module format) as needs arise.
