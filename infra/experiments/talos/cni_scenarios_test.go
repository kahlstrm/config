//go:build integration

package talos_test

import (
	"fmt"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/kahlstrm/config/infra/experiments/talos/internal/lab"
)

// Objects Talos creates for Flannel, kube-network-policies and kube-proxy.
var flannelDaemonSets = []string{"DaemonSet/kube-system/kube-flannel", "DaemonSet/kube-system/kube-proxy"}

// TestCiliumMigration rehearses moving production from Flannel, its
// kube-network-policies sidecar and kube-proxy to Cilium that Talos owns
// through an inline manifest, and measures each step.
func TestCiliumMigration(t *testing.T) {
	m := newMigration(t, "cilium-migration", start{})

	m.step("worker-config")
	m.patch(m.workers, "patches/cni-none-worker.yaml")
	m.settle()
	if m.exists("daemonset", "kube-system", "cilium") || !m.exists("daemonset", "kube-system", "kube-flannel") {
		t.Error("the workers' config changed the cluster's CNI")
	}
	m.healthy("worker-config")

	m.step("cp-config")
	inline := m.renderCilium("cutover", "")
	m.patchCilium("patches/cni-none-controlplane.yaml", inline)
	m.waitCilium()
	m.record("Cilium ready on every node")
	m.settle()
	// Talos creates the missing Cilium objects as soon as the config has
	// them, and leaves Flannel and kube-proxy running.
	for _, daemonSet := range []string{"kube-flannel", "kube-proxy"} {
		if !m.exists("daemonset", "kube-system", daemonSet) {
			t.Errorf("applying the config removed %s", daemonSet)
		}
	}
	// Once Cilium's agent runs, pods that Flannel networked lose their
	// network: Cilium takes over the node's routes to the pod network. The
	// outage runs to the end of the window, but an agent can take a few
	// seconds after Ready to take the routes over, so of the 20 s settle
	// at least 10 s are down (baseline: under a second).
	if outage := m.window("cp-config")["lb"].Outage; outage < 10*time.Second {
		t.Errorf("the LoadBalancer was down for only %s after Cilium started; expected Flannel's pods to lose their network", outage)
	}
	m.record("pods still on Flannel's network: %d", m.pending())

	m.step("upgrade-k8s")
	dry := m.upgradeK8s("dry-run", "--dry-run")
	for _, daemonSet := range flannelDaemonSets {
		if !slices.Contains(dry["Pruned"], daemonSet) {
			t.Errorf("upgrade-k8s --dry-run would not prune %s", daemonSet)
		}
	}
	applied := m.upgradeK8s("cutover")
	for _, daemonSet := range flannelDaemonSets {
		if !slices.Contains(applied["deleted"], daemonSet) {
			t.Errorf("upgrade-k8s did not delete %s", daemonSet)
		}
	}

	m.step("restart-pods")
	// upgrade-k8s pruned Flannel already, so both of its links go.
	m.removeFlannelLink("cni0")
	m.removeFlannelLink("flannel1")
	m.recreatePods()
	m.waitWorkloads()
	m.waitReporting()
	m.dataIntact()
	// From the control plane's config to the pods' restart, including the
	// 20 seconds the test waits after Cilium is ready.
	m.reportSpan("cp-config", "restart-pods")
	before := m.leftovers("before-reboot")

	m.step("no-reboot")
	m.settle()
	m.healthy("no-reboot")
	m.policyEnforced()
	m.noLeaks("no-reboot")

	m.step("rolling-reboot")
	m.rollingReboot()
	m.waitReporting()
	after := m.leftovers("after-reboot")
	m.clean(after, flannelLeftovers...)
	m.dataIntact()

	m.step("steady")
	m.settle()
	m.healthy("steady")
	m.policyEnforced()
	m.noLeaks("steady")
	m.record("Flannel leftovers before the reboots, kept for comparison: %d nodes", len(before))
}

const monitorAggregation = "scenarios/cilium/monitor-aggregation.yaml"

// TestCiliumUpgrade changes Talos-owned Cilium after bootstrap: first a
// values change, then a patch release, each through the inline manifest and
// `upgrade-k8s`.
func TestCiliumUpgrade(t *testing.T) {
	m := newMigration(t, "cilium-upgrade", start{cilium: true, chart: "cilium-previous"})
	current := ciliumChart(t, "")
	before, images := m.agents()
	m.record("agents before: %v", images)

	m.step("values-config")
	m.replaceCilium(m.renderCilium("values", "cilium-previous", monitorAggregation))
	m.settle()
	if got := m.ciliumConfig("monitor-aggregation"); got != "medium" {
		t.Errorf("applying the config alone changed monitor-aggregation to %q", got)
	}
	m.healthy("values-config")

	m.step("values-upgrade-k8s")
	if dry := m.upgradeK8s("values-dry-run", "--dry-run"); !slices.Contains(dry["configured"], "ConfigMap/kube-system/cilium-config") {
		t.Error("upgrade-k8s --dry-run would not change cilium-config")
	}
	m.upgradeK8s("values")
	m.waitCilium()
	m.waitWorkloads()
	if got := m.ciliumConfig("monitor-aggregation"); got != "maximum" {
		t.Errorf("monitor-aggregation is %q after upgrade-k8s", got)
	}
	// rollOutCiliumPods restarts the agents when their ConfigMap changes.
	after, _ := m.agents()
	for _, uid := range after {
		if slices.Contains(before, uid) {
			t.Errorf("agent %s kept running on the old configuration", uid)
		}
	}
	m.settle()
	m.noLeaks("values-upgrade-k8s")

	m.step("version-config")
	m.replaceCilium(m.renderCilium("version", "", monitorAggregation))
	m.settle()
	m.healthy("version-config")

	m.step("version-upgrade-k8s")
	m.upgradeK8s("version")
	m.waitCilium()
	m.waitWorkloads()
	_, images = m.agents()
	m.record("agents after: %v", images)
	for _, image := range images {
		if !strings.Contains(image, ":v"+chartVersion(current)) {
			t.Errorf("agent runs %s after the upgrade", image)
		}
	}
	m.settle()
	m.noLeaks("version-upgrade-k8s")

	m.step("steady")
	m.settle()
	m.healthy("steady")
	m.policyEnforced()
	m.dataIntact()
}

// chartVersion reads the version from a chart's file name, cilium-<version>.tgz.
func chartVersion(chart string) string {
	return strings.TrimSuffix(strings.TrimPrefix(filepath.Base(chart), "cilium-"), ".tgz")
}

// newPodStarts records whether a fresh pod on node gets a network within timeout.
func (m *migration) newPodStarts(label, node string, timeout time.Duration) bool {
	m.t.Helper()
	name := fmt.Sprintf("start-%d", time.Now().UnixNano()%1_000_000)
	p := lab.Probe{Name: name, Namespace: "mig-control", Node: node, Image: m.image, Offsets: []int{0}, Targets: []lab.Target{{Name: "external", Host: externalIP, Port: 80}}}
	manifest, err := p.Manifest()
	must(m.t, err)
	m.kubectl(manifest, "create", "-f", "-")
	_, err = m.cluster.Kubectl(m.ctx, "", "-n", "mig-control", "wait", "--for=jsonpath={.status.phase}=Succeeded", "pod/"+name, "--timeout="+timeout.String())
	events, _ := m.cluster.Kubectl(m.ctx, "", "-n", "mig-control", "get", "events", "--field-selector", "involvedObject.name="+name, "-o", `jsonpath={range .items[*]}{.reason}: {.message}{"\n"}{end}`)
	m.record("new pod on %s %s: started=%t\n%s", node, label, err == nil, strings.TrimSpace(events))
	m.kubectl("", "-n", "mig-control", "delete", "pod", name, "--wait=false")
	return err == nil
}

// TestCiliumRollback rolls back to Flannel, kube-network-policies and
// kube-proxy twice: from the middle of the cutover, after upgrade-k8s but
// before any pod moved, and after the whole cutover.
func TestCiliumRollback(t *testing.T) {
	m := newMigration(t, "cilium-rollback", start{})

	m.step("partial-cutover")
	m.patch(m.workers, "patches/cni-none-worker.yaml")
	m.patchCilium("patches/cni-none-controlplane.yaml", m.renderCilium("cutover", ""))
	m.waitCilium()
	m.upgradeK8s("cutover")
	m.record("pods still on Flannel's network: %d", m.pending())
	m.rollback("mid-migration", true)

	m.cutover()
	m.step("migrated")
	m.settle()
	m.healthy("migrated")
	m.rollback("completed", false)
}

// rollback restores production's config, prunes Cilium with upgrade-k8s and
// reboots every node. With tryRestart, it first restarts the pods without
// rebooting to see whether that is enough.
func (m *migration) rollback(label string, tryRestart bool) {
	m.t.Helper()
	m.step(label + "-config")
	m.patch(m.workers, "patches/flannel-worker.yaml")
	m.patchCilium("patches/flannel-controlplane.yaml", "patches/remove-cilium.yaml")
	m.eventually("Talos recreated Flannel and kube-proxy", 5*time.Minute, func() bool {
		return m.exists("daemonset", "kube-system", "kube-flannel") && m.exists("daemonset", "kube-system", "kube-proxy")
	})

	m.step(label + "-upgrade-k8s")
	if changes := m.upgradeK8s(label); !slices.Contains(changes["deleted"], "DaemonSet/kube-system/cilium") {
		m.t.Error("upgrade-k8s did not prune Cilium")
	}
	m.eventually("Cilium agents gone", 5*time.Minute, func() bool { uids, _ := m.agents(); return len(uids) == 0 })
	m.kubectl("", "-n", "kube-system", "rollout", "status", "daemonset/kube-flannel", "--timeout=5m")
	m.settle()
	m.report(label + "-upgrade-k8s")

	if tryRestart {
		m.step(label + "-restart-pods")
		m.leftovers(label + "-before-reboot")
		started := m.newPodStarts("after the rollback, before a reboot", m.workers[0], 90*time.Second)
		m.record("a new pod starts before the reboots: %t", started)
		m.report(label + "-restart-pods")
	}

	m.step(label + "-reboot")
	m.rebootEach("kube-flannel")
	m.waitReporting()
	m.clean(m.leftovers(label+"-after-reboot"), ciliumLeftovers...)
	m.dataIntact()

	m.step(label + "-steady")
	m.settle()
	m.report(label + "-steady")
	for _, signal := range m.allowed(m.window(label + "-steady")) {
		if outage := m.window(label + "-steady")[signal].Outage; outage > 3*time.Second {
			m.t.Errorf("%s after the rollback: %s down for %s", label, signal, outage)
		}
	}
	// kube-network-policies enforces again, with its startup window for new pods (docs/design/kubernetes.md).
	m.refreshTargets()
	_, policed := m.firstPacket()
	m.none(policed, "external", 3)
}

// TestCiliumFailures checks the cutover with a worker rebooting in the
// middle, then what happens to traffic and policy while a node's Cilium
// agent is removed or keeps being killed.
func TestCiliumFailures(t *testing.T) {
	m := newMigration(t, "cilium-failures", start{})
	rebooting := m.workers[1]

	m.step("cutover-with-reboot")
	m.patch(m.workers, "patches/cni-none-worker.yaml")
	m.patchCilium("patches/cni-none-controlplane.yaml", m.renderCilium("cutover", ""))
	// The worker goes down while Talos creates Cilium and upgrade-k8s runs.
	m.talos("-n", m.ips[rebooting], "reboot", "--wait=false")
	m.record("reboot of %s requested", rebooting)
	if _, err := m.tryUpgradeK8s("cutover"); err != nil {
		m.record("upgrade-k8s failed while %s rebooted: %v", rebooting, err)
		m.kubectl("", "wait", "--for=condition=Ready", "node/"+rebooting, "--timeout=10m")
		m.upgradeK8s("cutover-retry")
	}
	m.kubectl("", "wait", "--for=condition=Ready", "node/"+rebooting, "--timeout=10m")
	m.waitCilium()
	m.recreatePods()
	m.waitWorkloads()
	m.waitReporting()
	m.dataIntact()
	m.step("converged")
	m.settle()
	m.healthy("converged")

	node := m.workers[0]
	m.step("agent-removed")
	m.kubectl("", "-n", "kube-system", "patch", "daemonset", "cilium", "--type=merge", "-p",
		`{"spec":{"template":{"spec":{"affinity":{"nodeAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":{"nodeSelectorTerms":[{"matchExpressions":[{"key":"kubernetes.io/hostname","operator":"NotIn","values":["`+node+`"]}]}]}}}}}}}`)
	m.eventually("agent gone from "+node, 5*time.Minute, func() bool {
		output := m.kubectl("", "-n", "kube-system", "get", "pods", "-l", "k8s-app=cilium", "--field-selector", "spec.nodeName="+node, "-o", "name")
		return output == ""
	})
	m.settle()
	m.settle()
	m.report("agent-removed")
	m.noLeaks("agent-removed")
	m.newPodStarts("without its agent", node, 60*time.Second)

	m.step("agent-restored")
	// Talos applies its manifests server-side, so upgrade-k8s leaves fields
	// that another manager added, such as this affinity, in place.
	m.upgradeK8s("restore")
	agent := func() bool {
		return m.kubectl("", "-n", "kube-system", "get", "pods", "-l", "k8s-app=cilium", "--field-selector", "spec.nodeName="+node, "-o", "name") != ""
	}
	must(t, lab.Sleep(m.ctx, 30*time.Second))
	m.record("agent back on %s after upgrade-k8s: %t", node, agent())
	m.kubectl("", "-n", "kube-system", "patch", "daemonset", "cilium", "--type=json", "-p", `[{"op":"remove","path":"/spec/template/spec/affinity/nodeAffinity"}]`)
	m.eventually("agent back on "+node, 5*time.Minute, agent)
	m.waitCilium()
	m.waitWorkloads()
	m.waitReporting()

	m.step("agent-killed")
	shell := m.kubectl("", "-n", "node-shell", "get", "pod", "-o", "name", "--field-selector", "spec.nodeName="+node)
	m.kubectl("", "-n", "node-shell", "exec", shell, "--", "sh", "-c", "for i in $(seq 60); do pkill -9 -x cilium-agent; sleep 1; done")
	m.report("agent-killed")
	m.noLeaks("agent-killed")
	m.record("agent on %s restarted %s times", node, m.kubectl("", "-n", "kube-system", "get", "pods", "-l", "k8s-app=cilium", "--field-selector", "spec.nodeName="+node, "-o", "jsonpath={.items[0].status.containerStatuses[0].restartCount}"))

	m.step("agent-recovers")
	// The kubelet backs off restarting the agent; until it runs, no pod on the
	// node gets a network.
	m.eventually("a new pod starts on "+node, 10*time.Minute, func() bool {
		return m.newPodStarts("after the agent was killed", node, 30*time.Second)
	})
	m.waitCilium()
	m.waitWorkloads()
	m.waitReporting()
	m.settle()
	m.healthy("agent-recovers")
	m.policyEnforced()
}
