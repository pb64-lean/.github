# CI

Repositories call shared workflows for builds, integration tests, and source scans.

## Workflows

| Workflow | Purpose | Default runner labels | Timeout |
| --- | --- | --- | --- |
| [bazel-ci](../.github/workflows/bazel-ci.yml) | Run Bazel tests | `self-hosted`, `nixos`, `lean-hermetic` | 240 minutes |
| [integration](../.github/workflows/integration.yml) | Run an integration script | `self-hosted`, `nixos`, `lean-integration` | 90 minutes |
| [assurance](../.github/workflows/assurance.yml) | Scan Lean sources and report dependency pins | `ubuntu-latest` | 10 minutes |

The self-hosted jobs accept only `push`, `schedule`, and `workflow_dispatch`.
GitHub skips all other events, including `pull_request` and
`pull_request_target`, before runner assignment. Callers must restrict pushes
to trusted refs such as `main` and dispatch only trusted code. Use
GitHub-hosted runners for pull request checks.

## Calling a workflow

For example, a repository can run tests on pushes to `main` and manual dispatches.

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

The example follows `main`. Replace `@main` with `@<full commit SHA>` to pin
the reusable workflow. Assurance checks out its scanner at the
[commit defining the reusable job](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#example-usage-of-job-context-workflow-identity)
(`job.workflow_sha`). The checkout fails if GitHub omits that SHA. Bazel and
integration pin the sibling checkout action separately by full commit SHA.
Update both references when adopting changes to that action.

For Bazel jobs, `targets` defaults to `//...`. Use `extra_args` for additional
test flags and `post_bazel` for a subsequent Bazel command, starting with its
subcommand. These inputs are whitespace-separated argument lists. Wildcards
and quotes pass through literally. Arguments cannot contain whitespace.

Integration jobs require a `run` input containing shell commands. The workflow
executes them in the repository checkout with `bash -euo pipefail`.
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

### Integration cleanup

Integration scripts should clean up their own resources on exit. The workflow
leaves Docker resources alone by default. To run a fallback cleanup step after
success or failure, set either input under `with`.

- For standalone Docker commands, set `cleanup_labeled: true`. Pass
  `--label "$PB64_DOCKER_CLEANUP_LABEL"` to each `docker run`,
  `docker volume create`, and `docker network create` that needs cleanup.
- For Compose or mixed jobs, set `cleanup_compose: true`. This also exports
  `PB64_DOCKER_CLEANUP_LABEL` for standalone commands and sets a unique
  [`COMPOSE_PROJECT_NAME`](https://docs.docker.com/compose/how-tos/project-name/).
  Let Compose use that name without overriding it in the script or with `-p`.

Each invocation, including each matrix job, gets a unique
`pb64.ci.invocation=<value>` label. Cleanup removes only containers, volumes,
and networks with that exact label or, when Compose cleanup is enabled,
an exact `com.docker.compose.project` match for the assigned project.
Scripts remain responsible for unlabeled resources, including anonymous
volumes. The fallback runs even if the integration script crashes, provided
the runner can still execute the cleanup step. Both options require Linux's
`/proc/sys/kernel/random/uuid` and `xargs -r` on the runner.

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

Run `scripts/assurance-scan.sh <tree>` locally with Python 3.8 or later.
The scanner skips line comments, nested block comments, and literal text.
It checks expressions in interpolated strings, including `s!` and the
`dbg_trace` term. The surrounding Lean tokens help distinguish the `admit`
tactic from identifiers named `admit`. The scanner exits with status 1 for
`sorry`, the `admit` tactic, or direct uses of `sorryAx`, and status 2 for
scan errors such as unreadable files.

The report lists theorems, lemmas, axioms, unsafe declarations, FFI bindings,
partial definitions, C/C++ files, vendored trees, and dependency pins. For
each `nix/sources.json`, it lists the nixpkgs revision and the Lean version
and revision. The default source exclusions are `third_party`, `bazel-*`,
`.lake`, and `.git`. Supply additional directory patterns with `extra_excludes`.
The report appears in the job summary and in the `assurance-report` artifact,
retained for 30 days. Review reported source matches in context.

[meta-lint](../.github/workflows/meta-lint.yml) checks this repository's shell
scripts and workflow YAML with ShellCheck, actionlint, and yamllint on pushes
to `main` and pull requests. It also runs the scanner regression tests in
[`scripts/test-assurance-scan.sh`](../scripts/test-assurance-scan.sh).
