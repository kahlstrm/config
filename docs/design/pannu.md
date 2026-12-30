# Pannu

Storage maintenance for Pannu's system Docker daemon, the T3 host, and Sunshine discovery.

## Decisions

- **Prune dangling images weekly.** The persistent `docker-image-prune` timer catches up after downtime. Docker measures the 30 days from image creation, so an older image can qualify as soon as it loses its tag and its last container reference. We use `docker image prune` to preserve tagged images, stopped containers, volumes and networks. NixOS's Docker auto-prune runs the broader `docker system prune`.
- **Give the T3 host its own disk space.** A second T3 environment runs beside [the agents VM](agents.md) and keeps its files in a disk image on the games disk. The image reserves its full size when it is created, so neither the environment nor games can use up the other's space. The disk has no unallocated space for a partition.
- **Serve the T3 host at a normal HTTPS address.** T3 can then link it like any other machine. The program is installed and first started by hand. After that the service starts at boot.
- **Let the T3 host report readiness and finish saving on stop.** The user service uses `Type=notify`, imposes no stop timeout (`TimeoutStopSec=infinity`), and restarts only on unexpected failure (preventing restart on exit status 4, which signals an unfinished save).
- **Keep Avahi IPv4-only for Sunshine discovery.** Sunshine defaults to `address_family = "ipv4"` and the LAN has no routed IPv6, so [modules/sunshine.nix](../../modules/sunshine.nix) disables both IPv6 transport (`use-ipv6 = false`) and AAAA-over-IPv4 publishing (`publish-aaaa-on-ipv4 = false`) in Avahi. Otherwise Avahi advertises a link-local `fe80::` address that Moonlight tries and fails on with `ConnectionRefusedError`.
