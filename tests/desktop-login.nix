{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "desktop-login";
  globalTimeout = 150;
  nodes.machine = {
    imports = [
      (import ../lib/home-manager.nix {
        home-manager = inputs.home-manager-unstable-nixos.nixosModules;
        specialArgs.flakeRoot = ../.;
      })
      ../modules/nixos/base.nix
      ../modules/nixos/graphical-defaults.nix
      ../modules/hyprland-session.nix
      ../modules/fingerprint.nix
    ];
    _module.args = {
      currentSystemUser = "alice";
    };
    virtualisation = {
      memorySize = 4096;
      cores = 4;
    };
    environment.sessionVariables = {
      WLR_RENDERER_ALLOW_SOFTWARE = "1";
      LIBGL_ALWAYS_SOFTWARE = "1";
    };
    environment.systemPackages = [ pkgs.libsecret ];
    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      initialPassword = "testpass";
    };
    home-manager.users.alice.home.stateVersion = "26.05";
    system.stateVersion = "26.05";
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("greetd.service")
    # The greeter logs this after presenting its first frame.
    machine.wait_until_succeeds("journalctl -b --grep='[g]reeter initialized' --quiet", timeout=40)
    machine.send_chars("testpass\n")

    user = "runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/1000 "
    machine.wait_until_succeeds(user + "systemctl --user is-active noctalia.service", timeout=35)
    # PAM can log under the newly opened session instead of greetd.service.
    machine.succeed("journalctl -b --grep='[g]kr-pam: .*unlocked keyring' --quiet")
    # An application must be able to use the keyring without another prompt.
    machine.succeed("echo sample | " + user + "timeout 10 secret-tool store --label=probe fixture bench")
    assert machine.succeed(user + "timeout 10 secret-tool lookup fixture bench").strip() == "sample"
  '';
}
