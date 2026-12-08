# Service libraries

Lean 4 libraries for network protocols, persistence, and service runtime support.

## Networking and authentication

| Library | Purpose |
| --- | --- |
| [http2-lean](https://github.com/pb64-lean/http2-lean) | HTTP/2 framing, HPACK, flow control, and managed client and server connections. |
| [grpc-lean](https://github.com/pb64-lean/grpc-lean) | Protocol Buffers generation, unary and streaming RPCs, deadlines, health checks, and reflection. |
| [ws-lean](https://github.com/pb64-lean/ws-lean) | WebSocket framing, compression, and connections over HTTP/1.1 and HTTP/2. |
| [tls13-lean](https://github.com/pb64-lean/tls13-lean) | TLS 1.3 client and server engines, X.509 validation, mutual TLS, and certificate rotation. |

## Data

| Library | Purpose |
| --- | --- |
| [pg-lean](https://github.com/pb64-lean/pg-lean) | PostgreSQL connections, pooling, prepared queries, COPY, pipelining, and notifications. |
| [lean-pgx](https://github.com/pb64-lean/lean-pgx) | Typed query and validation code generated from PostgreSQL DDL and SQL, with schema and query checks at runtime. |
| [protovalidate-lean](https://github.com/pb64-lean/protovalidate-lean) | Lean subtypes, validators, and proofs generated from supported protobuf CEL annotations. |

## Runtime and observability

| Library | Purpose |
| --- | --- |
| [lentil](https://github.com/pb64-lean/lentil) | Compile-time dependency injection, environment configuration, and managed resource and task lifecycles. |
| [lean-logger](https://github.com/pb64-lean/lean-logger) | Structured application logging with configurable sinks and context. |
| [otel-lean](https://github.com/pb64-lean/otel-lean) | W3C context propagation, logs, traces, metrics, and Prometheus and OTLP exports. |

## Composition

Applications configure authorization, credentials, resource limits, and delivery
schedules. Authentication adapters pass verified identities to application
authorization policies. Retries after uncertain outcomes require an explicit
replay policy.

Managed resources retain their tasks through completion and expose shutdown
results. Lentil coordinates acquisition, draining, and release. Transport queues
and application admission controls have separate configurable limits.

Optional adapters use explicit build targets or separate integration roots.
Each library's README lists its public targets, dependency pins, sibling
overrides, and integration-test commands. Configure dependency overrides in the
consuming root's `MODULE.bazel` and keep its lockfiles consistent with that graph.
Register the shared Lean 4.35.0 toolchain from `@rules_lean//nix:toolchain.nix`
in the same module and use `leanprover/lean4:v4.35.0` in `lean-toolchain`.
Use pinned public archives for independent checkouts and local path overrides
when developing against sibling source trees.

[lean-acme-widgets](https://github.com/pb64-lean/lean-acme-widgets) demonstrates
service composition with gRPC, validation, PostgreSQL, TLS, and Lentil.
