# Heaven-native logging

**Status: first implementation slice; experimental.** This module is written in Heaven and is intended for Heaven applications. It is not a wrapper around Zig's `std.log`.

## Current implementation

Source: `lib/std/log.hvn`.

- Levels: `Trace`, `Debug`, `Info`, `Warn`, `Error`, `Fatal`.
- Named immutable logger values and hierarchical child targets.
- Per-logger threshold filtering.
- Deterministic text formatter.
- Console emission through the existing Heaven `Print` effect in `core/io.hvn`.
- Heaven tests cover filtering and formatting.

Default threshold is `Info`. A child logger inherits its parent's threshold. The current record format is `[LEVEL] target: message`.

## Explicit limitations

This is a deliberately small first slice, not yet the final observability contract:

- No structured field map or typed event payload yet.
- No timestamps, trace/span IDs, actor/task context propagation or causal links yet.
- No file, browser, network or remote sinks yet.
- No asynchronous queue, batching, rotation, sampling or backpressure yet.
- No claim of zero-cost disabled logging; overhead must be benchmarked.
- Redaction and bounded structured payloads must be implemented before accepting untrusted or secret-bearing fields.

Do not infer that a sink exists merely because a destination is named in a future design. Each sink requires an explicit capability, limits, failure semantics and tests.

## API

```heaven
import "lib/std/log.hvn" as Log

app = Log.logger_named "my.application"
network = Log.logger_child app "network"

Log.log_info app "started"
Log.log_warn network "retrying"
Log.log_error network "connection failed"
```

Configure a threshold immutably:

```heaven
quiet_network = Log.logger_with_level network Log.Warn
Log.log_debug quiet_network "filtered"
Log.log_error quiet_network "visible"
```

## Design constraints

1. Logger values are immutable; avoid process-global mutable configuration.
2. Logging must not silently acquire filesystem or network access.
3. Console output is an explicit effect, not a pure operation.
4. Future structured fields must have bounded size and safe defaults.
5. Log events, distributed traces and profiler samples remain distinct data types, with shared correlation identifiers where available.
6. Runtime and Studio integrations consume the Heaven-level contract; they must not invent a parallel user-facing logger API.

## Gradual self-hosting plan

Use this module to dogfood Heaven-written tooling incrementally:

1. Logger API and formatter.
2. Diagnostic formatting and test summaries in Heaven.
3. Benchmark and profiler report formatting in Heaven.
4. Trace inspection and developer-workflow helpers in Heaven.
5. Replace host-side responsibilities only when capability coverage, parity tests, reproducibility and FAST/GREEN measurements justify it.

The Zig bootstrap/runtime boundary remains until each replacement is proven.