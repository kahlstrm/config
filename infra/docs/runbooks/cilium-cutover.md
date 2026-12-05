# Cilium cutover runbook

Maintainer runbook for moving `klusse` from Flannel (`kube-network-policies` + `kube-proxy`) to Talos-owned Cilium ([kubernetes design](../../../docs/design/kubernetes.md)). Delete this runbook and its helper pods (`cni0-remove.yaml`, `cni-repair.yaml`, `cni-pods`) once the cutover is accepted and `#228` is merged.

Until `#228` merges after acceptance, `local-talos` keeps `default = "flannel"`. Pass `-var cni=cilium` during the cutover and `-var cni=flannel` to roll back.

**Expected outage:** Applying `c1` installs Cilium on every node at once. All pod-network pods lose connectivity until `cni-pods recreate` replaces them (~3–7 minutes in lab; API VIP unavailable ~15–110 s while control-plane agents start).

**Unlabbed risk:** This is the first run of Cilium's arm64 eBPF datapath on the Pi 5 control planes' `macb` NIC (`end0`). Keep direct `talosctl` access and PoE/physical recovery ready before starting.

## 0. Preflight

Run from `infra/` on a clean `main` checkout in `nix develop .#cutover` with cluster-admin `KUBECONFIG`, admin `TALOSCONFIG`, and GCP credentials configured.

```sh
C1=<c1-ip>; C2=<c2-ip>; C3=<c3-ip>; W1=<w1-ip>; W2=<w2-ip>; W3=<w3-ip>
CPS="$C1,$C2,$C3"
NODES="$CPS,$W1,$W2,$W3"
K8S_VER=$(jq -r .kubernetes local-talos/versions.json)
PLAN_DIR=$(mktemp -d -t cilium-cutover.XXXXXX) && chmod 700 "$PLAN_DIR"
```

1. **Cluster and recovery readiness:**
   - Confirm all 6 nodes answer: `talosctl -n "$NODES" version --short` and `kubectl get nodes`.
   - Confirm etcd is healthy (3 members, 1 leader, no errors): `talosctl -n "$CPS" etcd status`.
   - Confirm recovery access (PoE power cycle or physical access for `c1–c3`; UART consoles attached if you want Pi kernel logs on a hang).
   - Drain CI / pool runners to 0 and note any running Jobs or pod-network VMs that `cni-pods` will leave alone.
2. **Verify Terraform plans:**
   ```sh
   terraform -chdir=local-talos init -input=false
   terraform -chdir=local-talos plan -detailed-exitcode          # must exit 0 (no diff)
   terraform -chdir=local-talos plan -var cni=cilium            # must update only the 6 talos_machine resources (CNI, proxy, cilium manifest)
   ```
   Stop if either plan shows unexpected changes.
3. **Suspend Flux** so it does not fight pod recreation during the cutover:
   ```sh
   flux suspend kustomization --all -n flux-system
   ```

## 1. Cut over `c1` and migrate pods

1. **Plan `c1` only** (targeted, `-var cni=cilium`) into the private plan directory:
   ```sh
   terraform -chdir=local-talos plan -var cni=cilium \
     -target='module.cluster.talos_machine.controlplane["c1.k8s.kalski.xyz"]' \
     -out="$PLAN_DIR/c1.tfplan"
   ```
   Inspect the plan output and confirm **only** `c1.k8s.kalski.xyz` updates (in CNI, proxy, and the `cilium` inline manifest). Then apply:
   ```sh
   terraform -chdir=local-talos apply "$PLAN_DIR/c1.tfplan"
   ```
2. **Wait for API stability and Cilium agents:**
   - Make no further changes while the API flaps. Roll back (Section 5) if `/readyz` is not continuously healthy for 2 minutes within 10 minutes of applying `c1`, or if etcd loses a member.
   - Wait for `cilium` DaemonSet pods to be Ready on all 6 nodes:
     ```sh
     kubectl -n kube-system rollout status daemonset/cilium --timeout=10m
     ```
3. **Remove Flannel's `cni0` bridge on every node** before recreating pods (prevents Cilium IPAM from handing out the podCIDR's `.1` gateway address). Stop immediately if any node fails:
   ```sh
   (set -euo pipefail
   for n in c1 c2 c3 w1 w2 w3; do
     sed -e "s/NODE_NAME/$n/" -e "s/ACTION_VALUE/cni0/" local-talos/cni0-remove.yaml | kubectl create -f -
     kubectl -n kube-system wait "pod/cni0-remove-$n" --for=jsonpath='{.status.phase}'=Succeeded --timeout=3m
     kubectl -n kube-system logs "cni0-remove-$n"
     kubectl -n kube-system delete "pod/cni0-remove-$n"
   done)
   ```
4. **Recreate pods on Cilium, dispose of report-only pods, then verify endpoints:**
   ```sh
   cni-pods recreate
   ```
   Review any report-only pods printed by `cni-pods recreate`:
   - **Jobs / pods with a controller** that you want recreated: pass `-include namespace/pod,...` (`cni-pods recreate -include ...`) or use their controller's procedure (e.g., pod-network VMs).
   - **Standalone pods** (no controller): do **not** pass `-include` (which only deletes the pod); recreate them from their own manifest if still needed, or delete them if disposable.
   - **Explicitly accepted exceptions** left alone: pass them to `endpoints` with `-allow`:
   ```sh
   cni-pods endpoints   # add -allow namespace/pod,... for any accepted exceptions
   ```

## 2. Apply remaining nodes and prune Flannel

1. **Apply `c2`, `c3`, `w1`, `w2`, `w3` one at a time** with `-var cni=cilium`. For each node (`c2`, `c3` as `controlplane`, then `w1`, `w2`, `w3` as `worker`), run the plan first:
   ```sh
   NODE=c2 KIND=controlplane   # repeat for c3 (controlplane), then w1, w2, w3 (worker)
   terraform -chdir=local-talos plan -var cni=cilium \
     -target="module.cluster.talos_machine.${KIND}[\"${NODE}.k8s.kalski.xyz\"]" \
     -out="$PLAN_DIR/${NODE}.tfplan"
   ```
   Inspect the plan output and confirm **only** `$NODE` updates in CNI/proxy (plus the `cilium` inline manifest on control planes). Then apply and check etcd:
   ```sh
   terraform -chdir=local-talos apply "$PLAN_DIR/${NODE}.tfplan" &&
     talosctl -n "$CPS" etcd status
   ```
   Stop and roll back (Section 5) if any plan/apply fails or `etcd status` shows fewer than 3 members, no shared leader, or any error.
2. **Gate before pruning:** Confirm every control plane read succeeds, renders `99-cilium` with identical manifest body hashes, and no longer renders `05-flannel` or `10-kube-proxy`:
   ```sh
   (set -euo pipefail
   first=""
   for ip in "$C1" "$C2" "$C3"; do
     ids=$(talosctl -n "$ip" get manifests -o json | jq -er .metadata.id)
     if ! grep -qx '99-cilium' <<<"$ids"; then echo "FAIL: $ip lacks 99-cilium" >&2; exit 1; fi
     if grep -qxE '05-flannel|10-kube-proxy' <<<"$ids"; then echo "FAIL: $ip still has flannel/kube-proxy" >&2; exit 1; fi
     spec=$(talosctl -n "$ip" get manifests 99-cilium -o json | jq -er '.spec | select(. != null and . != {})')
     h=$(printf '%s\n' "$spec" | jq -cS . | sha256sum | cut -d' ' -f1)
     echo "$ip 99-cilium $h"
     [ -z "$first" ] && first=$h
     if [ "$h" != "$first" ]; then echo "FAIL: $ip 99-cilium differs" >&2; exit 1; fi
   done)
   ```
3. **Prune Flannel and `kube-proxy`:**
   ```sh
   talosctl -n "$C1" upgrade-k8s --to "$K8S_VER" --dry-run
   # Confirm only kube-flannel and kube-proxy objects are pruned, then run:
   talosctl -n "$C1" upgrade-k8s --to "$K8S_VER"
   ```
   (Re-run if `upgrade-k8s` hits a transient etcd/kubelet timeout.)

## 3. Rolling reboot (all 6 nodes)

Reboot one node at a time to clear remaining Flannel/kube-proxy interfaces and iptables state. Check which control plane holds the API VIP (`talosctl -n "$CPS" get addresses | grep /32`) and which is the etcd leader; if they are the same node, forfeit leadership first (`talosctl -n <ip> etcd forfeit-leadership`).

For each node (`w1`, `w2`, `w3`, then `c1`, `c2`, `c3`), record its pre-reboot `bootID`, cordon it, reboot, wait for Kubernetes to report a **new** `.status.nodeInfo.bootID` with `Ready=True` (so pre-reboot Ready/CNI status cannot pass), then verify the Cilium agent, uncordon, and confirm workloads, etcd, and cluster health before moving to the next node:
```sh
(set -euo pipefail
NODE=<name>; NODE_IP=<node-ip>
before=$(kubectl get node "$NODE" -o jsonpath='{.status.nodeInfo.bootID}')
[ -n "$before" ]
kubectl cordon "$NODE"
talosctl -n "$NODE_IP" reboot --wait
deadline=$(( $(date +%s) + 600 ))
while :; do
  cur=$(kubectl get node "$NODE" -o jsonpath='{.status.nodeInfo.bootID} {.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
  bid=${cur%% *}; rdy=${cur#* }
  if [ -n "$bid" ] && [ "$bid" != "$before" ] && [ "$rdy" = "True" ]; then break; fi
  if [ "$(date +%s)" -ge "$deadline" ]; then echo "FAIL: $NODE did not report a new bootID and Ready=True" >&2; exit 1; fi
  sleep 3
done
kubectl -n kube-system rollout status daemonset/cilium --timeout=5m
kubectl uncordon "$NODE"
cni-pods verify
talosctl -n "$CPS" etcd status
talosctl -n "$C1" health)
```
Verify `etcd status` shows all 3 members healthy, 1 leader, and no errors before moving to the next node.

After all reboots, verify every node's link listing succeeds with no `cni0` or `flannel.1` links left, and that all 6 Cilium agents report `OK`:
```sh
(set -euo pipefail
for ip in "$C1" "$C2" "$C3" "$W1" "$W2" "$W3"; do
  links=$(talosctl -n "$ip" get links -o json | jq -er .metadata.id)
  if [ -z "$links" ]; then echo "FAIL: $ip returned no links" >&2; exit 1; fi
  if grep -qxE 'cni0|flannel\.1' <<<"$links"; then echo "FAIL: $ip still has Flannel link" >&2; exit 1; fi
done
pods=$(kubectl -n kube-system get pods -l k8s-app=cilium -o name)
[ "$(printf '%s\n' "$pods" | grep -c .)" -eq 6 ]
while IFS= read -r p; do
  [ -n "$p" ] || continue
  st=$(kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg status --brief)
  echo "$p: $st"
  if [ "$st" != "OK" ]; then echo "FAIL: $p not OK" >&2; exit 1; fi
done <<<"$pods")
```

## 4. Acceptance and lock-in

1. **Resume Flux** and wait for Kustomizations to reconcile:
   ```sh
   flux resume kustomization --all -n flux-system
   flux get kustomizations -A
   ```
2. **Verify core cluster & workloads:**
   - **Endpoints & health:** `cni-pods endpoints` passes (with `-allow` if any exception remains); `kubectl -n kube-system get pods` healthy (including `cilium-operator` 2/2 and `hubble-relay`).
   - **NetworkPolicy & Hubble:** Fresh probe pod in `agent-sandbox` / `netpol-canary` reaches allowed pod targets, cannot reach denied external addresses, and Hubble shows verdicts (`kubectl -n kube-system port-forward svc/hubble-relay 4245:80` + `hubble observe --verdict DROPPED`).
   - **Kata pod → Service:** Run a Kata pod on `w2` or `w3` and verify it reaches a ClusterIP Service and cluster DNS (confirms `socketLB.hostNamespaceOnly: true`).
   - **Webhooks & aggregated APIs** (host-to-pod paths not covered by the lab):
     ```sh
     kubectl get apiservices | grep -v 'True' || true
     kubectl top nodes
     kubectl -n default apply --dry-run=server -f - <<'EOF'
     apiVersion: cert-manager.io/v1
     kind: Certificate
     metadata: {name: cutover-dry-run}
     spec:
       secretName: cutover-dry-run
       dnsNames: [cutover-dry-run.kube.kalski.xyz]
       issuerRef: {kind: ClusterIssuer, name: letsencrypt}
     ---
     apiVersion: external-secrets.io/v1
     kind: ExternalSecret
     metadata: {name: cutover-dry-run}
     spec:
       secretStoreRef: {kind: ClusterSecretStore, name: gcp-secret-manager}
       target: {name: cutover-dry-run}
       data: [{secretKey: x, remoteRef: {key: local-kubernetes}}]
     EOF
     ```
   - **Ingress & apps:** MetalLB / Traefik endpoints answer; RustFS, private-app / pool runners, and Prometheus targets are healthy.
   - **Pi 5 NICs:** Check `talosctl -n "$CPS" dmesg | grep -i 'TX stall'` for any spike.
3. **Lock in the default and clean up saved plans:** Rebase and merge `#228` (`cni` default → `"cilium"`), pull `main`, confirm `terraform -chdir=local-talos plan` shows no changes, and remove the private plan directory:
   ```sh
   rm -rf "$PLAN_DIR"
   ```

## 5. Rollback

- **Include every attempted node** (including any node whose apply timed out or failed, because Talos may have accepted the config before Terraform errored). Works for `c1` even with the Kubernetes API down, because Terraform talks to `c1`'s Talos API directly.
- For each attempted node one at a time, first plan with `-var cni=flannel` into `$PLAN_DIR`:
  ```sh
  NODE=c1 KIND=controlplane   # repeat for every other attempted node
  terraform -chdir=local-talos plan -var cni=flannel \
    -target="module.cluster.talos_machine.${KIND}[\"${NODE}.k8s.kalski.xyz\"]" \
    -out="$PLAN_DIR/${NODE}-rollback.tfplan"
  ```
- Inspect the plan output:
  - If the plan shows changes reverting only `$NODE` to Flannel/kube-proxy, apply it:
    ```sh
    terraform -chdir=local-talos apply "$PLAN_DIR/${NODE}-rollback.tfplan"
    ```
  - If the plan shows **no changes**, do **not** skip the node on Terraform's output alone—the Talos provider can retain stale state when a node is unreachable or its live config hash cannot be read. Independently verify the node's live Talos configuration is a valid `v1alpha1` config for `klusse`, `$NODE`, and `$KIND` (`controlplane` or `worker`) with Flannel/kube-proxy active (default/omitted values count only after validating the config header):
    ```sh
    (set -euo pipefail
    mc=$(talosctl -n <node-ip> get machineconfig v1alpha1 -o yaml | yq -e '.spec | select(tag == "!!str" and length > 0)')
    printf '%s\n' "$mc" | yq -e "select(di == 0) | .version == \"v1alpha1\" and .machine.type == \"$KIND\" and .machine.network.hostname == \"${NODE}.k8s.kalski.xyz\" and .cluster.clusterName == \"klusse\" and (.cluster.network.cni.name // \"flannel\") == \"flannel\" and (.cluster.proxy.disabled // false) == false" >/dev/null
    echo "$NODE ($KIND): live config verified on flannel")
    ```
    Skip the apply only if that check succeeds (and on control planes, `talosctl -n <node-ip> get manifests -o json | jq -er .metadata.id` also has `05-flannel` and `10-kube-proxy` and not `99-cilium`). If the node is unreachable, recover connectivity first and re-run the plan; if the check fails or still shows Cilium while Terraform reports no changes, stop and resolve state drift before continuing.

Then gate before pruning Cilium:
1. Wait for Kubernetes API recovery (`kubectl get --raw /readyz`) and confirm etcd is healthy (`talosctl -n "$CPS" etcd status`: 3 members, 1 leader, no errors).
2. Confirm all 3 control planes render identical `05-flannel` and `10-kube-proxy` manifests and no `99-cilium`:
   ```sh
   (set -euo pipefail
   first=""
   for ip in "$C1" "$C2" "$C3"; do
     ids=$(talosctl -n "$ip" get manifests -o json | jq -er .metadata.id)
     if ! grep -qx '05-flannel' <<<"$ids"; then echo "FAIL: $ip lacks 05-flannel" >&2; exit 1; fi
     if ! grep -qx '10-kube-proxy' <<<"$ids"; then echo "FAIL: $ip lacks 10-kube-proxy" >&2; exit 1; fi
     if grep -qx '99-cilium' <<<"$ids"; then echo "FAIL: $ip still has 99-cilium" >&2; exit 1; fi
     flannel=$(talosctl -n "$ip" get manifests 05-flannel -o json | jq -er '.spec | select(. != null and . != {})')
     proxy=$(talosctl -n "$ip" get manifests 10-kube-proxy -o json | jq -er '.spec | select(. != null and . != {})')
     h=$(printf '%s\n%s\n' "$(printf '%s\n' "$flannel" | jq -cS .)" "$(printf '%s\n' "$proxy" | jq -cS .)" | sha256sum | cut -d' ' -f1)
     echo "$ip flannel $h"
     [ -z "$first" ] && first=$h
     if [ "$h" != "$first" ]; then echo "FAIL: $ip flannel manifests differ" >&2; exit 1; fi
   done)
   ```
3. Confirm Talos recreated both DaemonSets (`kubectl -n kube-system get ds kube-flannel kube-proxy`).
4. Inspect `talosctl -n "$C1" upgrade-k8s --to "$K8S_VER" --dry-run` and verify **only** Cilium/Hubble objects are pruned (nothing of Flannel or `kube-proxy`), then run `talosctl -n "$C1" upgrade-k8s --to "$K8S_VER"`.
5. Remove any leftover `node.cilium.io/agent-not-ready:NoSchedule` taint from nodes (`kubectl taint nodes --all node.cilium.io/agent-not-ready-`).
6. Rolling reboot every node that ran Cilium (one at a time: record `before=$(kubectl get node "$NODE" -o jsonpath='{.status.nodeInfo.bootID}')`, `kubectl cordon "$NODE"`, `talosctl -n "$NODE_IP" reboot --wait`, wait for Kubernetes to report a new `.status.nodeInfo.bootID` != `$before` with `Ready=True`, confirm its `kube-flannel` pod is Ready, `kubectl uncordon "$NODE"`, and check `etcd status` between control planes; workloads recover only once all affected nodes have rebooted).
7. If any node's Cilium agent was killed and refuses to start pods, inspect/repair `/etc/cni/net.d` with `local-talos/cni-repair.yaml` (`ACTION_VALUE=inspect`, then `repair`).
8. Verify with `cni-pods verify -cni flannel`, resume Flux, remove `$PLAN_DIR` (`rm -rf "$PLAN_DIR"`), and close `#228`.
