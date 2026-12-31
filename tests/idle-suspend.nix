{ pkgs, home }:
let
  idle = home.programs.noctalia.settings.idle;
  suspend = idle.behavior.battery-suspend;
  recorder = pkgs.writeShellScript "record-noctalia" ''
    echo "$*" >> "$XDG_RUNTIME_DIR/requests"
  '';
  source = home.xdg.configFile."systemd/user/idle-suspend.service".source;
  unit = pkgs.runCommand "idle-suspend" { } ''
    mkdir -p "$out/lib/systemd/user"
    substitute ${source} "$out/lib/systemd/user/idle-suspend.service" \
      --replace-fail "${home.programs.noctalia.package}/bin/noctalia" "${recorder}"
  '';
in
assert suspend.enabled && suspend.timeout == 900 && suspend.action == "command";
assert builtins.elem "battery-suspend" idle.behavior_order;
pkgs.testers.runNixOSTest {
  name = "idle-suspend";
  nodes.machine = {
    systemd.packages = [ unit ];
    users.users.operator = {
      isNormalUser = true;
      uid = 1000;
      linger = true;
    };
  };
  testScript = ''
    machine.wait_for_unit("user@1000.service")
    machine.succeed("modprobe test_power ac_online=off usb_online=off battery_status=discharging")
    run = "runuser -u operator -- env XDG_RUNTIME_DIR=/run/user/1000 "
    machine.wait_until_succeeds(run + "systemctl --user cat idle-suspend.service")
    idle_command = run + "${suspend.command}"
    machine.succeed(idle_command)
    requests = "cat /run/user/1000/requests"
    assert machine.succeed(requests).splitlines() == ["msg session lock-and-suspend"]
    machine.succeed("echo on > /sys/module/test_power/parameters/ac_online")
    machine.succeed(idle_command)
    assert machine.succeed(requests).splitlines() == ["msg session lock-and-suspend"]
  '';
}
