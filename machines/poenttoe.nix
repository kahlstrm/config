{
  currentSystemUser,
  config,
  lib,
  ...
}:
let
  # stationary's wg-outer public key from `infra/local-networking`.
  stationaryOuterPublicKey = "TqgjmGGHGNOT+FJX+s2ZOaTHpNjw9mMcB9rY2iR/0CU=";
in
{
  imports = [
    ./hardware/poenttoe.nix
    ../modules/headscale
    ../modules/ops-deploy.nix
    ../modules/backup.nix
    ../modules/backup-credentials.nix
  ];
  # Headscale's database and keys (modules/backup.nix). poenttoe cannot reach zima, so it backs
  # up off-site only, once its credentials are installed, and zima copies the snapshots down.
  local.backup = {
    enable = true;
    toZima = false;
    paths = [
      "/var/lib/headscale"
      "/var/lib/wireguard"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_rsa_key"
    ];
  };

  networking.hostName = "poenttoe";

  # OpenSSH for remote administration (public :22 is closed on the Hetzner firewall
  # outside BOOTSTRAP; key-only over SSH while keeping local password for console recovery).
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # Zero-trust Layer 1 WireGuard UDP relay: stationary dials out on wg-outer (51820),
  # and poenttoe forwards UDP 51822 via DNAT+MASQUERADE without holding inner WG keys.
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
  networking.firewall = {
    checkReversePath = "loose";
    allowedUDPPorts = [
      51820
      51822
    ];
    interfaces.wg-outer.allowedTCPPorts = [ 22 ];
    extraCommands = ''
      iptables -P FORWARD DROP
      iptables -t nat -N wg-relay-pre 2>/dev/null || iptables -t nat -F wg-relay-pre
      iptables -t nat -C PREROUTING -j wg-relay-pre 2>/dev/null || iptables -t nat -A PREROUTING -j wg-relay-pre
      iptables -t nat -A wg-relay-pre ! -i wg-outer -p udp --dport 51822 -j DNAT --to-destination 10.255.254.1:51822

      iptables -t nat -N wg-relay-post 2>/dev/null || iptables -t nat -F wg-relay-post
      iptables -t nat -C POSTROUTING -j wg-relay-post 2>/dev/null || iptables -t nat -A POSTROUTING -j wg-relay-post
      iptables -t nat -A wg-relay-post -o wg-outer -p udp -d 10.255.254.1 --dport 51822 -j MASQUERADE

      iptables -N wg-relay-fwd 2>/dev/null || iptables -F wg-relay-fwd
      iptables -C FORWARD -j wg-relay-fwd 2>/dev/null || iptables -A FORWARD -j wg-relay-fwd
      iptables -A wg-relay-fwd ! -i wg-outer -o wg-outer -p udp -d 10.255.254.1 --dport 51822 -j ACCEPT
      iptables -A wg-relay-fwd -i wg-outer ! -o wg-outer -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    '';
    extraStopCommands = ''
      iptables -t nat -D PREROUTING -j wg-relay-pre 2>/dev/null || true
      iptables -t nat -F wg-relay-pre 2>/dev/null || true
      iptables -t nat -X wg-relay-pre 2>/dev/null || true

      iptables -t nat -D POSTROUTING -j wg-relay-post 2>/dev/null || true
      iptables -t nat -F wg-relay-post 2>/dev/null || true
      iptables -t nat -X wg-relay-post 2>/dev/null || true

      iptables -D FORWARD -j wg-relay-fwd 2>/dev/null || true
      iptables -F wg-relay-fwd 2>/dev/null || true
      iptables -X wg-relay-fwd 2>/dev/null || true
    '';
  };

  networking.wireguard.interfaces.wg-outer = {
    ips = [ "10.255.254.2/30" ];
    listenPort = 51820;
    privateKeyFile = "/var/lib/wireguard/wg-outer.key";
    generatePrivateKeyFile = true;
    peers = lib.optional (stationaryOuterPublicKey != null) {
      publicKey = stationaryOuterPublicKey;
      allowedIPs = [ "10.255.254.1/32" ];
    };
  };
  local.opsDeploy.enable = true;
  services.iperf3.enable = true;
  services.iperf3.openFirewall = true;

  networking.firewall.allowedTCPPorts = [ 5202 ];
  systemd.services.iperf3-upload = {
    description = "iperf3 upload test endpoint";
    inherit (config.systemd.services.iperf3) after wantedBy;
    serviceConfig = config.systemd.services.iperf3.serviceConfig // {
      ExecStart = "${config.services.iperf3.package}/bin/iperf3 --server --port 5202";
    };
  };

  # Match infected config defaults
  boot.tmp.cleanOnBoot = true;
  zramSwap.enable = true;

  # ZeroTier
  services.zerotierone.enable = true;

  # Set your time zone.
  time.timeZone = "UTC";

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    description = "Kalle Ahlstrom";
    extraGroups = [
      "wheel"
    ];
  };

  system.stateVersion = "23.11";
}
