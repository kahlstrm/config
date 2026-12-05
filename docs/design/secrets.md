# Secrets

Migration from Google Secret Manager and `agenix` to SOPS-encrypted files in a single private repository, while keeping Terraform state in GCS.

## Decisions

- **One private SOPS repository for all secrets.** Every secret moves to SOPS-encrypted files in a single private repository (replacing both Google Secret Manager and `agenix`), encrypted with `age` to a dedicated recovery key plus the specific readers that need each file. Nix hosts and VMs consume it as a locked flake input (hosts evaluate with their SSH host key as a read-only deploy key; CI uses its own read-only deploy key); Flux reads it as a second `GitRepository`; Terraform layers read it from the revision pinned in `flake.lock`.
- **Bootstrap Flux's decryption and deploy keys via Talos inline manifests.** Flux's `age` decryption key and private-repo deploy key are rendered as Talos inline manifests by `infra/local-talos/flux.tf` (from files encrypted to `local-talos` and the recovery key), so a rebuilt cluster comes up able to decrypt with no manual step.
- **Keep Terraform state in GCS and keep provider credentials out of state.** Terraform state stays in the versioned GCS bucket (the GCP project keeps only the state bucket and applier service accounts). Layers read provider credentials via ephemeral `sops_file` (or ephemeral Secret Manager versions during migration) so they never enter state.
- **Retire Google Secret Manager once all readers migrate.** Until a layer migrates to the private SOPS repo, internet-usable credentials and bearer URLs stay in the `local-kubernetes` Secret Manager JSON bundle (edited by a maintainer via `just edit`) and LAN-only Kubernetes secrets stay as `<name>.sops.yaml` beside their app. Once every reader is migrated and verified against a backup restore, External Secrets, `infra/modules/secrets`, the Secret Manager secrets, and the GCP Secret Manager API are removed.
- **No credentials stored in Amp.** Runner tokens and infrastructure credentials live on self-owned hardware or in the private SOPS repository, never in Amp's Secrets & Env Vars (`--amp-env`).
