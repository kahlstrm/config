# pool-disk

```sh
nix develop .#talos --command just talos run pool-disk
```

Rehearses the later switch of a pool node's orb-storage disk to the layout
that serves both ci-scratch and Kata runners' raw block disks, and proves the
layout. The worker starts as #516 leaves w2: the lab disk is production's
`orb-storage` user volume, XFS with project quotas.

The test asserts:

- **Switch.** After a marker is written, the volume's config is removed, the
  worker reboots and each of the disk's partitions, then the disk, is wiped:
  wiping only the disk leaves the old XFS superblock where the first logical
  volume starts, and lvcreate then refuses to create it. [patches/pool-disk.yaml](../../patches/pool-disk.yaml)
  then loads `dm_thin_pool`, makes the volume group `pool` on the disk, a
  linear logical volume in it, and `orb-storage` on that volume. After a
  reboot `orb-storage` is mounted from the device-mapper device with project
  quotas, and the old marker is gone.
- **Quotas.** Production's OpenEBS, through Flux, caps a 1 GiB XFSQuota
  claim on the new volume at 1 GiB, as on w3.
- **LVM-LocalPV.** With the worker labelled as a pool node, production's
  `lvm-localpv` release becomes Ready and registers its CSI driver with the
  group, and the `ci-disk` classes apply. The thin pool is made up front from
  most of the group's free space, with an anchor volume, because LVM-LocalPV
  otherwise sizes it to the first claim and removes it with the last volume.
- **Block clones.** A raw block `ci-disk` claim (`volumeMode: Block`) is
  formatted ext4 in its pod and filled; a VolumeSnapshot of it is ready; two
  clones restored from it each pass `e2fsck`, hold the bake's checksum, are
  private from each other and write under a tenth of the bake's bytes. With
  both clones deleted, the thin pool stays.
- **Reboot.** After a final reboot, `orb-storage` still has quotas and its
  marker, the thin pool and the snapshot remain, and a clone restored then
  holds the bake.

`results.txt` records the mount status at each step, `vgs` and `lvs`, the
switch's duration, the snapshot's ready time, and each clone's time and bytes
written to the lab disk (`/proc/diskstats`).

The lab has no Kata, so it does not show the guest's side: a hot-plugged
virtio-blk disk opened with direct I/O.
