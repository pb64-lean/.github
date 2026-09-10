# Service application libraries

The suite provides composable Lean 4 libraries with explicit resource ownership,
bounded operation policies, and optional integrations. Applications retain
authorization, business transactions, scheduling, and deployment configuration.

## Components and contracts

| Component | Responsibilities | Important boundary |
| --- | --- | --- |
| `lentil` | Compile-time dependency injection; scoped acquisition, rollback, quiesce/drain/release, task ownership, signals, and readiness | A failed drain retains resources and reports failure; close joins owned tasks |
| `otel-lean` | Immutable W3C context, logs, tracing/sampling, bounded-cardinality metrics, Prometheus and OTLP exports | Instrumentation stays independent of exporters; ambiguous delivery can duplicate observations |
| `http-lean` | Bounded HTTP/HTTPS clients, managed connection reuse, deadlines, explicit redirects, typed routing, JSON boundaries, middleware, and TLS server adapters | No automatic retries; native cancellation is cooperative and unfinished work remains owned |
| `auth-lean` | JWT/JWS verification, issuer/audience/algorithm policy, bounded JWKS refresh, and HTTP/gRPC authentication adapters | Applications own issuer/subject mapping and authorization; errors redact credential material |
| `resilience-lean` | Bounded admission/waiting, rate limits, shared deadlines, retry budgets, and optional HTTP/gRPC/OTel adapters | Replay requires explicit policy; unknown outcomes remain unknown; native work is retained until settled |
| `outbox-lean` | PostgreSQL-backed request idempotency, atomic business changes/results/event intents, fenced claims, and HTTP/Temporal delivery | External delivery is at-least-once; an ambiguous COMMIT never triggers automatic business-callback replay |
| `process-lean` | Process launching, retained identity, registration-before-release, output draining, termination, and joined cleanup | Linux process ownership and containment are not a security sandbox |
| `tls13-lean` | TLS 1.3 engines, X.509 purpose checks, client certificates/mTLS, and coherent certificate/key rotation snapshots | Algorithm support and native cryptographic trust boundaries are explicit; no security-certification claim |
| `blob-lean` | Bounded S3-compatible get/put/head, SigV4, stable object identities, integrity checks, and Temporal external storage | No multipart uploads or general cloud SDK; redirect and retry policy remain explicit |

Transport writers in `http2-lean` and `grpc-lean` separately bound queued and
in-flight bytes/items and settle acknowledgements on failure. Application
admission limits do not substitute for transport memory bounds.

`pg-lean` supplies the PostgreSQL client and redacted TLS diagnostics.
`lean-logger` and `temporal-sdk-lean` provide optional observability integrations;
workflow replay suppresses external observations. Optional adapters have their
own module roots so core libraries do not acquire unrelated transport/exporter
dependencies.

## Verification

Each library uses Bazel as its authoritative build and test path. Applicable
Lake targets check the editor and developer build. Standalone downstream tests
exercise public targets and dependency boundaries. Exact assurance targets
check the declared theorem and trust inventories; they do not prove an entire
network protocol, native runtime, or deployment secure.

Focused test coverage includes:

- Lifecycle ordering, failed-drain retention, concurrent close, and real process
  signals; process identity, registration, output draining, and termination.
- HTTP framing faults, maximum-size HTTP/TLS bodies, connection reuse,
  credential stripping, deadlines, and native HTTPS/mTLS interoperability.
- JWT signature vectors, JWKS refresh/rotation storms, redacted authentication
  failures, and authenticated HTTPS key retrieval.
- Admission/cancellation races, replay and retry budgets, real HTTP/gRPC
  attempts, and stalled native writers with queued acknowledgements.
- Disposable PostgreSQL 17/18 transactions, COMMIT-acknowledgement loss,
  same-key replay, expired-lease fencing, and joined outbox delivery tasks.
- Independent Python/OpenSSL SigV4 verification, HTTPS storage operations,
  corrupt object rejection, stable versions, and Temporal payload roundtrips.
- Authenticated TLS exports of all three OTLP signals, deterministic codecs,
  bounded aggregation, and shutdown/failure ownership.

The outbox's Temporal integration fixture uses a typed SDK wire invoker and a
real disposable PostgreSQL database, not a live Temporal deployment. External
identity and storage tests use local generated credentials and deterministic
fixtures, not operational secrets. Passing tests is not production or security
qualification, and local test results are not remote CI status.

## Dependency graphs

A repository's committed module and extension lockfiles describe its selected
dependency graph. Current-source workspace validation uses the documented
`--override_module` flags or separate optional-integration roots. Some workload
TLS integrations require co-developed sibling APIs; use the commands in each
library's README until compatible immutable archives are available.

Strict extension digests can differ between a release graph and a graph with
local overrides even when registry versions match. Preserve release lockfiles;
validate workspace graphs in their own root or restore any temporary lock
refresh afterward. Archive-only release validation requires compatible,
checksummed published dependencies and is distinct from local integration
validation.
