# Nix evaluation and switching

Flake evaluation performance, nixpkgs instantiation hygiene, offline documentation defaults, and `Makefile` switch targets across `mkSystem` hosts.

## Decisions

- **Instantiate one `nixpkgs` per channel per host.** `lib/resolve-inputs.nix` derives `isDarwin`/`isLinux` via `lib.systems.elaborate` and inherits `nixpkgs.lib` directly without importing `nixpkgs`. `lib/mksystem.nix` provides `pkgs-stable` and `pkgs-unstable` via `_module.args` (and `home-manager.extraSpecialArgs`), aliasing the host's `pkgs` when the channel matches `stable` and only importing the opposite channel lazily when a module forces it.
- **Consume flake input packages through overlays on host `pkgs`, not `inputs.<name>.packages`.** Referencing `inputs.<name>.packages.${system}.<pkg>` inside `modules/` evaluates the input's own `nixpkgs` instance (and can even pull `nixpkgs-unstable-nixos` on Darwin hosts, as `agenix` did). Apply overlays such as `inputs.agenix.overlays.default` in `flake.nix` `inputOverlays` and reference packages from `pkgs`.
- **Disable NixOS and Home Manager option manuals, `doc`, and `info`, while keeping package `man` pages.** `modules/nixos/default.nix` sets `documentation.{nixos,doc,info}.enable = lib.mkDefault false` and `modules/home-manager/default.nix` sets `manual.manpages.enable = false`. Option-manual generation accounts for ~17% of host evaluation thunks and ~16 s of rebuild time on option or `nixpkgs` bumps; keeping `documentation.man.enable = true` preserves normal package `man` pages at negligible eval cost.
- **Keep `Makefile` switching unified under `nh` and avoid unsupported Darwin actions.** `make test` uses `nh os test -e run0` on NixOS and errors on Darwin (`darwin-rebuild` has no `test` subcommand). The Darwin fallback without `nh` runs `darwin-rebuild switch --sudo --flake ".#${NIXNAME}"` directly when `darwin-rebuild` is on `PATH`.
- **Enforce eval hygiene in `tests/system-configs.nix`.** Option assertions and static checks over `lib/`, `modules/`, and `Makefile` guard these rules in CI without brittle thunk-count thresholds that would break on `flake.lock` updates.
