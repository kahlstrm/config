# Pannu

Storage maintenance for Pannu's system Docker daemon.

## Decisions

- **Prune dangling images weekly.** The persistent `docker-image-prune` timer catches up after downtime. Docker measures the 30 days from image creation, so an older image can qualify as soon as it loses its tag and its last container reference. We use `docker image prune` to preserve tagged images, stopped containers, volumes and networks. NixOS's Docker auto-prune runs the broader `docker system prune`.
