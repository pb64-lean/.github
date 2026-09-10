# Service libraries

Lean 4 libraries for network protocols, persistence, and service runtime support.

## Networking and authentication

| Library | Purpose |
| --- | --- |
| `http-lean` | HTTP/1.1 and HTTPS clients, connection reuse, typed routing, JSON handling, and middleware. |
| [http2-lean](https://github.com/pb64-lean/http2-lean) | HTTP/2 framing, HPACK, flow control, and managed client and server connections. |
| [grpc-lean](https://github.com/pb64-lean/grpc-lean) | Protocol Buffers generation, unary and streaming RPCs, deadlines, health checks, and reflection. |
| [ws-lean](https://github.com/pb64-lean/ws-lean) | WebSocket framing, compression, and connections over HTTP/1.1 and HTTP/2. |
| [tls13-lean](https://github.com/pb64-lean/tls13-lean) | TLS 1.3 client and server engines, X.509 validation, mutual TLS, and certificate rotation. |
| `lean-auth` | JWT verification, issuer and audience policy, JWKS refresh, and HTTP/gRPC authentication adapters. |

## Data and workflows

| Library | Purpose |
| --- | --- |
| [pg-lean](https://github.com/pb64-lean/pg-lean) | PostgreSQL connections, pooling, prepared queries, COPY, pipelining, and notifications. |
| [lean-pgx](https://github.com/pb64-lean/lean-pgx) | Typed query and validation code generated from PostgreSQL DDL and SQL, with schema and query checks at runtime. |
| [protovalidate-lean](https://github.com/pb64-lean/protovalidate-lean) | Lean subtypes, validators, and proofs generated from supported protobuf CEL annotations. |
| `lean-outbox` | PostgreSQL request idempotency, transactional event recording, leased delivery claims, and HTTP/Temporal delivery. |
| `lean-blob` | S3-compatible object reads, writes, and metadata, with SigV4 signing, integrity checks, and Temporal payload storage. |
| [temporal-sdk-lean](https://github.com/pb64-lean/temporal-sdk-lean) | Temporal clients, workflows, activities, and workers. |

## Runtime and observability

| Library | Purpose |
| --- | --- |
| [lentil](https://github.com/pb64-lean/lentil) | Compile-time dependency injection, environment configuration, and managed resource and task lifecycles. |
| [otel-lean](https://github.com/pb64-lean/otel-lean) | W3C context propagation, logs, traces, metrics, and Prometheus and OTLP exports. |
| `lean-resilience` | Admission control, rate limits, cooperative deadlines, retry budgets, and HTTP/gRPC adapters. |
| `lean-process` | Linux child-process management, process identity, output draining, termination, and joined cleanup. |

## Composition

Applications configure authorization, credentials, resource limits, and delivery
schedules. Authentication adapters pass verified identities to application
authorization policies. Retries after uncertain outcomes require an explicit
replay policy.
Outbox delivery is at-least-once; consumers use stable event identifiers for
deduplication.

Managed resources retain their tasks through completion and expose shutdown
results. Lentil coordinates acquisition, draining, and release. Transport queues
and application admission controls have separate configurable limits.

Optional adapters use explicit build targets or separate integration roots.
Each library's README lists its public targets, dependency pins, sibling
overrides, and integration-test commands. Configure dependency overrides in the
consuming root's `MODULE.bazel` and keep its lockfiles consistent with that graph.

[lean-acme-widgets](https://github.com/pb64-lean/lean-acme-widgets) demonstrates
service composition with gRPC, validation, PostgreSQL, TLS, and Lentil.
