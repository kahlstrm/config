# Appended to the existing NetBird VM lab. All identities and certificates
# live only in these guests. The HTTP backends return distinct fixture names.
import time


proxy_a.wait_until_succeeds("curl -fsS http://10.1.1.61:8989/ | grep -qi Sonarr", timeout=15)
listeners = proxy_a.succeed("ss -ltnH 'sport = :8989' | awk '{print $4}'").split()
assert listeners == ["10.1.1.61:8989"], listeners


def api_command(path, body=None, method=None):
    url = f"http://poenttoe.kalski.xyz:8080/api/{path}"
    data = "" if body is None else f" -H 'Content-Type: application/json' -d '{json.dumps(body)}'"
    verb = f" -X {method}" if method else ""
    return f"curl -sS --fail-with-body -H 'Authorization: Token {pat}'{verb}{data} {url}"


def proxy_api(path, body=None):
    return api_command(f"reverse-proxies/{path}", body)


def management(path, method="GET", body=None):
    return fake_client.succeed(api_command(path, body, method))


def renew(node, name):
    node.succeed(f"systemctl start acme-order-renew-{name}.example.test.service")
    serial = node.succeed(
        f"openssl x509 -in /var/lib/acme/{name}.example.test/fullchain.pem -serial -noout"
    ).strip()
    assert serial.startswith("serial=")
    return serial


def provision(node, name):
    response = fake_client.succeed(proxy_api("proxy-tokens", {"name": name}))
    record = json.loads(response)
    token = record["plain_token"]
    node.succeed(f"umask 077 && echo NB_PROXY_TOKEN={token} > /run/proxy.env")
    return record["id"]


def register(node, name):
    token_id = provision(node, name)
    node.succeed(f"cat <<'EOF' > /run/management.crt\n{caddy_ca}\nEOF")
    renew(node, name)
    node.succeed("systemctl start proxy")
    fake_client.wait_until_succeeds(
        proxy_api("clusters") + f""" | jq -e '.[] | select(.address == "{name}.example.test" and .online and .private)'""",
        timeout=30,
    )
    return token_id


def publish(name, ip, label, group=None, *, port=None):
    cluster = f"{name}.example.test"
    host = f"{label}.{cluster}"
    service = {
        "name": f"{label}-{name}", "domain": host, "enabled": True, "mode": "http",
        "private": group is not None,
        "targets": [{
            "target_type": "cluster", "target_id": cluster, "protocol": "http",
            "host": ip, "port": port or (9099 if group else 9100), "enabled": True,
            "options": {"direct_upstream": True},
        }],
    }
    if group:
        service["access_groups"] = [group_ids[group]]
    elif label == "login":
        service["auth"] = {"bearer_auth": {"enabled": True}}
    elif label != "jellyfin":
        # Exercise the same header policy on LAN and mesh.
        service["auth"] = {"header_auths": [
            {"header": "X-Lab", "value": "fixture-only", "enabled": True}
        ]}
    fake_client.succeed(proxy_api("services", service))
    return host


def status_code(client, request):
    return client.succeed(request + " -o /dev/null -w '%{http_code}'").strip()


def shared_request(curl, host, address):
    # Simulate split DNS, retaining normal TLS hostname verification.
    return f"{curl} --resolve {host}:443:{address} https://{host}/"


def check_host(node, name, suffix, group, peer, other):
    ip = f"10.1.1.{suffix}"

    mesh = publish(name, ip, "mesh", group)
    shared = publish(name, ip, "shared")
    curl = "curl -sS --max-time 4 --cacert /run/lab-ca.crt"
    expected = f" -f -H 'X-Lab: fixture-only' | grep -qx lan-{name}"
    lan = shared_request(curl, shared, ip)
    fake_lanhost.wait_until_succeeds(lan + expected, timeout=40)
    mesh_check = f"{curl} -f https://{mesh}/ | grep -qx {name}"
    peer.wait_until_succeeds(mesh_check, timeout=60)
    overlay = peer.succeed(f"getent ahostsv4 {mesh} | head -1").split()[0]
    wait_direct(peer, overlay, mesh_check)
    via_peer = shared_request(curl, shared, overlay)
    peer.succeed(via_peer + expected)
    for client, request in [(fake_lanhost, lan), (peer, via_peer)]:
        assert status_code(client, request + " -H 'X-Lab: wrong'") == "401"

    # The ordinary listener must never serve the mesh-only hostname.
    assert status_code(fake_lanhost, shared_request(curl, mesh, ip)) == "404"
    for port in (9099, 9100):
        fake_lanhost.fail(f"curl -fsS --max-time 2 http://{ip}:{port}/")
    wan = shared_request(curl, shared, f"192.0.2.{suffix}")
    fake_client.fail(wan + " -H 'X-Lab: fixture-only'")
    print(f"{name} passed direct mesh, shared LAN/mesh authentication and WAN checks")
    return mesh_check, lan + expected, shared_request(curl, mesh, overlay)


acme.wait_for_open_port(443)
acme.wait_for_open_port(53)
ca = proxy_a.succeed("curl -fsS https://acme.test:15000/roots/0")
for client in [fake_admin, fake_media, fake_lanhost, fake_client, fake_tv]:
    client.succeed(f"cat <<'EOF' > /run/lab-ca.crt\n{ca}\nEOF")

# The validation resolver delegates a distinct DNS-01 subtree to each host.
# Identical owner records relative to each subtree must stay independent.
for node, name in [(proxy_a, "alpha"), (proxy_b, "beta")]:
    node.wait_for_open_port(8055)
    node.succeed(
        "curl -fsS http://127.0.0.1:8055/set-txt -d "
        f"""'{{"host":"lab._acme-challenge.{name}.example.test.","value":"{name}"}}'"""
    )
for name in ["alpha", "beta"]:
    txt = acme.succeed(f"dig +short @127.0.0.1 TXT lab._acme-challenge.{name}.example.test")
    assert txt.strip() == f'"{name}"', txt
print("delegated TXT records verified")

# The embedded provider and the RP both use the same test issuer.
fake_poenttoe.succeed(f"cat <<'EOF' > /run/lab-issuer.crt\n{caddy_ca}\nEOF")
fake_poenttoe.succeed("systemctl restart netbird-server")
fake_client.wait_until_succeeds(proxy_api("clusters"), timeout=30)

proxy_a.wait_until_succeeds("curl -fsS http://127.0.0.1:8096/Startup/User >/dev/null", timeout=45)
proxy_a.succeed("sh /etc/setup-media")
alpha_token_id = register(proxy_a, "alpha")
register(proxy_b, "beta")
admin_mesh, alpha_lan, alpha_denied = check_host(proxy_a, "alpha", "61", "admin", fake_admin, fake_media)
media_mesh, beta_lan, beta_denied = check_host(proxy_b, "beta", "62", "media", fake_media, fake_admin)

# Use a disposable service group so membership can change without
# disconnecting the admin peer from its other services.
admin_peer, = [peer for peer in json.loads(management("peers")) if peer["ip"] == admin_nb_ip]
membership = {"name": "lab-sonarr", "peers": [admin_peer["id"]]}
group_ids["lab-sonarr"] = json.loads(management("groups", "POST", membership))["id"]
sonarr_host = publish("alpha", "10.1.1.61", "sonarr", "lab-sonarr", port=8989)
sonarr_curl = "curl -sS --max-time 4 --cacert /run/lab-ca.crt"
sonarr_ui = f"{sonarr_curl} -f https://{sonarr_host}/ | grep -qi Sonarr"
first_check = time.monotonic()
fake_admin.wait_until_succeeds(sonarr_ui, timeout=40)
first_success = time.monotonic()
sonarr_ip = fake_admin.succeed(f"getent ahostsv4 {sonarr_host}").split()[0]
wait_direct(fake_admin, sonarr_ip, sonarr_ui)
assert status_code(fake_admin, f"{sonarr_curl} https://{sonarr_host}/") == "200"
fake_media.fail(shared_request(sonarr_curl, sonarr_host, sonarr_ip) + " -f")
for guest in (fake_lanhost, fake_tv):
    assert status_code(guest, shared_request(sonarr_curl, sonarr_host, "10.1.1.61")) == "404"
    guest.fail("curl --max-time 3 http://10.1.1.61:8989/")
print("Sonarr lab: admin UI allowed, media and LAN excluded, firewalled origin")

# Observe the proxy headers separately from Sonarr's external auth mode.
identity_host = publish("alpha", "10.1.1.61", "identity", "admin", port=9100)
identity_url = f"{sonarr_curl} -f https://{identity_host}/identity"
fake_admin.wait_until_succeeds(identity_url, timeout=30)
identity = json.loads(fake_admin.succeed(identity_url))
print(f"identity lab: {identity}")
assert identity["user"] == admin_peer["name"], identity
assert {"admin", "lab-sonarr"} <= set(identity["groups"].split(",")), identity

# Keep the same address during withdrawal to distinguish the policy
# decision from a DNS change. The independent admin service stays up.
group_path = "groups/" + group_ids["lab-sonarr"]
pinned = shared_request(sonarr_curl, sonarr_host, sonarr_ip)


def set_membership(enabled):
    desired = membership["peers"] if enabled else []
    management(group_path, "PUT", dict(membership, peers=desired))
    actual = json.loads(management(group_path))
    assert {peer["id"] for peer in actual.get("peers") or []} == set(desired)


process_start = "systemctl show -p ExecMainStartTimestampMonotonic --value"
proxy_start = proxy_a.succeed(process_start + " proxy")
management_start = fake_poenttoe.succeed(process_start + " netbird-server")
set_membership(False)
removed_at = time.monotonic()
print(f"revocation timing: group removal confirmed {removed_at - first_success:.2f}s after first success")


def observe_membership(phase):
    status = status_code(fake_admin, pinned)
    elapsed = time.monotonic() - removed_at
    print(f"membership lab: {phase} HTTP {status} after {elapsed:.1f}s")
    return status


# Record warm decisions separately. A later cold denial cannot prove
# that the running proxy withdrew access promptly.
assert observe_membership("immediate") == "200"

# The TV has ordinary LAN DNS and no NetBird client. Check an actual
# range response, then deny the other proxy and the origin port.
tv_request = "curl -sS --max-time 4 --cacert /run/lab-ca.crt https://shared.alpha.example.test/media"
tv_stream = tv_request + " -f -H 'X-Lab: fixture-only' -r 3-7 | grep -qx 34567"
fake_tv.wait_until_succeeds(tv_stream, timeout=30)
fake_tv.fail("curl --max-time 3 http://10.1.1.61:9100/")
beta_drops = "nft list chain inet media forward | grep '10.1.1.62.*counter packets'"
fake_lanhost.succeed(beta_drops + " | grep -q 'packets 0 '")
fake_tv.fail("curl -ksS --max-time 3 https://10.1.1.62/")
fake_lanhost.succeed(beta_drops + " | grep -Eq 'packets [1-9][0-9]* '")
assert status_code(fake_tv, tv_request) == "401"

jellyfin_host = publish("alpha", "10.1.1.61", "jellyfin", port=8096)
jellyfin_ready = (
    "curl -fsS --max-time 4 --cacert /run/lab-ca.crt "
    "https://jellyfin.alpha.example.test/System/Info/Public | grep -q Jellyfin"
)
fake_tv.wait_until_succeeds(jellyfin_ready, timeout=30)
player = f"sh /etc/player https://{jellyfin_host}"
print(fake_tv.succeed(player + " tv"))
# Pin the shared hostname to the authenticated peer's overlay address.
alpha_ip = fake_admin.succeed("getent ahostsv4 mesh.alpha.example.test").split()[0]
fake_admin.wait_until_succeeds(
    f"curl -fsS --max-time 4 --cacert /run/lab-ca.crt --resolve {jellyfin_host}:443:{alpha_ip} "
    f"https://{jellyfin_host}/System/Info/Public | grep -q Jellyfin",
    timeout=25,
)
print(fake_admin.succeed(f"{player} mesh {alpha_ip}"))
fake_lanhost.fail("curl --max-time 3 http://10.1.1.61:8096/health")
fake_tv.fail("curl --max-time 3 http://10.1.1.61:8096/health")

# Both clients have demonstrated working overlay HTTPS before these denials.
fake_media.fail(alpha_denied + " -f")
fake_admin.fail(beta_denied + " -f")

print(fake_lanhost.succeed("sh /etc/lab-client"))
publish("alpha", "10.1.1.61", "login")
proxy_b.succeed(f"cat <<'EOF' > /run/lab-trust.crt\n{ca}\n{caddy_ca}\nEOF")
proxy_b.wait_until_succeeds(
    "curl -sS --cacert /run/lab-trust.crt -o /dev/null -w '%{http_code}' https://login.alpha.example.test/ | grep -qx 302",
    timeout=25,
)
print(proxy_b.succeed("sh /etc/lab-client"))

# Match the certificate served by each listener to the new DNS-01 order.
pid = "systemctl show proxy --property MainPID --value"
before = proxy_a.succeed(pid)
old = proxy_a.succeed("openssl x509 -in /var/lib/acme/alpha.example.test/fullchain.pem -serial -noout").strip()
new = renew(proxy_a, "alpha")
assert new != old, "ACME did not replace the certificate"
for client, endpoint, host in [
    (fake_lanhost, "10.1.1.61", "shared.alpha.example.test"),
    (fake_admin, "mesh.alpha.example.test", "mesh.alpha.example.test"),
]:
    client.wait_until_succeeds(
        f"openssl s_client -connect {endpoint}:443 -servername {host} </dev/null 2>/dev/null "
        f"| openssl x509 -serial -noout | grep -Fx '{new}'", timeout=30
    )
fake_lanhost.succeed(alpha_lan)
fake_admin.succeed(admin_mesh)
assert proxy_a.succeed(pid) == before
print("DNS-01 certificate renewed and reloaded without restarting proxy")

# Use a fresh domain so its first request cannot have a cached authorization.
cold = publish("alpha", "10.1.1.61", "cold", "admin")
fake_admin.wait_until_succeeds(f"getent ahostsv4 {cold}", timeout=30)
cold_request = f"curl -sS --max-time 8 --cacert /run/lab-ca.crt https://{cold}/"
# Measure a warm decision without restarting either process. A failure to
# resolve, connect or reach management must not count as a denial.
assert observe_membership("warm before expiry") == "200"
fake_admin.wait_until_succeeds(
    pinned + " -o /dev/null -w '%{http_code}' | grep -qx 403", timeout=330
)
denied_at = time.monotonic()
print(f"revocation timing: HTTP 403 after {denied_at - removed_at:.2f}s, "
      f"first authorization age {denied_at - first_success:.2f}–{denied_at - first_check:.2f}s")
# Validation occurs during the first successful request. Allow two
# seconds for clock skew and fifteen for VM scheduling and retries.
assert first_check + 298 <= denied_at <= first_success + 315
assert observe_membership("confirmed warm denial") == "403"
# Both older authorizations can have expired during the timing check.
# Establish fresh positive controls before isolating management.
fake_admin.succeed(admin_mesh)
fake_media.succeed(media_mesh)
assert proxy_a.succeed(process_start + " proxy") == proxy_start
assert fake_poenttoe.succeed(process_start + " netbird-server") == management_start
print("revocation timing: same proxy and management processes, admin control reachable")
fake_poenttoe.succeed("systemctl stop netbird-server.service")
fake_lanhost.succeed(alpha_lan)
fake_admin.succeed(admin_mesh)
fake_media.succeed(media_mesh)
status = status_code(fake_admin, cold_request)
print(f"previously unseen private hostname while management is stopped: {status}")
assert status == "503"
# A cold proxy process has certificates and a healthy backend but no mappings.
proxy_a.succeed("systemctl restart proxy")
proxy_a.wait_for_open_port(443)
proxy_a.succeed("curl -fsS http://10.1.1.61:9100/ | grep -qx lan-alpha")
request = shared_request("curl -sS --max-time 4 --cacert /run/lab-ca.crt", "shared.alpha.example.test", "10.1.1.61")
authorized = request + " -H 'X-Lab: fixture-only'"
assert status_code(fake_lanhost, authorized) == "404"
assert status_code(fake_tv, tv_request + " -H 'X-Lab: fixture-only'") == "404"
fake_lanhost.succeed(beta_lan)
print("cold LAN route unavailable, warm control still served")
fake_poenttoe.succeed("systemctl start netbird-server.service")
fake_lanhost.wait_until_succeeds(alpha_lan, timeout=60)
fake_admin.wait_until_succeeds(cold_request + " -f | grep -qx alpha", timeout=100)
print("new private authorization recovered")

# Test the reloaded policy independently of the DNS record. The control
# above reaches the same proxy from the same peer over the same tunnel.
# The embedded proxy can receive a new overlay IP on restart.
current_ip = fake_admin.succeed(f"getent ahostsv4 {cold}").split()[0]
pinned = shared_request(sonarr_curl, sonarr_host, current_ip)
assert observe_membership("after management and proxy restart") == "403"
set_membership(True)

# Revoke the lab registration through the account API, leaving beta running.
started = time.monotonic()
fake_client.succeed(proxy_api(f"proxy-tokens/{alpha_token_id}") + " -X DELETE")
fake_client.succeed(proxy_api("proxy-tokens") + f""" | jq -e '.[] | select(.id == "{alpha_token_id}" and .revoked)'""")
proxy_a.wait_until_succeeds(
    "journalctl -u proxy --no-pager | grep 'Unauthenticated.*token expired or revoked' >/dev/null",
    timeout=85,
)
print(f"registration rejected after {time.monotonic() - started:.1f}s")
fake_lanhost.succeed(beta_lan)
revoked_status = status_code(fake_lanhost, authorized)
print(f"LAN HTTP status after registration disconnect: {revoked_status}")
# Record the active listener independently. A control-plane refusal alone
# cannot establish whether an already loaded route has stopped serving.
assert revoked_status in ("200", "404", "503"), revoked_status
assert status_code(fake_lanhost, request + " -H 'X-Lab: wrong'") in ("401", "404", "503")
proxy_a.succeed("systemctl stop proxy")
replacement_id = provision(proxy_a, "alpha-replacement")
assert replacement_id != alpha_token_id
proxy_a.succeed("systemctl start proxy")
fake_lanhost.wait_until_succeeds(alpha_lan, timeout=60)
fake_admin.wait_until_succeeds(admin_mesh, timeout=100)
fake_media.succeed(media_mesh)
fake_admin.wait_until_succeeds(sonarr_ui, timeout=60)
print("membership lab: access restored after regrant and proxy replacement")
print("replacement registration restored service, independent cluster still available")

# Simulate losing the WAN at home. No existing proxy connection or cached
# in-memory mapping may carry the request across the restart.
fake_tv.succeed(tv_stream)
for guest in [proxy_a, fake_poenttoe]:
    guest.succeed("ip link set eth1 down")
    guest.fail("ip route get 192.0.2.63")
proxy_a.succeed("getent ahostsv4 netbird.kalski.xyz | grep -F '10.1.1.60 '")
proxy_a.succeed("systemctl restart proxy")
fake_tv.wait_until_succeeds(tv_stream, timeout=45)
fake_lanhost.succeed(alpha_lan)
assert status_code(fake_lanhost, request + " -H 'X-Lab: wrong'") == "401"
print(fake_tv.succeed(player + " tv"))
print("home primary restored the cold LAN route with WAN disconnected")
