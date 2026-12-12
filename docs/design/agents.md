# Agents

Coding agent infrastructure on NixOS hosts and in the cluster.

## Decisions

- **Retire Amp runners.** Remove host services, cluster workloads and their dedicated credentials. Keep existing storage for recovery.
- **Automated merges and maintainer deployments.** When told to ship, an agent squash-merges its own PR once automated review and CI pass. A maintainer deploys merged `main` to `pannu` and `zima` from their machine using the [remote deployment targets](../../AGENTS.md#remote-deployment).
- **Claim-driven pre-PR verification over multi-round review loops.** Pre-PR verification (`config/agents/skills/prove-it`, invoked by `commit-pr`, `full-stop`, and `ship-it`) runs up to 3 author-driven passes closing practical evidence gaps against the `confidence` rubric, followed by a single-pass cross-model counter-review (latest Sol for routine behavior/infra changes, latest Astra for high-risk paths; skipped on trivial diffs). Reviewer unavailability is recorded as a shipping caveat (self-check only in T3; local fallback outside T3) rather than blocking, and fixes do not loop back for reviewer approval unless a fix modifies high-risk code; `Not yet` verdicts still block PR creation and merging.
- **Keep agent state declarative.** Configuration lives in git first (`AGENTS.md`, `.agents/skills`, `.amp/settings.json`), then in Nix-managed host config (`~/.config/AGENTS.md`, runner `--settings-file`), and only in Amp account/project settings when no declarative home exists. Personal instructions live at `config/agents/instructions.md` (not `config/AGENTS.md`) so Amp orbs and runners checking out this repo never auto-load personal local rules.
- **Keep shared skills in `config` and mirror publicly to `kahlstrm/skills`.** `config/agents/skills/` stays the source of truth so Nix builds, agent VMs, instructions, and tests stay atomically in sync without `flake.lock` bump PRs. `.github/workflows/mirror-skills.yml` mirrors `config/agents/skills/` into `skills/` on `github.com/kahlstrm/skills` on push to `main` via a repository deploy key.
- **Agent MicroVMs run on QEMU `q35`.** `modules/agents/vm/guest.nix` sets `microvm.qemu.machine = "q35"` so virtio-pci devices use MSI-X interrupts, avoiding virtio-mmio interrupt delivery bugs in microvm.nix's default `microvm` machine type.
- **Retire the ops VM.** Pannu runs only the agents VM. Keep the old disks offline so retiring the guest preserves its data. A maintainer applies infrastructure changes from merged `main` on their own machine ([infrastructure guidance](../../infra/AGENTS.md)).
