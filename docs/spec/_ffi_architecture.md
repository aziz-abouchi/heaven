# Foreign Function Interface (FFI) — architecture and contract

**Status:** architecture proposal. This document does not claim that the listed adapters or language syntax are implemented. The current repository contains a partial C-oriented `extern fn` surface, native ABI declarations in Zig, a WebAssembly host ABI inventory, and target-specific interop specifications. A complete, safe, bidirectional FFI is not yet established.

## 1. Purpose

Heaven must be able to consume and expose capabilities implemented by other languages, runtimes, operating systems, devices and remote services without silently weakening Heaven's type, effect, ownership, resource or security contracts.

FFI is not one calling convention. It is a family of boundary protocols. Every boundary is described by a versioned contract and classified by its fidelity, safety, provenance and execution model.

The compiler must distinguish:
- a foreign function call from a foreign data representation;
- a native ABI from a serialization or RPC protocol;
- a capability being technically available from permission to invoke it;
- an adapter that preserves semantics from one that merely makes a call possible.

## 2. Interoperability families

| Family | Examples | Primary boundary |
|---|---|---|
| Native C ABI | C, C-compatible C++, Rust `extern "C"`, Zig `callconv(.c)`, Fortran ISO_C_BINDING, Ada bindings | symbols, calling convention, layout |
| Platform ABI | POSIX, Linux, BSD, Win32, macOS, embedded vendor ABI | syscalls, handles, structures, callbacks |
| Processor ABI | SysV AMD64, Windows x64, AArch64 AAPCS, RISC-V psABI | registers, stack, alignment, return values |
| JVM | JNI, JNA, Panama / Foreign Function & Memory API | JVM/native boundary |
| .NET | P/Invoke, UnmanagedCallersOnly, NativeAOT | managed/native boundary |
| WebAssembly | core imports/exports, WASI, WIT, Component Model, Canonical ABI | module and component boundary |
| JavaScript | browser Web APIs, WebAssembly JS API, Node-API | host/runtime boundary |
| Python | CPython C API, HPy, buffer protocol, capsules | interpreter and object boundary |
| GPU | CUDA, HIP, OpenCL, Vulkan, Metal, SYCL | device queues, buffers, kernels |
| Databases | SQLite, libpq, ODBC, ADBC | handles, statements, transactions |
| RPC and schemas | gRPC, Protobuf, Cap'n Proto, FlatBuffers, Thrift | serialized messages and calls |
| Distributed protocols | sockets, QUIC, SCTP, WebRTC, libp2p | sessions, messages, streams |
| Hardware | USB, PCIe, GPIO, I²C, SPI, CAN | device handles and register/protocol access |
| Component systems | COM, D-Bus, XPC, CORBA, Windows Runtime | object/service contracts |
| Media | FFmpeg, GStreamer, ALSA, CoreAudio, PipeWire | buffers, streams, callbacks |
| Cryptography | OpenSSL, libsodium, PKCS#11 | keys, contexts, opaque handles |

The table is a roadmap, not a feature-completeness claim. Each family requires its own adapter and conformance profile.

## 3. A single semantic model, multiple transports

The common FFI model should describe a boundary independently of a particular target:

```text
ForeignInterface
  identity: package / library / module / symbol
  version: interface + ABI + provider version
  transport: direct | dynamic | component | interpreter | rpc | device
  target: architecture + OS + runtime + ABI profile
  signature: parameters + result + representation
  effects: IO / network / state / blocking / unsafe / ...
  ownership: borrow / transfer / shared / pinned / opaque
  failure: error mapping + cancellation + panic/exception policy
  concurrency: thread safety + reentrancy + callback rules
  authority: required capabilities + grants
  provenance: source + digest + provider identity
  fidelity: Exact | Normalized | Partial | Lossy
  explanation: decision record + evidence references
```

This descriptor is a semantic contract. It must not be reduced to a raw function pointer or a symbol name.

## 4. ABI and type mapping

### 4.1 Scalar types

Mappings must be explicit and width-preserving: signed and unsigned integers, floating-point formats, booleans, character units, pointer widths and platform-sized integers. No implicit narrowing, sign changes or assumptions about C `long` width are permitted.

### 4.2 Aggregates

Support should be staged:
1. opaque handles and pointers;
2. fixed-layout structs with verified size, alignment and field offsets;
3. arrays and slices represented as pointer plus explicit length;
4. tagged unions with an explicit tag contract;
5. packed records and bitfields only through target-specific verified adapters.

A Heaven algebraic data type is not automatically ABI-compatible with a C struct or union. Layout must be selected by an explicit representation annotation/profile and verified against the target compiler or headers.

### 4.3 Strings and buffers

Every boundary must state encoding, terminator convention, length unit, mutability, ownership and lifetime. A pointer to a NUL-terminated string is not interchangeable with a length-delimited UTF-8 slice. Binary buffers must carry explicit bounds.

### 4.4 Variadic functions

Variadic calls are target-specific and difficult to type-check. They should not be part of the safe FFI subset. Prefer fixed-signature shims. If variadics are ever supported, require an explicit unsafe declaration, ABI-specific validation and dedicated tests.

## 5. Ownership and QTT at the boundary

The FFI must preserve Heaven's linear/quantitative resource model rather than silently erase it.

Represent at least:
- borrowed input, with a statically or dynamically enforced lifetime;
- borrowed mutable input, with exclusive access;
- ownership transfer into the foreign provider;
- ownership returned by the provider;
- shared immutable data, only when the provider contract guarantees it;
- pinned memory for APIs retaining an address;
- opaque foreign handles with explicit close/release operations.

Allocator identity is part of the contract. Memory allocated by a foreign library must be released by its documented release function, not by Heaven's allocator. A callback buffer documented as borrowed expires at callback return unless copied or explicitly retained under a separate contract.

QTT quantities must constrain whether a handle can be copied, consumed, retained or released. If the foreign API's ownership behavior is unknown, the imported value remains unsafe/opaque and cannot be promoted to a safe Heaven type by inference.

## 6. Effects, errors, exceptions and cancellation

An imported function without a trustworthy effect declaration has an unknown/unsafe effect set. It must not be inferred pure merely because its signature has no visible state parameter.

Contracts must describe:
- blocking versus non-blocking behavior;
- filesystem, network, process, clock, device and global-state effects;
- allocation and resource consumption;
- callbacks and reentrancy;
- error codes, errno, HRESULT, status objects and out-parameters;
- cancellation and timeout behavior;
- panic, exception and unwind behavior.

C++ exceptions, Rust panics and managed exceptions must not cross an ABI boundary unless a specific interoperable runtime contract explicitly permits it. The default is to catch/map at the provider shim and return a declared error representation. Cancellation is not equivalent to timeout, and neither implies that a foreign operation has stopped.

## 7. Callbacks, threads and asynchronous APIs

Callbacks require explicit lifetime, calling convention, thread affinity, reentrancy, concurrency and revocation semantics. A callback registration should return a resource handle whose close operation prevents future calls and whose completion semantics define whether in-flight calls have drained.

Blocking foreign calls must be isolated from Heaven's scheduler according to a declared policy. A synchronous call must never be relabelled async merely because it is wrapped in a future. Async adapters must preserve completion, cancellation, backpressure and buffer ownership.

## 8. Safety levels

Every imported/exported boundary has one explicit level:

- **Safe wrapper:** all layout, lifetime, error, effect and capability obligations are enforced by a trusted adapter.
- **Audited boundary:** some obligations rely on a versioned provider contract and external evidence; assumptions are recorded.
- **Unsafe raw FFI:** caller accepts unchecked pointer/layout/lifetime or concurrency obligations. Unsafe use is lexically explicit and cannot silently taint unrelated code.
- **Unavailable:** no compatible provider or verified contract exists; compilation fails with a diagnostic.

An unsafe boundary must not be made safe by renaming, wrapping or hiding it. Safe wrappers must state exactly which invariants they establish and which remain assumptions.

## 9. Linking and loading modes

Support distinct modes instead of one overloaded `extern`:
- static symbol resolution at link time;
- dynamic library loading with explicit library identity and version constraints;
- weak/optional symbols with typed availability checks;
- plugin loading with manifest, signature/provenance and capability isolation;
- interpreter embedding or extension modules;
- WASM imports/exports and component composition;
- RPC and device protocols, which are not native function calls.

Dynamic loading must validate the resolved symbol's expected ABI profile. Symbol presence alone is not evidence of signature compatibility.

## 10. Import and export must be bidirectional

Heaven must support both:
- importing a foreign interface into a typed foreign representation;
- exporting a Heaven interface with a stable foreign ABI.

The reverse importer must preserve symbol identity, calling convention, layout metadata, ownership, effects, errors, version constraints and source provenance. Unknown foreign constructs remain explicit opaque nodes.

Every conversion is classified as `Exact`, `Normalized`, `Partial` or `Lossy`. Round-trip claims require executable fixtures and a declared semantic observation model. A generated C header is not proof that the implementation obeys the header.

## 11. Security and capabilities

An FFI call is a trust boundary. The interface descriptor declares the authority it requires; the host or deployment policy grants that authority. Availability does not imply authorization.

Required controls:
- deny undeclared imports and unresolved dynamic symbols;
- validate pointer ranges, lengths, alignment and integer conversions;
- enforce per-interface resource budgets and timeouts where meaningful;
- constrain library search paths and plugin provenance;
- isolate crash-prone or untrusted providers in a process/component boundary;
- record audit events without logging secrets;
- revoke callbacks, handles and capabilities when their scope ends.

A native in-process call cannot generally be sandboxed by a wrapper alone. Strong isolation requires a process, VM, WASM component or hardware boundary.

## 12. Explanation is mandatory

Every FFI declaration, adapter, ABI conversion and optimization must carry an explanation record:

- why the boundary is needed;
- provider, version, source and digest;
- target ABI and evidence used to select it;
- type/layout/ownership/effect mappings;
- assumptions and unknowns;
- alternatives considered (native reuse, shim, component, RPC, pure Heaven implementation);
- safety classification and capability grants;
- expected cost and benchmark evidence;
- failure modes and validation results.

Facts, inferences, assumptions and formal guarantees remain distinct. A manifest digest proves integrity of the manifest, not truth of its claims.

## 13. Implementation roadmap

| Phase | Deliverable | Exit condition |
|---|---|---|
| FFI-0 | Typed interface descriptor and versioned manifest schema | deterministic parse/serialize, validation and diagnostics |
| FFI-1 | C ABI scalar calls and opaque handles | native fixtures across supported ABIs |
| FFI-2 | Struct layout, slices, strings, ownership wrappers | layout probes, lifetime and allocator tests |
| FFI-3 | callbacks, errors, blocking and async contracts | cancellation, reentrancy and scheduler tests |
| FFI-4 | Rust/Zig/Fortran shims and header import | bidirectional round-trip fixtures |
| FFI-5 | dynamic loading and plugin manifests | version, symbol and provenance checks |
| FFI-6 | WASI/WIT Component Model | WIT generation/import, Canonical ABI and resource tests |
| FFI-7 | JVM, .NET, Python and JavaScript adapters | runtime-specific conformance suites |
| FFI-8 | GPU, database, media and hardware providers | provider profiles and resource/latency tests |
| FFI-9 | RPC and distributed interfaces | schema evolution, authentication, cancellation and fault tests |

The first deliverable should be a small, auditable C ABI subset. Do not attempt to implement every FFI family at once.

## 14. Current repository observations and gaps

The repository already contains:
- a partial `extern fn` surface described in the book, with C ABI completeness explicitly marked as roadmap;
- `src/backend/interop_codegen.zig` and the `heaven interop` commands, which validate a neutral JSON contract and generate scalar WIT and C headers, plus a bounded WIT importer;
- CI fixtures that validate generated WIT with the pinned upstream `wit-bindgen` tool and compile the generated C bindings/header syntax;
- direct Zig extern declarations for some native bridges, including WebRTC;
- a WebAssembly host ABI manifest and artifact import inspection tests;
- target-native compilation and backend capability-equalization specifications;
- JVM, BEAM, WASI and bidirectional target-interoperability design material.

The interop code generator is a contract/code-generation slice, not a callable FFI: it does not resolve or invoke foreign symbols, generate a complete native binding layer, or establish that a provider implementation obeys the generated header. Its current scalar subset and WIT round-trip are specified in [`_interop_codegen.md`](./_interop_codegen.md).

The MIR also contains a legacy `extern_call` instruction represented only by destination register, symbol name and argument registers. That representation does not yet carry a verified foreign signature, ABI profile, ownership, effects, failure mapping or capability contract. It must not be mistaken for the typed `ForeignInterface` model proposed here.

These are useful foundations, not a complete Heaven-native FFI implementation. In particular, the WebAssembly host ABI document records unresolved fallback/no-op risks and future ownership/capability/cancellation milestones. The general FFI descriptor, safe ownership model, full C layout mapping, callback lifetime system, dynamic loader, and bidirectional header importer remain work items.

## 15. Non-goals and design constraints

- Do not make every foreign runtime emulate Heaven's semantics.
- Do not make the generic Core depend on C, JVM, BEAM, WASM or a specific operating system.
- Do not treat identical function signatures as semantic equivalence.
- Do not infer purity, ownership, thread safety or cancellation from absence of metadata.
- Do not promise zero-copy where the provider may copy, pin or retain buffers.
- Do not allow exceptions or panics to cross an ABI boundary by default.
- Do not let a foreign call bypass Heaven's capability and resource-budget model.
- Do not present an external implementation as Heaven-native merely because Heaven invokes it.

The intended architecture is a small stable semantic FFI core, plus versioned target/provider adapters. This keeps the common path fast while making exceptional boundaries explicit, inspectable and auditable.
