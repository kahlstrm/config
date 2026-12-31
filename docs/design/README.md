# Design docs

One living document per scope, stating the decisions that apply **now** and why. When a decision changes, edit the doc in place—Git history keeps what it used to say. Do not add dated or numbered ADRs.

## Boundaries

- **`docs/design/<scope>.md`** — what is decided and why, including operational rules an agent might otherwise "fix" back to a default (such as NetBird DNS handling).
- **Layer `README.md` and `docs/*.md`** — how to run, bootstrap, and operate. Do not tuck decisions into `README.md` files.
- **Code comments** — tiny local implementation details.

## Shape of a doc

1. **Title and short summary:** what the scope covers.
2. **`## Decisions`:** one bullet per decision with a **bold topic**, the decision, and why.

Start a new scope doc only when a decision fits none of the existing ones. Update the relevant scope doc (and [glossary.md](glossary.md) when introducing or renaming a term) in the same change that alters how a scope works.

## Scopes

| Doc | Covers |
| --- | --- |
| [agents.md](agents.md) | Agent VMs, declarative agent state, shipping guardrails and runner retirement |
| [ci.md](ci.md) | GitHub Actions: how jobs install Nix |
| [desktop.md](desktop.md) | Hyprland, Noctalia, and macOS Spaceman desktop stack and config ownership |
| [frame-work.md](frame-work.md) | Nix store space and Bluetooth power management on the Framework laptop |
| [home-assistant.md](home-assistant.md) | Dedicated NixOS Home Assistant and UniFi modules, TLS/firewall isolation, backup boundaries, and OLED daemon |
| [kubernetes.md](kubernetes.md) | `klusse` cluster: Pi 5 boot and networking, Cilium CNI, NetworkPolicies, pod log collection, and RustFS |
| [networking.md](networking.md) | MikroTik RouterOS certificates, firewall/bootstrap conventions, and PoE recovery |
| [neovim.md](neovim.md) | Nix-managed Neovim 0.13 layout, three-tier LSP scope, and PATH/save-order rules |
| [nix-evaluation.md](nix-evaluation.md) | Flake evaluation hygiene, nixpkgs deduplication, option manuals, and `Makefile` switch targets |
| [pannu.md](pannu.md) | Docker image retention and the T3 host on Pannu |
| [secrets.md](secrets.md) | Private SOPS repository, Flux and Terraform secret handling, and Secret Manager retirement |
| [vpn.md](vpn.md) | Two-layer VPN: RouterOS WireGuard site-to-site/break-glass and self-hosted NetBird (including DNS) |
| [glossary.md](glossary.md) | Repo terms for hosts, networks, and agent infrastructure |
