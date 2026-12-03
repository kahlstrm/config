# Consolidate VPN into RouterOS WireGuard and self-hosted NetBird

- Status: proposed
- Date: 2026-12-02

## Context

Remote and site-to-site connectivity is currently split across four overlapping
mechanisms:

1. **ZeroTier** (`infra/local-networking/modules/zerotier/`): site-to-site
   fallback between the `stationary` and `kuberack` RB5009 routers (plus
   `poenttoe`) when the wired transit link is absent. It depends on ZeroTier
   Central, caps out around ~50 Mbps on the RB5009, and requires manual identity
   provisioning on `poenttoe`.
2. **MikroTik Back-to-Home WireGuard**: ad-hoc personal admin access straight to
   `stationary`. Onboarding a device requires manual app export, file transfer,
   and manual client edits for split-tunneling and DNS, which causes config
   drift.
3. **Headscale** (`modules/headscale/`): self-hosted Tailscale coordination
   server on `poenttoe` providing Google OIDC access for external media/game
   users (`zima` HTTPS, `pannu` game ports). Headscale's DNS configuration is
   tailnet-wide rather than per-group, so serving router DNS (`10.1.1.1`) for
   internal `*.kalski.xyz` names to admin users collides with external media
   users who only have ACL access to `zima`'s tailnet IP. Client setup for a
   custom coordination server is also inconsistent across platforms, and
   Headscale lacks a first-party Terraform provider for network policies and
   routes.
4. **Ad-hoc client configs** (e.g., an unmanaged NetBird client on workstations).

The target requirements are:

- **Infrastructure & break-glass**: deterministic, CGNAT-proof site-to-site
  fallback between `stationary` and `kuberack`, plus an outage-proof remote
  recovery path to the routers and JetKVM that does not depend on `poenttoe`,
  `zima`, or `pannu`.
- **Daily admin access**: seamless "inside the LAN" experience across both
  `10.1.1.0/24` and `10.10.10.0/24` with router DNS (`10.1.1.1`) as the single
  source of truth, split-tunnel by default with optional full-tunnel, low
  latency/jitter for Moonlight game streaming to `pannu`, and trivial multi-device
  onboarding.
- **External users (media/games)**: simple Google OIDC onboarding across
  platforms, zero user/device caps, and strict isolation from the LAN and router
  DNS.
- **Declarative IaC**: networking topology, routes, DNS, and policies managed in
  Terraform under `infra/`, with secrets managed via the repository's `sops-nix`
  workflow.

## Decision

Collapse the four mechanisms into **two Terraform-managed layers**, retiring
ZeroTier, MikroTik Back-to-Home, and Headscale after prototype verification.

### Layer 1 — Site-to-site fallback and break-glass (RouterOS WireGuard)

Managed in `infra/local-networking/` Terraform and `machines/poenttoe.nix` (with
keys managed via the repository's `sops-nix` workflow):

- **Undocked site-to-site (`stationary` ↔ `kuberack`)**: replace ZeroTier with
  native RouterOS WireGuard in two tiers behind the wired transit link
  (distance 1):
  - **Direct WireGuard (distance 150)**: `kuberack` connects directly to
    `stationary`'s public WireGuard UDP port for full WAN throughput and minimal
    latency whenever `stationary` has a public IP. Because WireGuard interfaces
    remain operationally up when a peer stops answering, the distance-150
    routes use RouterOS `check-gateway=ping` against the peer's WireGuard
    tunnel IP so dead direct paths are withdrawn automatically instead of
    blackholing traffic.
  - **Zero-trust `poenttoe` UDP relay (distance 200)**: `stationary` maintains
    one outbound outer WireGuard tunnel to `poenttoe`. `poenttoe` forwards
    incoming UDP on its relay port via kernel **DNAT + SNAT/MASQUERADE** over
    that outer tunnel to `stationary`'s inner WireGuard port (so return packets
    route back through `poenttoe`'s conntrack state rather than `stationary`'s
    default WAN). `kuberack` terminates its inner WireGuard session directly
    against `stationary`'s public key, so `poenttoe` only ever sees WireGuard
    ciphertext and cannot read or forge LAN traffic. `stationary`'s firewall
    permits only UDP to the inner WireGuard port from the outer tunnel
    interface. The distance-200 relay routes keep `check-gateway=none` so they
    take over immediately whenever the distance-150 ping check fails.
- **Break-glass admin peer**: one static WireGuard peer configured directly on
  `stationary` in `infra/local-networking/` Terraform (credential stored in the
  operator's offline/password vault, never on disk or in chat). When
  `stationary` has a reachable public IP (the normal ISP setup), it provides
  direct access to routers and management hosts if `poenttoe`, `zima`, and
  `pannu` are simultaneously unavailable. If `stationary` is behind CGNAT *and*
  `poenttoe` is simultaneously down, recovery falls back to local physical access.

### Layer 2 — Daily admin and external users (self-hosted NetBird)

Managed via NixOS on `poenttoe` (`machines/poenttoe.nix`) and a new Terraform
layer (`infra/netbird/`) using the official `netbirdio/netbird` provider:

- **Control plane on `poenttoe`**: run NetBird's combined `netbird-server`
  (Management, Signal, Relay, STUN, SQLite) behind native NixOS **Caddy**
  (memory-safe Go, automatic Let's Encrypt TLS). Because the Dashboard UI is a
  separate `netbirdio/dashboard` container (which bundles its own web server),
  it is either omitted in favor of Terraform-only management or kept strictly
  behind Caddy on the private WireGuard/LAN interface—never exposed on the
  public internet.
  - **Public paths on `:443`**: `/oauth2/*` (OIDC browser login),
    `/management.ManagementService/*` (gRPC `h2c`),
    `/signalexchange.SignalExchange/*` (gRPC `h2c`), and `/relay*` (WebSocket
    NAT-traversal fallback), plus UDP `3478` (STUN).
  - **Private paths (`403` from public WAN)**: `/api/*` (REST Management API for
    Terraform), `/*` (optional Dashboard UI), and `/ws-proxy/*` are restricted
    in Caddy to the private WireGuard/LAN network.
  - Back up NetBird's SQLite state via `local.backup` on `poenttoe`.
- **HA subnet routing & exit nodes**: enroll `zima` and `pannu` as NixOS
  NetBird clients (`sops-nix` setup keys) and attach them as **individual
  routing peers with distinct metrics** (`zima` primary, `pannu` failover) for
  `10.1.1.0/24`, `10.10.10.0/24`, and an optional exit node (`0.0.0.0/0`),
  since NetBird peer groups share a single metric. Direct peer-to-peer kernel
  WireGuard to `pannu` also serves Moonlight game streaming with zero relay
  hop.
- **Optional Phase 2b — `kuberack` (`klusse`) subnet router**: deploy a
  lightweight NetBird routing pod in `infra/local-kubernetes/` (setup key via
  the cluster's SOPS/Flux workflow, masquerade enabled to avoid asymmetric
  routing on `kuberack`'s RB5009) advertising `10.10.10.0/24`. When `kuberack`
  is undocked, this provides direct P2P access to `10.10.10.0/24` without
  hairpinning through `stationary` and keeps `kuberack` reachable even if home
  WAN is down; when docked, it adds a third failover path if both `zima` and
  `pannu` are offline.
- **Groups, policies, and per-group DNS (in `infra/netbird/` Terraform)**:
  - **`group:media`**: Google OIDC, no user limits, ACLs restricted to
    `zima:443` and `pannu` game ports, with isolated DNS (never routed to
    `10.1.1.1`).
  - **`group:admin`**: Google OIDC with Passkey/FIDO2 MFA enforced, explicit
    OIDC user allow-listing, periodic login expiration, and client/OS posture
    checks (all supported in self-hosted Community Edition; NetBird's built-in
    peer approval requires a commercial Enterprise license and is not assumed).
    Receives `10.1.1.0/24`, `10.10.10.0/24`, optional exit node, and a
    per-group Nameserver Group pointing DNS to `10.1.1.1` (eliminating
    duplicate DNS records).

### Hardening and defense-in-depth

- **`poenttoe`**: restrict administrative SSH to the private WireGuard
  interface with key-only authentication, remove unneeded public services, and
  keep host-provider console recovery details in private maintainer notes.
- **LAN targets**: treat the VPN as one layer rather than the sole boundary;
  enforce HTTPS with valid certificates and strong authentication across
  internal routers, hosts, and cluster ingresses.

## Prototype and verification gates

Both layers are prototyped and verified side-by-side before retiring any
existing VPN component.

### Phase 1 — Layer 1 (local VM + CHR tests, then side-by-side deploy)

1. **NixOS multi-VM test (`tests/`)**:
   - Outer `stationary → poenttoe` WireGuard + `poenttoe` UDP DNAT relay +
     inner `kuberack` and break-glass WireGuard terminated on `stationary`.
   - Route failover from direct (distance 150) to relay (distance 200) and
     inner MTU verification under full TLS traffic.
   - Negative security checks: `poenttoe` cannot initiate connections into
     `stationary`'s LAN or management interfaces and cannot forge inner
     WireGuard packets; WAN probes see only silent/closed ports.
   - Caddy path restriction check: `/api/*` and `/` return `403` from WAN and
     succeed over the private WireGuard link.
   - OpenSSH check: password auth rejected; key-only SSH works over WireGuard.
2. **RouterOS CHR integration scenario (`infra/experiments/chr/`)**:
   - Apply the `infra/local-networking/` WireGuard Terraform resources against
     live RouterOS CHR VMs and verify wired (dist 1) → direct WG (dist 150) →
     relay WG (dist 200) failover and firewall drop rules.
3. **Live parallel check**:
   - Verify the break-glass peer reaches `10.1.1.1`, `10.10.10.1`, and JetKVM
     (`10.1.1.11`) without `poenttoe`, `zima`, or `pannu`.
   - Only after all Phase 1 gates pass: retire ZeroTier and MikroTik
     Back-to-Home.

### Phase 2 — Layer 2 (side-by-side NetBird prototype before retiring Headscale)

Deploy NetBird on a separate subdomain (`netbird.kalski.xyz` or a temporary
Hetzner test VM) alongside Headscale and verify:

1. **Surface & Terraform check**: `/api/*` and `/` return `403` from the public
   internet while `infra/netbird/` Terraform applies cleanly over the private
   WireGuard path.
2. **Auth & onboarding check**: Google OIDC + Passkey/MFA + login expiration
   succeed from public WAN on Linux (`frame-work`), macOS, and mobile without
   blocking `/oauth2/*`.
3. **Isolation & per-group DNS check**:
   - `group:admin` resolves `*.kalski.xyz` via `10.1.1.1` (zero manual DNS
     entries), reaches `10.1.1.0/24` and `10.10.10.0/24`, and switches cleanly
     between split-tunnel and full-tunnel exit node.
   - `group:media` reaches only `zima:443` and `pannu` game ports and cannot
     reach `10.1.1.1`, `10.1.1.0/24`, or `10.10.10.0/24`.
4. **HA failover check**: stop NetBird on `zima` and verify `group:admin` LAN
   routes automatically fail over to `pannu` within seconds, then fail back.
5. **Data-plane, Moonlight & relay check**:
   - On normal WiFi, `netbird status -d` establishes direct P2P kernel
     WireGuard (not relayed) to `zima` and `pannu`.
   - Measure latency, jitter, and throughput for Moonlight game streaming to
     `pannu` (both direct P2P and via `zima` subnet routing).
   - With outbound UDP blocked (simulating hostile WiFi), verify automatic
     fallback to `poenttoe:443` WebSocket relay and recovery back to P2P once
     UDP is restored.
6. **Backup & restore drill**: restore NetBird's SQLite state from
   `local.backup` and confirm `terraform plan` reports zero drift.
7. Only after all Phase 2 gates pass: migrate remaining users and retire
   Headscale.

## Consequences

### Positive

- Reduces four overlapping VPN systems to two purpose-built, declarative layers
  managed in Terraform (`infra/local-networking/` and `infra/netbird/`).
- Eliminates ZeroTier Central dependency, manual Back-to-Home `.conf` exports,
  and duplicate DNS entries.
- Gives external users clean cross-platform Google OIDC onboarding with no user
  limits, and gives admin devices direct P2P kernel WireGuard (ideal for
  Moonlight) with HA failover and `:443` relay fallback.
- Keeps `poenttoe` cryptographically untrusted on the Layer 1 site-to-site
  relay path and keeps NetBird's Dashboard and REST API off the public internet.

### Negative / Trade-offs

- Placing daily `group:admin` peer distribution on NetBird makes `poenttoe`'s
  control plane a high-trust component; this is mitigated by Passkey/MFA OIDC,
  login expiration, posture checks, `/api/*` and Dashboard WAN restriction,
  Caddy on `:443`, and LAN-level HTTPS/auth defense-in-depth.
- Running NetBird's combined server in OCI containers on `poenttoe` is a larger
  runtime and upgrade footprint than Headscale's single native NixOS binary.
- The single vault-stored break-glass WireGuard key is a non-expiring
  static credential and should be tested periodically to prevent bitrot.

## Alternatives considered

- **Headscale for both media and admin**: already deployed as a single NixOS
  binary with a strong CVE track record, but lacks per-group DNS (causing a
  direct collision between admin router DNS and media users on `kalski.xyz`),
  lacks a first-party Terraform provider, uses userspace `wireguard-go`, and
  has awkward custom-server setup on some client platforms.
- **Headscale (media) + Terraform RouterOS WireGuard (daily admin)**: smallest
  attack surface and keeps `poenttoe` completely out of the admin trust
  boundary, but keeps Headscale's platform/Terraform limitations for media and
  requires per-device key/QR management and lacks automatic `:443` relay on
  UDP-blocked WiFi for admin devices.
- **NetBird Cloud**: avoids self-hosting the control plane, but imposes a
  5-user free-tier limit and places a third-party SaaS in the admin trust
  boundary.
- **NetBird in RouterOS OCI containers on the RB5009s**: avoids subnet routing
  through `zima`/`pannu`, but adds flash wear, non-declarative container
  upgrades, and slower userspace WireGuard on the routers.
