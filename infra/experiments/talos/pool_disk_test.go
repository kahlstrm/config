//go:build integration

package talos_test

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/kahlstrm/config/infra/experiments/talos/internal/lab"
)

const (
	poolVG     = "pool"
	poolImage  = "docker.io/library/alpine:3.22"
	poolDevice = "/dev/xvda"
	blockSize  = "8Gi"
	// Share of the volume group's free space the lab's thin pool takes up
	// front; LVM keeps the rest for the pool's metadata and its spare.
	thinPoolShare = "90%FREE"
)

// blockBake formats the raw block claim at poolDevice as ext4 and fills it
// with 64 MiB of random data and 20,000 small files.
const blockBake = `set -eu
apk add --no-cache e2fsprogs e2fsprogs-extra coreutils >/dev/null
test -b ` + poolDevice + `
start=$(date +%s%N)
mkfs.ext4 -q -F ` + poolDevice + `
mkdir -p /mnt/d
mount ` + poolDevice + ` /mnt/d
head -c 67108864 /dev/urandom > /mnt/d/blob
for d in $(seq 0 19); do
  mkdir -p /mnt/d/files/$d
  for i in $(seq 0 999); do echo "$d-$i" > /mnt/d/files/$d/$i; done
done
sync
echo sum=$(cd /mnt/d && find . -type f ! -name marker ! -path './lost+found/*' -print0 | sort -z | xargs -0 md5sum | md5sum | cut -d' ' -f1)
umount /mnt/d
echo uuid=$(tune2fs -l ` + poolDevice + ` | sed -n 's/^Filesystem UUID: *//p')
echo bake-ms=$(( ($(date +%s%N) - start) / 1000000 ))
`

// blockCheck checks a clone's filesystem and contents, reports another
// clone's marker if it can see one, and leaves its own.
const blockCheck = `set -eu
apk add --no-cache e2fsprogs e2fsprogs-extra coreutils >/dev/null
test -b ` + poolDevice + `
start=$(date +%s%N)
e2fsck -fn ` + poolDevice + ` >/dev/null && echo fsck-ok
echo uuid=$(tune2fs -l ` + poolDevice + ` | sed -n 's/^Filesystem UUID: *//p')
mkdir -p /mnt/d
mount ` + poolDevice + ` /mnt/d
echo sum=$(cd /mnt/d && find . -type f ! -name marker ! -path './lost+found/*' -print0 | sort -z | xargs -0 md5sum | md5sum | cut -d' ' -f1)
if [ -e /mnt/d/marker ]; then echo marker=$(cat /mnt/d/marker); else echo marker=none; fi
echo ${NAME} > /mnt/d/marker
sync
umount /mnt/d
echo check-ms=$(( ($(date +%s%N) - start) / 1000000 ))
`

// TestPoolDisk rehearses moving a pool node's orb-storage disk from a plain
// XFS user volume to the LVM layout, and checks that the layout serves both
// ci-scratch's quota-capped hostpath claims and LVM-LocalPV's raw block
// claims with snapshots and clones, across a reboot.
func TestPoolDisk(t *testing.T) {
	b := newBench(t, "pool-disk", setup{
		storage: true,
		timeout: 75 * time.Minute,
		patches: func(t *testing.T, p lab.Production, runRoot string) lab.Patches {
			patches := baselinePatches(t, p, "")
			flux, err := p.FluxBootstrap()
			must(t, err)
			fluxPatch := filepath.Join(runRoot, "flux-patch.json")
			must(t, os.WriteFile(fluxPatch, flux, 0600))
			// The disk as #516 leaves it: w3's orb-storage, XFS with project quotas.
			volume, err := p.UserVolume("orb-storage", storageSerial)
			must(t, err)
			quota, err := os.ReadFile(p.Path("local-talos", "templates", "project-quota.yaml"))
			must(t, err)
			volumePatch := filepath.Join(runRoot, "user-volume.yaml")
			must(t, os.WriteFile(volumePatch, append(append(volume, quota...), []byte("mount:\n  secure: false\n")...), 0600))
			return patches.With(lab.Patches{ControlPlane: []string{fluxPatch}, Worker: []string{volumePatch}})
		},
	})
	b.kubectl(b.manifest("pool-disk.yaml"), "apply", "-f", "-")
	b.kubectl(b.manifest("orb-storage.yaml"), "apply", "-f", "-")
	b.xfsToLVM()
	b.installOpenEBS()
	b.quotaCapsClaim()
	b.installLVMRelease()
	snapshot, sum := b.blockClones()
	b.poolAfterReboot(snapshot, sum)
}

// orbStorage records the worker's orb-storage mount status and returns it,
// or "" if Talos has none.
func (b *bench) orbStorage(label string) string {
	b.t.Helper()
	status, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "get", "mountstatus", "u-orb-storage", "-o", "yaml")
	fmt.Fprintf(b.results, "== worker mountstatus u-orb-storage %s\n%s %v\n", label, status, err)
	if err != nil {
		return ""
	}
	return status
}

// xfsToLVM writes a marker to the plain XFS orb-storage volume, removes the
// volume, wipes its disk and applies patches/pool-disk.yaml, as the later
// switch on w2 does, then checks the new orb-storage volume.
func (b *bench) xfsToLVM() {
	b.t.Helper()
	if !strings.Contains(b.orbStorage("before the switch"), "projectQuotaSupport: true") {
		b.t.Fatal("the plain orb-storage volume has no project quotas")
	}
	hostPath := "hostPath: {path: /var/mnt/orb-storage, type: Directory}"
	b.workerPod("pool-disk", "marker-xfs", poolImage, []string{"sh", "-c", "echo plain-xfs > /data/marker"}, hostPath)

	start := time.Now()
	remove := b.cluster.Path("remove-orb-storage.yaml")
	must(b.t, os.WriteFile(remove, []byte("apiVersion: v1alpha1\nkind: UserVolumeConfig\nname: orb-storage\n$patch: delete\n"), 0600))
	b.patchWorker("removing the plain orb-storage volume", remove)
	b.rebootWorker()
	if status := b.orbStorage("after its removal"); status != "" {
		b.t.Fatalf("orb-storage is still mounted after its config was removed and the worker rebooted")
	}
	// Each partition first: wiping only the disk clears its partition table
	// but leaves the old XFS superblock where the volume group's first
	// logical volume starts, and Talos's lvcreate then refuses to overwrite
	// it (it asks, and nothing answers).
	disk := b.labDisk()
	for _, partition := range b.partitions(disk) {
		output, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "wipe", "disk", partition)
		fmt.Fprintf(b.results, "== wipe partition %s\n%s %v\n", partition, output, err)
		must(b.t, err)
	}
	output, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "wipe", "disk", disk)
	fmt.Fprintf(b.results, "== wipe disk %s\n%s %v\n", disk, output, err)
	must(b.t, err)
	b.patchWorker("pool-disk.yaml", filepath.Join(b.source, "patches", "pool-disk.yaml"))
	b.rebootWorker()

	var status string
	for started := time.Now(); ; {
		status = b.orbStorage("after the switch")
		if strings.Contains(status, "projectQuotaSupport: true") {
			break
		}
		if time.Since(started) > 5*time.Minute {
			b.dmSymlinks()
			b.t.Fatal("orb-storage on the logical volume is not mounted with project quotas after 5m")
		}
		must(b.t, lab.Sleep(b.ctx, 5*time.Second))
	}
	fmt.Fprintf(b.results, "== switch from plain XFS to LVM took %s\n", time.Since(start).Round(time.Second))
	if _, ok := b.dmSymlinks()["/dev/disk/by-id/dm-name-pool-orb--storage"]; !ok {
		b.t.Error("Talos does not report /dev/disk/by-id/dm-name-pool-orb--storage for the orb-storage logical volume")
	}
	if !strings.Contains(status, "/dev/dm-") && !strings.Contains(status, "/dev/mapper/") {
		b.t.Errorf("orb-storage is not mounted from a device-mapper device: %s", status)
	}
	for _, resource := range []string{"vgs", "lvs", "modules"} {
		output, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "get", resource)
		fmt.Fprintf(b.results, "== worker %s\n%s %v\n", resource, output, err)
	}
	modules, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "read", "/proc/modules")
	must(b.t, err)
	if !strings.Contains(modules, "dm_thin_pool ") {
		b.t.Error("dm_thin_pool is not loaded after the switch")
	}
	marker := b.workerPod("pool-disk", "marker-lvm", poolImage, []string{"sh", "-c", "cat /data/marker 2>/dev/null || echo marker=none; echo after-switch > /data/marker"}, hostPath)
	if strings.Contains(marker, "plain-xfs") {
		b.t.Error("the new orb-storage volume still holds the plain volume's marker: the disk was not wiped")
	}
}

// dmSymlinks records the symlinks Talos reports in the Disk resource of each
// device-mapper disk, which are what a UserVolumeConfig's disk.symlinks sees,
// and returns each symlink mapped to all of its disk's symlinks.
func (b *bench) dmSymlinks() map[string][]string {
	b.t.Helper()
	output, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "get", "disks", "-o", "json")
	must(b.t, err)
	links := map[string][]string{}
	decoder := json.NewDecoder(strings.NewReader(output))
	for {
		var disk struct {
			Spec struct {
				DevPath  string   `json:"dev_path"`
				Symlinks []string `json:"symlinks"`
			} `json:"spec"`
		}
		if decoder.Decode(&disk) != nil {
			break
		}
		if strings.HasPrefix(disk.Spec.DevPath, "/dev/dm-") {
			fmt.Fprintf(b.results, "== disk %s symlinks %v\n", disk.Spec.DevPath, disk.Spec.Symlinks)
			for _, link := range disk.Spec.Symlinks {
				links[link] = disk.Spec.Symlinks
			}
		}
	}
	return links
}

// partitions returns the names of disk's partitions as Talos discovered them.
func (b *bench) partitions(disk string) []string {
	b.t.Helper()
	output, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "get", "discoveredvolumes", "-o", "json")
	must(b.t, err)
	names := []string{}
	decoder := json.NewDecoder(strings.NewReader(output))
	for {
		var volume struct {
			Spec struct {
				DevPath string `json:"dev_path"`
				Parent  string `json:"parent"`
				Type    string `json:"type"`
			} `json:"spec"`
		}
		if decoder.Decode(&volume) != nil {
			break
		}
		if volume.Spec.Type == "partition" && volume.Spec.Parent == disk {
			names = append(names, filepath.Base(volume.Spec.DevPath))
		}
	}
	fmt.Fprintf(b.results, "== partitions of %s: %v\n", disk, names)
	if len(names) == 0 {
		b.t.Fatalf("Talos reports no partition on %s, which held orb-storage: %s", disk, output)
	}
	return names
}

// installLVMRelease labels the worker as a pool node, installs production's
// LVM-LocalPV release and ci-disk classes (the class restricted to the lab's
// worker), and creates the thin pool up front with an anchor volume that
// keeps it.
func (b *bench) installLVMRelease() {
	b.t.Helper()
	b.kubectl("", "label", "node", b.worker, "orbs.kalski.xyz/pool=dedicated", "--overwrite")
	b.kubectl("", "apply", "-f", b.production.Kubernetes("infrastructure", "controllers", "lvm-localpv.yaml"))
	b.kubectl("", "-n", "openebs", "wait", "helmrelease/lvm-localpv", "--for=condition=Ready", "--timeout=10m")
	for started := time.Now(); ; {
		groups, _ := b.cluster.Kubectl(b.ctx, "", "-n", "openebs", "get", "lvmnode", b.worker, "-o", "jsonpath={.volumeGroups[*].name}")
		drivers, _ := b.cluster.Kubectl(b.ctx, "", "get", "csinode", b.worker, "-o", "jsonpath={.spec.drivers[*].name}")
		if strings.Contains(groups, poolVG) && strings.Contains(drivers, "local.csi.openebs.io") {
			fmt.Fprintf(b.results, "== %s: LVM-LocalPV sees %q, CSI drivers %q\n", b.worker, groups, drivers)
			break
		}
		if time.Since(started) > 5*time.Minute {
			b.t.Fatalf("LVM-LocalPV is not registered with volume group %s on %s after 5m: groups %q, drivers %q", poolVG, b.worker, groups, drivers)
		}
		must(b.t, lab.Sleep(b.ctx, 5*time.Second))
	}
	data, err := os.ReadFile(b.production.Kubernetes("infrastructure", "configs", "ci-disk.yaml"))
	must(b.t, err)
	class := strings.Replace(string(data), "          - w2\n", "          - "+b.worker+"\n", 1)
	if class == string(data) {
		b.t.Fatal("ci-disk.yaml no longer restricts the class to w2; update the lab")
	}
	b.kubectl(class, "apply", "-f", "-")

	// LVM-LocalPV creates <vg>_thinpool at the first claim's size and removes
	// it with the last volume in it. A pool made up front with most of the
	// group, and an anchor volume in it, keep one large pool.
	b.lvmExec("lvcreate", "-y", "-l", thinPoolShare, "-T", poolVG+"/"+poolVG+"_thinpool")
	b.lvmExec("lvcreate", "-y", "-T", poolVG+"/"+poolVG+"_thinpool", "-V", "1G", "-n", "anchor")
	b.thinPoolIn(poolVG, "made up front")
}

// lvmExec runs an LVM command in the worker's LVM-LocalPV node plugin.
func (b *bench) lvmExec(args ...string) string {
	b.t.Helper()
	pod := b.kubectl("", "-n", "openebs", "get", "pods", "-l", "name=openebs-lvm-node", "--field-selector", "spec.nodeName="+b.worker, "-o", "jsonpath={.items[0].metadata.name}")
	output := b.kubectl("", append([]string{"-n", "openebs", "exec", pod, "-c", "openebs-lvm-plugin", "--"}, args...)...)
	fmt.Fprintf(b.results, "== %s\n%s\n", strings.Join(args, " "), output)
	return output
}

// blockClaim creates a raw block ci-disk claim in pool-disk, restored from
// snapshot if it is set.
func (b *bench) blockClaim(name, snapshot string) {
	b.t.Helper()
	manifest := fmt.Sprintf(`apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: %s, namespace: pool-disk}
spec:
  storageClassName: ci-disk
  volumeMode: Block
  accessModes: [ReadWriteOnce]
  resources: {requests: {storage: %s}}
`, name, blockSize)
	if snapshot != "" {
		manifest += fmt.Sprintf("  dataSource: {apiGroup: snapshot.storage.k8s.io, kind: VolumeSnapshot, name: %s}\n", snapshot)
	}
	b.kubectl(manifest, "create", "-f", "-")
}

// blockPod runs script in a privileged pod with claim at poolDevice and
// returns its log.
func (b *bench) blockPod(name, script, claim string) string {
	b.t.Helper()
	return b.runPod("pool-disk", name, poolImage, fmt.Sprintf(`apiVersion: v1
kind: Pod
metadata: {name: %s, namespace: pool-disk}
spec:
  nodeSelector: {kubernetes.io/hostname: %s}
  restartPolicy: Never
  automountServiceAccountToken: false
  containers:
    - name: main
      image: %s
      command: [sh, -c, %q]
      securityContext: {privileged: true}
      volumeDevices: [{name: disk, devicePath: %s}]
  volumes:
    - name: disk
      persistentVolumeClaim: {claimName: %s}
`, name, b.worker, poolImage, script, poolDevice, claim))
}

// blockClone restores snapshot into a new raw block claim and checks it. It
// returns the pod's log and the bytes written to the lab disk.
func (b *bench) blockClone(name, snapshot, disk string) (string, int64) {
	b.t.Helper()
	before := b.diskstats(disk)
	start := time.Now()
	b.blockClaim(name, snapshot)
	log := b.blockPod(name, strings.ReplaceAll(blockCheck, "${NAME}", name), name)
	written := b.diskstats(disk).written - before.written
	fmt.Fprintf(b.results, "== %s from %s: claim to completed pod %s (check %s ms), %d bytes written\n",
		name, snapshot, time.Since(start).Round(time.Millisecond), logField(log, "check-ms"), written)
	return log, written
}

// blockClones bakes a raw block ci-disk claim, snapshots it and restores two
// private clones. It returns the snapshot's name and the bake's checksum.
func (b *bench) blockClones() (string, string) {
	b.t.Helper()
	disk := b.labDisk()
	b.blockClaim("bake", "")
	before := b.diskstats(disk)
	bake := b.blockPod("bake", blockBake, "bake")
	baked := b.diskstats(disk).written - before.written
	fmt.Fprintf(b.results, "== block bake wrote %d bytes to %s\n", baked, disk)
	sum, uuid := logField(bake, "sum"), logField(bake, "uuid")
	if sum == "" || uuid == "" {
		b.t.Fatalf("the block bake printed sum=%q uuid=%q", sum, uuid)
	}
	b.kubectl("", "-n", "pool-disk", "delete", "pod/bake")
	volume := b.kubectl("", "-n", "pool-disk", "get", "pvc", "bake", "-o", "jsonpath={.spec.volumeName}")
	b.lvClosedIn(poolVG, volume)
	if !strings.Contains(b.lvs(poolVG), volume+",V") {
		b.t.Errorf("the bake's volume %s is not a thin volume", volume)
	}
	start := time.Now()
	b.kubectl(`apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata: {name: bake-1, namespace: pool-disk}
spec:
  volumeSnapshotClassName: ci-disk
  source: {persistentVolumeClaimName: bake}
`, "create", "-f", "-")
	b.kubectl("", "-n", "pool-disk", "wait", "volumesnapshot/bake-1", "--for=jsonpath={.status.readyToUse}=true", "--timeout=5m")
	fmt.Fprintf(b.results, "== snapshot bake-1 ready after %s\n", time.Since(start).Round(time.Millisecond))

	check := func(name, log string, written int64) {
		if !strings.Contains(log, "fsck-ok") || logField(log, "sum") != sum {
			b.t.Errorf("%s does not hold the bake's ext4 with checksum %s: %s", name, sum, log)
		}
		// One ext4 on one host: a clone keeps the origin's UUID, which ext4 allows.
		if got := logField(log, "uuid"); got != uuid {
			b.t.Errorf("%s has filesystem UUID %q, want the bake's %q", name, got, uuid)
		}
		if marker := logField(log, "marker"); marker != "none" {
			b.t.Errorf("%s sees marker %q from another clone: clones are not private", name, marker)
		}
		if written > baked/10 {
			b.t.Errorf("%s wrote %d bytes, more than a tenth of the bake's %d: restoring copies instead of sharing", name, written, baked)
		}
	}
	one, written := b.blockClone("clone-1", "bake-1", disk)
	check("clone-1", one, written)
	two, written := b.blockClone("clone-2", "bake-1", disk)
	check("clone-2", two, written)
	b.thinPoolIn(poolVG, "with the bake and two clones")

	// The anchor keeps the pool when every claim is gone.
	b.kubectl("", "-n", "pool-disk", "delete", "pod/clone-1", "pod/clone-2", "pvc/clone-1", "pvc/clone-2", "--timeout=3m")
	b.volumeGone("clone-1")
	b.volumeGone("clone-2")
	if !strings.Contains(b.lvs(poolVG), poolVG+"_thinpool,t") {
		b.t.Error("the thin pool went with the clones despite the anchor")
	}
	return "bake-1", sum
}

// poolAfterReboot reboots the worker and checks that the layout, the
// orb-storage data, the thin pool and the snapshot survive it, and that a
// clone restored afterwards still holds the bake.
func (b *bench) poolAfterReboot(snapshot, sum string) {
	b.t.Helper()
	b.rebootWorker()
	status := b.orbStorage("after the final reboot")
	if !strings.Contains(status, "projectQuotaSupport: true") {
		b.t.Error("orb-storage is not mounted with project quotas after the reboot")
	}
	marker, err := b.cluster.Talos(b.ctx, "-n", b.workerIP, "read", "/var/mnt/orb-storage/marker")
	if err != nil || strings.TrimSpace(marker) != "after-switch" {
		b.t.Errorf("orb-storage lost its data across the reboot: %q %v", marker, err)
	}
	b.kubectl("", "-n", "openebs", "rollout", "status", "daemonset/lvm-localpv-node", "--timeout=10m")
	b.thinPoolIn(poolVG, "after the reboot")
	b.kubectl("", "-n", "pool-disk", "wait", "volumesnapshot/"+snapshot, "--for=jsonpath={.status.readyToUse}=true", "--timeout=5m")
	log, _ := b.blockClone("clone-3", snapshot, b.labDisk())
	if !strings.Contains(log, "fsck-ok") || logField(log, "sum") != sum || logField(log, "marker") != "none" {
		b.t.Errorf("clone-3, restored after the reboot, does not hold the bake: %s", log)
	}
}
