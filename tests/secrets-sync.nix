# End-to-end NixOS VM lab for modules/secrets-sync:
# - host boots with a pre-injected /etc/ssh/ssh_host_ed25519_key (same as bootstrap)
# - clones real SOPS-encrypted files over SSH from gitserver into 0700 root:root
# - unprivileged user (amp) cannot read the checkout or decrypted secrets
# - live rotation updates /run/secrets/* atomically and reloads dependent service
# - offline fallback decrypts from cached checkout when gitserver is unreachable
# - missing file or wrong-key ciphertext fails loudly without wiping live secrets
{ pkgs }:
let
  sshKeys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  hostPrivKey = sshKeys.snakeOilEd25519PrivateKey;
  hostPubKey = sshKeys.snakeOilEd25519PublicKey;
in
pkgs.testers.runNixOSTest {
  name = "secrets-sync";

  nodes.gitserver =
    { pkgs, ... }:
    {
      services.openssh = {
        enable = true;
        hostKeys = [
          {
            type = "ed25519";
            path = "/etc/ssh/ssh_host_ed25519_key";
          }
        ];
      };
      environment.etc."ssh/ssh_host_ed25519_key" = {
        source = hostPrivKey;
        mode = "0600";
      };
      environment.systemPackages = [
        pkgs.git
        pkgs.sops
        pkgs.openssh
      ];
      users.users.git = {
        isNormalUser = true;
        home = "/srv/git";
        createHome = true;
        openssh.authorizedKeys.keys = [ hostPubKey ];
      };
    };

  nodes.host =
    {
      config,
      lib,
      nodes,
      pkgs,
      ...
    }:
    {
      imports = [ ../modules/secrets-sync ];

      networking.extraHosts = "${nodes.gitserver.networking.primaryIPAddress} gitserver";
      programs.ssh.knownHosts."gitserver".publicKey = hostPubKey;

      # Pre-injected host identity, matching fresh-host bootstrap.
      environment.etc."ssh/ssh_host_ed25519_key" = {
        source = hostPrivKey;
        mode = "0600";
      };

      users.users.amp = {
        isNormalUser = true;
      };

      local.secretsSync = {
        enable = true;
        repository = "ssh://git@gitserver/srv/git/secrets.git";
        branch = "main";
        secrets."app-token" = {
          source = "hosts/host/app-token";
          format = "binary";
          reloadUnits = [ "dummy-consumer.service" ];
        };
      };

      # Disable automatic boot start so the test can seed gitserver first, then run sync.
      systemd.services.secrets-sync = {
        wantedBy = lib.mkForce [ ];
        unitConfig.StartLimitIntervalSec = 0;
      };
      systemd.timers.secrets-sync.wantedBy = lib.mkForce [ ];

      # Dummy long-running service that records the decrypted secret on start/reload.
      systemd.services.dummy-consumer = {
        description = "Dummy secret consumer";
        after = [ "secrets-sync.service" ];
        wants = [ "secrets-sync.service" ];
        unitConfig.ConditionPathExists = config.local.secretsSync.secrets."app-token".path;
        serviceConfig = {
          Type = "simple";
          ExecStart = pkgs.writeShellScript "dummy-consumer-start" ''
            cp ${config.local.secretsSync.secrets."app-token".path} /run/dummy-seen
            exec ${pkgs.coreutils}/bin/sleep infinity
          '';
          ExecReload = pkgs.writeShellScript "dummy-consumer-reload" ''
            cp ${config.local.secretsSync.secrets."app-token".path} /run/dummy-seen
            echo reloaded >> /run/dummy-reloads
          '';
        };
      };
    };

  testScript = ''
    start_all()
    gitserver.wait_for_unit("sshd.service")
    host.wait_for_unit("multi-user.target")

    # Seed bare git repo + working clone on gitserver with a real SOPS-encrypted secret.
    gitserver.succeed(
        """
        set -euo pipefail
        git config --global --add safe.directory '*'
        su - git -c 'git init --bare -b main /srv/git/secrets.git'
        git clone /srv/git/secrets.git /tmp/work
        cd /tmp/work
        git config user.email test@example.test
        git config user.name test
        mkdir -p hosts/host
        printf 'secret-v1' > /tmp/plain
        sops --config /dev/null --encrypt --age "${hostPubKey}" --input-type binary --output-type binary /tmp/plain > hosts/host/app-token
        git add .
        git commit -m "seed v1"
        git push origin HEAD:main
        chown -R git:users /srv/git/secrets.git
        """
    )

    # 1. First sync with pre-injected host key + dependent consumer reads plaintext.
    host.succeed("systemctl start secrets-sync.service")
    assert host.succeed("cat /run/secrets/app-token") == "secret-v1"
    assert host.succeed("stat -c '%a %U:%G' /var/lib/secrets-repo").strip() == "700 root:root"
    assert host.succeed("stat -c '%a %U:%G' /run/secrets/app-token").strip() == "400 root:root"

    host.succeed("systemctl start dummy-consumer.service")
    host.wait_until_succeeds("test -f /run/dummy-seen")
    assert host.succeed("cat /run/dummy-seen") == "secret-v1"

    # 2. Unprivileged user (amp) cannot read repo checkout or decrypted secrets.
    host.fail("su - amp -c 'ls /var/lib/secrets-repo'")
    host.fail("su - amp -c 'ls /run/secrets'")
    host.fail("su - amp -c 'cat /run/secrets/app-token'")

    # 3. Unchanged sync does NOT reload dummy-consumer.
    host.succeed("systemctl start secrets-sync.service")
    host.fail("test -f /run/dummy-reloads")

    # 4. Live rotation updates /run/secrets/app-token and reloads dummy-consumer.
    gitserver.succeed(
        """
        cd /tmp/work
        printf 'secret-v2' > /tmp/plain
        sops --config /dev/null --encrypt --age "${hostPubKey}" --input-type binary --output-type binary /tmp/plain > hosts/host/app-token
        git add .
        git commit -m "rotate v2"
        git push origin main
        """
    )
    host.succeed("systemctl start secrets-sync.service")
    assert host.succeed("cat /run/secrets/app-token") == "secret-v2"
    host.wait_until_succeeds("grep -qx secret-v2 /run/dummy-seen")
    assert host.succeed("wc -l < /run/dummy-reloads").strip() == "1"

    # 5. Offline fallback: stop sshd on gitserver, remove /run/secrets/app-token, sync still succeeds from cache.
    gitserver.succeed("systemctl stop sshd.service")
    host.succeed("rm /run/secrets/app-token")
    host.succeed("systemctl start secrets-sync.service")
    assert host.succeed("cat /run/secrets/app-token") == "secret-v2"
    gitserver.succeed("systemctl start sshd.service")
    gitserver.wait_for_unit("sshd.service")

    # 6. Wrong-key ciphertext fails loudly without wiping live /run/secrets/app-token.
    gitserver.succeed(
        """
        ssh-keygen -t ed25519 -N "" -f /tmp/other_key -q
        other_pub=$(cat /tmp/other_key.pub)
        cd /tmp/work
        printf 'secret-wrong' > /tmp/plain
        sops --config /dev/null --encrypt --age "$other_pub" --input-type binary --output-type binary /tmp/plain > hosts/host/app-token
        git add .
        git commit -m "wrong recipient"
        git push origin main
        """
    )
    host.fail("systemctl start secrets-sync.service")
    assert host.succeed("systemctl show -p Result --value secrets-sync.service").strip() == "exit-code"
    assert host.succeed("cat /run/secrets/app-token") == "secret-v2"

    # 7. Missing file fails loudly without wiping live /run/secrets/app-token.
    gitserver.succeed(
        """
        cd /tmp/work
        git rm hosts/host/app-token
        git commit -m "delete secret"
        git push origin main
        """
    )
    host.fail("systemctl start secrets-sync.service")
    assert host.succeed("systemctl show -p Result --value secrets-sync.service").strip() == "exit-code"
    assert host.succeed("cat /run/secrets/app-token") == "secret-v2"
  '';
}
