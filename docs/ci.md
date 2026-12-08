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
self-hosted workflows skip their jobs before runner assignment for
`pull_request` and `pull_request_target` events.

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

Set `siblings` to the space-separated repository names required by
`local_path_override` entries in the workspace under test. The
[checkout action](../actions/checkout-siblings/action.yml) clones each sibling's
`main` branch beside the caller at `$GITHUB_WORKSPACE/<owner>/<repo>`. For a
workspace whose external dependencies all use public `archive_override` pins,
omit `siblings`. Bazel fetches those pinned archives directly.

## Runner requirements

Provide Bash, Git, curl, coreutils, Bazel, Nix, and any repository-specific
build prerequisites. Integration runners also need Docker and the tools used
by the integration script. Use the caller's Bazel pin. For Lean 4.35.0,
configure the caller's `lean.nix_toolchain` in `MODULE.bazel` with
`nix_file = "@rules_lean//nix:toolchain.nix"` and the `nix_file_deps`
listed in the [rules_lean setup guide](https://github.com/pb64-lean/rules_lean#setup).

Both self-hosted workflows require at least 20 GiB of available disk space.
Bazel tests use `--jobs=24 --local_resources=memory=40960`. The Bazel workflow
enables the HTTP cache at `127.0.0.1:9092` when its status probe succeeds.

Integration scripts should clean up their resources on exit. The workflow also
cleans up `pg-lean-live-*` containers and containers, volumes, and networks for
the `lean-acme-widgets` Compose project after each run.

## Reports and troubleshooting

Failed build and integration jobs upload Bazel test logs as
`bazel-testlogs-<run_id>-<run_attempt>` and
`integration-testlogs-<run_id>-<run_attempt>`, respectively. GitHub retains them
for seven days. Start with the failed step and its test logs. For resource
failures, check disk space, memory, and the repository's build prerequisites.

- For a missing run after unarchiving, use `gh workflow list --all` to check
  workflow state. Re-enable the workflow if GitHub disabled it for inactivity.
- If a run exists with zero jobs, inspect its check suite and the run's
  `referenced_workflows` before diagnosing runner assignment.
- If jobs are queued without a runner, check that an online runner has every
  requested label and that its organization runner group grants the caller
  repository access, including access for public repositories.

The assurance scan fails on detected `sorry` tokens in Lean sources. It also
lists theorem declarations, axioms, unsafe declarations, FFI bindings, partial
definitions, C/C++ files, vendored trees, and toolchain and dependency pins.
The scan uses `jq` to read JSON pins. For each `nix/sources.json` in the
scanned tree, it lists the nixpkgs revision and the Lean version and revision.
The default source exclusions are `third_party`, `bazel-*`, `.lake`, and `.git`;
callers can supply additional patterns with `extra_excludes`.
The report appears in the job summary and in the `assurance-report` artifact,
retained for 30 days. Review reported source matches in context.

[meta-lint](../.github/workflows/meta-lint.yml) checks this repository's shell
scripts and workflow YAML with ShellCheck, actionlint, and yamllint on pushes
to `main` and pull requests.
