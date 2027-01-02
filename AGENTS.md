# AGENTS.md

This file provides guidance to coding agents working in this repository.

## Shipping

Keep changes local until the user asks to ship, push, or land them (for example
`"ship it"`). When shipping, push all changes directly to `main` and prove they
work — no pull requests unless the user asks for one.

1. **Prove before pushing:** Verify locally with `prove-it` (direct evidence
   from builds, tests, VM/lab checks, or live runs, plus its risk-gated
   counter-review; use `3-way` for high-risk or complex changes when stronger
   cross-family verification is warranted). Do not push on a `Not yet` verdict.
2. **Push to `main`:** Rebase onto `origin/main` and push directly to `main`
   (never force-push `main`).
3. **Prove after pushing:** Watch all matching `push` workflows in
   `.github/workflows/` until green (one background `gh run watch`, never
   polling loops), and verify the live or deployed result where reachable. For
   changes that require a maintainer apply or remote deploy (`make deploy-*`,
   `terraform apply`, admin `talosctl`), report the exact apply and verification
   steps in the requesting thread.

If GitHub Actions cannot run at all (outage or billing block), run the matching
workflow steps from `.github/workflows/` locally instead, fix any failure, and
report what ran. If the user asks for a PR, writing and updating its title and
description is included without separate text approval (overriding the global
PR text approval rule).

## Public and private documentation

This repository is public. Keep external detail to what the configuration
needs; everything else goes to private notes that a maintainer keeps.

- **Public:** generic procedures, architecture, configuration settings,
  infrastructure as code with only the identifiers it needs, and upstream
  references.
- **Private:** secrets and their paths; hardware identifiers (MACs, serials,
  PCI addresses, firmware versions); security posture and its gaps; security
  reviews and incident write-ups; private repositories' internals; and exact
  operational commands against internal addresses. Runbooks use placeholders
  such as `NODE_IP`.
- **Commit messages (and any PRs):** one or two lines on what changes. No IP
  addresses, design rationale or rollout commands; send rollout steps to the
  requesting thread instead. In-file comments about private systems are one
  short pointer line.

## Repository Overview

Multi-machine NixOS/Darwin flake configuration (`flake.nix`, `machines/`, `modules/`, `lib/`, `config/`), built via `lib/mksystem.nix` and `lib/resolve-inputs.nix`.

**Critical requirement**: The repository must be cloned to `~/config` for `nh` and out-of-store symlinks (such as Spaceman on macOS) to work properly.

## Design docs and glossary

Architectural and operational decisions live as living scope docs in
[`docs/design/`](docs/design/README.md) (with shared repo terms in
[`docs/design/glossary.md`](docs/design/glossary.md)). Before changing how a
scope works, read its doc. When a change alters a decision—including an
operational rule an agent might otherwise revert—update the scope doc in place
(and `glossary.md` if terms change) in the same change. Do not add dated or
numbered ADRs, and do not tuck decisions into `README.md` files.

## Infrastructure

Network, cloud, and Kubernetes configuration lives in `infra/`, with its own
flake and lockfile. Follow [infra/AGENTS.md](infra/AGENTS.md) for infrastructure
work. Run infrastructure commands from `~/config/infra`; machine commands run
from `~/config`. GitHub Actions workflows for both areas live at the root in
`.github/workflows/`.

## Development Commands

- `make switch` / `make build` / `make test` / `make repl` — local build/switch/test/REPL (auto-detects platform, uses `nh` when available; pass `NIXNAME=<host>` to target another host).
- `make fmt` — format Nix files with `nixfmt`.
- `make bootloader` — reinstall bootloader (NixOS only).
- `make diff-pannu`, `make diff-zima`, `make diff-poenttoe` — inspect `dix` derivation diffs against `BASE` (default `HEAD~1`) ahead of deploy.
- `make deploy-pannu`, `make deploy-zima`, `make deploy-poenttoe` — maintainer deploys working tree to remote hosts (`make build-*` builds without switching; `make bootstrap-poenttoe` creates `kahlstrm` on a fresh VPS).

## Key Patterns

### Single Rolling Channel
All hosts follow rolling unstable (`nixpkgs-unstable-nixos` on Linux, `nixpkgs-unstable-darwin` on macOS). After updating `flake.lock`, run `make diff-poenttoe`, `make diff-zima`, or `make diff-pannu` (with optional `BASE=<ref>`) to inspect derivation diffs ahead of `make deploy-*`.

### Out-of-Store Symlinks
Mutable app configs that write back through their config file (such as Spaceman on macOS) use `config.lib.file.mkOutOfStoreSymlink`. Neovim and Hyprland are store-managed (`flakeRoot + /config/...`).

### Tools
Write programs that this repository packages and runs, such as services, deploy runners and helpers, in Go, not Python. Use the standard library only, build them with `buildGoModule` and `vendorHash = null`, and run their unit tests with `go test` in the build (`doCheck = true`). `modules/agent-github/package.nix` and `modules/agents/environment/deploy-runner.nix` are the pattern. NixOS VM test scripts stay Python, because the test driver requires it.

### VM Tests
Exercise production NixOS modules and IaC directly in VM tests instead of duplicating their configuration in test fixtures, and design modules so test nodes can import them cleanly (stubbing only secret inputs or external endpoints). After each state change in a NixOS test script (boot, service restart, reload), wait for the changed service to answer with one `wait_until_succeeds`, then assert with single-shot `succeed`/`fail`. Negative checks stay single-shot, and run after a positive readiness check so they cannot pass because the network is still down.
