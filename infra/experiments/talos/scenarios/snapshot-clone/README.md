# snapshot-clone

```sh
nix develop .#talos --command just talos run snapshot-clone
```

Can each CI job, orb or thread machine start from a private copy-on-write
clone of a prepared environment? Production doesn't do this yet. The worker's
lab disk gets the setup
[patches/lvm-thin.yaml](../../patches/lvm-thin.yaml) gives it: Talos loads
`dm_thin_pool` and creates the volume group `lvmvg` (`LVMVolumeGroupConfig`).
The test installs OpenEBS LVM-LocalPV, whose chart brings the snapshot CRDs
and controller, with the thin class and snapshot class in
[manifests/snapshot-clone.yaml](../../manifests/snapshot-clone.yaml).

The test first runs the whole-disk rows. A privileged pod mounts an 8 GiB
thin claim as the upper layer of an overlay over the container's root, as a
whole-disk copy for CI, orbs and thread machines would be. Into it, the pod
installs `hello` into the root's Nix store and database, writes 60 MiB and
2,000 files under `~/.cache/uv` and `~/.local/share/pnpm`, changes `/etc` and
deletes a file of the image. After a snapshot, two clones must show all of it
over a fresh container: the store verifies against the clone's database,
`hello` runs, the home files match a checksum, and the deleted file stays
deleted. One clone has a claim of its own. The other comes from a generic
ephemeral volume in the pod spec, the shape a runner template uses, and
its claim must go with its pod. Each clone must register `hello` in its own
store database and write under a tenth of the bake's bytes.

Then it runs the store rows:

- **Bakes** an 8 GiB thin claim with the `nixos/nix` image's store and its
  database, and 100,000 small files.
- **Snapshots** it once its logical volume has closed.
- **Restores** it into `clone-1` and `clone-2`. Each passes
  `nix-store --verify --check-contents` and holds the bake's store paths and
  files, with the same checksum over the files' names and contents. Neither
  sees the other's marker file. `clone-1` writes less than a tenth of the
  bake's bytes to the lab disk.
- **Deletes** `clone-1`, which must not grow the thin pool.
- **Deletes the baked claim**, then restores `clone-3` from the snapshot.
  LVM-LocalPV keeps that claim's volume while the snapshot exists, so the
  test records its state instead of waiting for it to go.

`results.txt` records the bake's size and time, the time from claim to
completed pod for each clone, the bytes each wrote and discarded on the lab
disk (`/proc/diskstats`), and `lvs` at each step.
