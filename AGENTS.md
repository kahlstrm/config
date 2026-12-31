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

This is a multi-machine NixOS/Darwin configuration repository that manages system configurations across different platforms (macOS, NixOS, VMs). Based on Mitchell Hashimoto's nixos-config, it uses a modular flake-based architecture.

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

### Building and Switching
- `make switch` - Apply configuration changes (auto-detects platform and uses nh if available)
- `make build` - Build configuration without switching
- `make test` - Test configuration temporarily
- `make repl` - Load configuration in Nix REPL for debugging (requires nh)
- `NIXNAME=<config-name> make switch` - Use specific configuration by name

### Platform-specific Commands
- `nh darwin switch` - Switch on macOS (preferred method)
- `nh os switch` - Switch on NixOS (preferred method)
- `nh <darwin|os> repl` - Load configuration in Nix REPL for debugging
- `nh search` - Search nixpkgs

### Remote Deployment
A maintainer deploys `main` from their machine using the targets below. These targets deploy the working tree.
- `make deploy-pannu` - Deploy to pannu machine
- `make deploy-zima` - Deploy to zima machine
- `make deploy-poenttoe` - Deploy to poenttoe cloud VM
- `make bootstrap-poenttoe` - Bootstrap new poenttoe VM (creates user, copies SSH keys)
- `make build-pannu` - Build for pannu without deploying

### Other Operations
- `make fmt` - Format Nix files using nixfmt
- `make bootloader` - Install bootloader (NixOS only)

## Architecture

### Core System Builder (`lib/mksystem.nix`)
Central function that creates unified system configurations:
- Auto-detects platform (Darwin vs NixOS) via `lib/resolve-inputs.nix`
- Provides unified `specialArgs` to all modules
- Assembles module stack: nix-config → packages → OS modules → home-manager → machine config

**mkSystem parameters:**
```nix
mkSystem "machine-name" {
  system = "aarch64-darwin";  # or x86_64-linux, aarch64-linux
  user = "username";
  email = "user@example.com";
  gui = true;                 # Enable GUI packages (default: true)
  secureBoot = false;         # Enable lanzaboote (default: false)
  useOutOfStoreSymlink = true; # Live-edit mutable app configs like Spaceman (default: true)
  packages = {                # Package categories to include
    admin = true;             # System admin tools
    dev = true;               # Development tools
    cloud = true;             # Cloud SDKs, kubectl, helm
    databases = true;         # Database clients
  };
}
```

### Configuration Structure
- **flake.nix**: Entry point defining machine configurations
- **machines/**: Machine-specific configurations (one file per system)
- **modules/**: Reusable components organized by platform and function
- **lib/**: System building utilities and input resolution
- **config/**: Raw application configuration files (symlinked via home-manager)

### Module System
- **modules/shared.nix**: Cross-platform shared configuration
- **modules/packages.nix**: System packages with category-based conditionals (admin, dev, cloud, databases, gui)
- **modules/darwin/**: macOS-specific (Homebrew, system preferences, dock)
- **modules/nixos/**: NixOS-specific system configuration
- **modules/home-manager/**: User environment (dotfiles, shell, development tools)
- **modules/nix-config/**: Nix daemon settings (garbage collection, caches, distributed builds)
- **Standalone modules**: Feature modules like `gnome.nix`, `steam-machine.nix`, `headscale/` that machines can import

### Single Rolling Channel
All hosts follow rolling unstable (`nixpkgs-unstable-nixos` on Linux, `nixpkgs-unstable-darwin` on macOS). After updating `flake.lock`, run `make diff-poenttoe`, `make diff-zima`, or `make diff-pannu` (with optional `BASE=<ref>`) to inspect derivation diffs ahead of `make deploy-*`.

## Key Patterns

### Conditional Module Loading
Uses `lib.optionals` and `lib.optionalAttrs` for:
- Platform-specific modules (`isDarwin`, `isLinux`)
- Feature flags (`guiEnabled`, steam machine)
- Architecture-specific packages

### Out-of-Store Symlinks
Mutable app configs that write back through their config file (such as Spaceman on macOS) use `useOutOfStoreSymlink`. Neovim is store-managed (`programs.neovim.plugins` + `flakeRoot + /config/nvim`).

### Tools
Write programs that this repository packages and runs, such as services, deploy runners and helpers, in Go, not Python. Use the standard library only, build them with `buildGoModule` and `vendorHash = null`, and run their unit tests with `go test` in the build (`doCheck = true`). `modules/agent-github/package.nix` and `modules/agents/environment/deploy-runner.nix` are the pattern. NixOS VM test scripts stay Python, because the test driver requires it.

### VM Tests
Exercise production NixOS modules and IaC directly in VM tests instead of duplicating their configuration in test fixtures, and design modules so test nodes can import them cleanly (stubbing only secret inputs or external endpoints). After each state change in a NixOS test script (boot, service restart, reload), wait for the changed service to answer with one `wait_until_succeeds`, then assert with single-shot `succeed`/`fail`. Negative checks stay single-shot, and run after a positive readiness check so they cannot pass because the network is still down.

### Machine Configuration Template
New machines need:
1. Entry in `flake.nix` outputs with `mkSystem "machine-name" { ... }`
2. File at `machines/machine-name.nix` 
3. For NixOS: hardware config at `machines/hardware/machine-name.nix`

### Special Arguments Available in All Modules
- `currentSystemUser`, `currentSystemEmail`: User details
- `isDarwin`, `isLinux`: Platform detection
- `guiEnabled`: GUI vs headless flag
- `flakeRoot`: Path for symlink creation
- `resolvedModules`: Pre-resolved external modules (`nixarr`, `jovian`, `mdatp`, `nixos-hardware`)
