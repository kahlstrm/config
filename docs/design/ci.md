# CI

GitHub Actions workflows in `.github/workflows/`.

## Decisions

- **Jobs that build use `cachix/install-nix-action`.** Its Nix daemon builds in the sandbox, as deployed NixOS hosts do, so a package that CI builds and that needs the network or an undeclared host file fails there rather than at deployment. Packages restored from a cache are not rebuilt. `nixbuild/nix-quick-install-action` starts a few seconds faster, but its single-user Nix builds without the sandbox on GitHub's runners and does not fail. Only jobs that evaluate without building, such as Flake check, may use it.
