# CI

Repositories call shared workflows for builds, integration tests, and source scans.

## Workflows

| Workflow | Purpose | Default runner labels | Timeout |
| --- | --- | --- | --- |
| [bazel-ci](../.github/workflows/bazel-ci.yml) | Run Bazel tests | `self-hosted`, `nixos`, `lean-hermetic` | 240 minutes |
| [integration](../.github/workflows/integration.yml) | Run an integration script | `self-hosted`, `nixos`, `lean-integration` | 90 minutes |
| [assurance](../.github/workflows/assurance.yml) | Scan Lean sources and report dependency pins | `ubuntu-latest` | 10 minutes |

Run self-hosted workflows only for trusted pushes to `main`, schedules, and
manual dispatches. Use GitHub-hosted runners for pull request checks. Both
self-hosted workflows reject `pull_request` and `pull_request_target` events.

## Calling a workflow

Add a repository workflow such as:

```yaml
name: ci

on:
  push:
    branches: [main]
  workflow_dispatch:

jobs:
  test:
    uses: pb64-lean/.github/.github/workflows/bazel-ci.yml@main
    with:
      targets: "//..."
```

For Bazel jobs, `targets` defaults to `//...`. Use `extra_args` for additional
test flags and `post_bazel` for a subsequent Bazel command, starting with its
subcommand. Integration jobs require a `run` input containing shell commands;
the workflow executes them in the repository checkout with `bash -euo pipefail`.
Both workflows accept `runner_labels` as a JSON array and `timeout_minutes`.

Set `siblings` to the space-separated repository names required by local path
overrides. The [checkout action](../actions/checkout-siblings/action.yml) clones
each sibling's `main` branch beside the caller at
`$GITHUB_WORKSPACE/<owner>/<repo>`.

## Runner requirements

Provide Bash, Git, curl, coreutils, Bazel, and the repository's build
prerequisites. Integration runners also need Docker and the tools used by the
integration script. Configure build and toolchain versions from each
repository's pins.

Both self-hosted workflows require at least 20 GiB of available disk space.
Bazel tests use `--jobs=24 --local_resources=memory=40960`. The Bazel workflow
enables the HTTP cache at `127.0.0.1:9092` when its status probe succeeds.

Integration scripts should clean up their resources on exit. The workflow also
cleans up `pg-lean-live-*` containers and containers, volumes, and networks for
the `lean-acme-widgets` Compose project after each run.

## Reports and troubleshooting

Failed build and integration jobs upload Bazel test logs as
`testlogs-<run_id>-<run_attempt>`, retained for seven days. Start with the failed
step and its test logs. For queued jobs, check runner availability and labels.
For resource failures, check disk space, memory, and the repository's build
prerequisites.

The assurance scan fails on detected `sorry` tokens in Lean sources. It also
lists theorem declarations, axioms, unsafe declarations, FFI bindings, partial
definitions, C/C++ files, vendored trees, and toolchain and dependency pins.
The default source exclusions are `third_party`, `bazel-*`, `.lake`, and `.git`;
callers can supply additional patterns with `extra_excludes`.
The report appears in the job summary and in the `assurance-report` artifact,
retained for 30 days. Review reported source matches in context.

[meta-lint](../.github/workflows/meta-lint.yml) checks this repository's shell
scripts and workflow YAML with ShellCheck, actionlint, and yamllint on pushes
to `main` and pull requests.
