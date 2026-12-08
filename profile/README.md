# pb64-lean

Lean 4 libraries and build tools for networked services: HTTP, gRPC, WebSockets,
TLS, PostgreSQL, validation, observability, and application lifecycle management.

- [Library catalog](https://github.com/pb64-lean/.github/blob/main/docs/library-components.md)
- [lean-acme-widgets](https://github.com/pb64-lean/lean-acme-widgets): an example
  service with gRPC, validated requests, authorization, PostgreSQL, and TLS.
- [rules_lean](https://github.com/pb64-lean/rules_lean): Bazel build rules,
  toolchain configuration, native linking, tests, and language-server support.
- [CI guide](https://github.com/pb64-lean/.github/blob/main/docs/ci.md)

## Development

Follow each repository's README for prerequisites and dependency setup, then
build and test from its root:

```sh
bazel build //...
bazel test //...
```

Use the Bazel version specified by the repository. For Lean 4.35.0 builds,
configure the shared `@rules_lean//nix:toolchain.nix` toolchain and dependencies
in `MODULE.bazel`. The repository README covers editor setup and integration tests.

## Verification

The libraries include executable tests, interoperability tests, and Lean
theorems. Repository documentation describes the properties checked, supported
protocol features, and native dependencies. Shared CI provides source-level
assurance reports; `rules_lean` supplies compiled-module audits for theorem,
axiom, and FFI inventories.
