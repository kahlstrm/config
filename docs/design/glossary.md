# Glossary

Shared terms used across `~/config` (NixOS/Darwin configurations, `infra/`, and agent docs). Keep this current when introducing or renaming a host, network, or infrastructure term.

## Hosts and sites

- **stationary:** The fixed home site (`10.1.1.0/24`), anchored by its MikroTik RB5009 router (`stationary-rb5009`), hosting `pannu`, `zima`, JetKVM, and home services.
- **kuberack:** The portable 10" minirack (`10.10.10.0/24`), anchored by its MikroTik RB5009 PoE router (`kuberack-rb5009`), hosting the `klusse` Kubernetes cluster. Connects to `stationary` over a wired transit link when docked or over WireGuard when undocked.
- **klusse:** The Talos Linux Kubernetes cluster inside `kuberack` (Raspberry Pi 5 control planes `c1`–`c3` and x86 workers `w1`, `w2`).
- **pannu:** Primary home NixOS server/PC at `stationary`. Runs the `pannu` Amp runner, local MicroVMs (`agents`), and game streaming.
- **zima:** Secondary home NixOS server (Zimaboard 2) at `stationary`. Runs media services (`nixarr`/Jellyfin), the `zima` Amp runner, and planned primary NetBird subnet routing.
- **poenttoe:** Public cloud NixOS VM (Hetzner). Hosts the Layer 1 WireGuard UDP relay and the Layer 2 self-hosted NetBird control plane (`netbird-server` behind Caddy).
- **frame-work:** Personal Linux laptop (Framework).

## Agent infrastructure

- **Amp runner (host runner):** An `amp-runner` service running on a specific host (`pannu`, `zima`, `klusse`) to handle LAN-bound or host-specific work (such as `host-deploy` or read-only `kubectl`).
- **Compute runner:** A disposable/temporary NixOS runner VM (`pannu-agents` on `pannu`, `klusse-w1` on `klusse`) that acts like an orb with root inside the VM and a strict network boundary outside it.
- **Orb:** A disposable container environment for repository work with internet-only access—either Amp-hosted or self-hosted as a Docker container inside the `klusse-w1` compute runner VM (`klusse-w1` personal provider and `klusse-w1-workspace` workspace provider).
- **Agents VM:** The persistent MicroVM on `pannu` (`machines/agents.nix`) running T3 Code and the `pannu-agents` compute runner.
- **Ops VM:** The legacy approval-capped root-infrastructure VM on `pannu`, being retired in favor of maintainer-run applies from merged `main`.
- **`host-deploy`:** The polkit-gated deploy helper (`deploy`, `status`, `log`) that lets a host's Amp runner apply merged `main` to its own NixOS configuration.

## Networking and VPN

- **Layer 1 VPN (RouterOS WireGuard):** Infrastructure-level site-to-site fallback (`stationary` ↔ `kuberack`, direct then relayed via `poenttoe`) plus a single static break-glass admin peer on `stationary`.
- **Layer 2 VPN (NetBird):** Self-hosted WireGuard mesh on `poenttoe` for daily admin access (`group:admin`) and external media/game users (`group:media`), with declarative Terraform management planned in `infra/netbird/`.
- **Transit link:** The wired point-to-point link (`10.254.254.0/30`) between `stationary` and `kuberack` when docked (route distance 1).
