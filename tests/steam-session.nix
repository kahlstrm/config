{ pkgs }:
let
  steamMachine =
    moduleArgs:
    (import ../modules/steam-machine.nix moduleArgs) {
      inherit pkgs;
      lib = pkgs.lib;
      currentSystemUser = "operator";
      config.users.users.steam-machine.home = "/home/steam-machine";
    };
  adminRules = (steamMachine { adminUsers = [ "operator" ]; }).security.sudo.extraRules;
  virtualDisplayRules =
    (steamMachine {
      adminUsers = [ "operator" ];
      virtualDisplay = {
        connector = "DP-2";
        tvConnector = "HDMI-A-1";
        kvmConnector = "DP-1";
        outputPriority = [
          "DP-2"
          "HDMI-A-1"
          "DP-1"
          "*"
        ];
      };
    }).security.sudo.extraRules;
  fakeSystemd = pkgs.runCommand "steam-session-systemd" { } ''
    mkdir -p "$out/bin"
    for command in systemctl journalctl; do
      cat > "$out/bin/$command" <<'EOF'
    #!${pkgs.runtimeShell}
    printf '%s\n' "$@"
    ${pkgs.coreutils}/bin/env
    EOF
      chmod +x "$out/bin/$command"
    done
  '';
  control = pkgs.callPackage ../modules/steam-session/package.nix { systemd = fakeSystemd; };
  steamDisplay = pkgs.callPackage ../modules/steam-display/package.nix { };
in
assert (steamMachine { }).security.sudo.extraRules == [ ];
assert builtins.length adminRules == 1;
assert (builtins.head adminRules).users == [ "operator" ];
assert (builtins.head adminRules).runAs == "steam-machine";
assert
  (builtins.head adminRules).commands == [
    {
      command = "${pkgs.callPackage ../modules/steam-session/package.nix { }}/bin/steam-session-control";
      options = [
        "NOPASSWD"
        "NOSETENV"
      ];
    }
  ];
assert builtins.length virtualDisplayRules == 2;
assert
  (builtins.elemAt virtualDisplayRules 1).users == [
    "steam-machine"
    "operator"
  ];
assert (builtins.elemAt virtualDisplayRules 1).runAs == "root";
assert
  (builtins.elemAt virtualDisplayRules 1).commands == [
    {
      command = "${steamDisplay}/bin/steam-display-control";
      options = [
        "NOPASSWD"
        "NOSETENV"
      ];
    }
  ];
pkgs.runCommand "steam-session-tests"
  {
    nativeBuildInputs = [
      pkgs.gnugrep
      pkgs.binutils
      pkgs.edid-decode
    ];
  }
  ''
    control=${control}/bin/steam-session-control
    display=${steamDisplay}/bin/steam-display
    displayControl=${steamDisplay}/bin/steam-display-control
    for binary in ${control}/bin/steam-session ${control}/bin/steam-session-control "$display" "$displayControl"; do
      readelf -l "$binary" > headers
      if grep -q 'INTERP' headers; then
        echo "Unexpected dynamic loader in $binary" >&2
        exit 1
      fi
    done

    # Reject malformed or unsafe steam-display-control invocations.
    for arguments in "" "stream" "stream 1920 1080 60" "stream 1920 1080 60 maybe" \
      "stream 1921 1080 60 false" "stream 1920 1080 500 false" "tv extra" "kvm" \
      "kvm-revert" "edid 1920 1080 60 false" "shell"; do
      if $displayControl $arguments > rejected 2>&1; then
        echo "Unexpectedly accepted display-control args: $arguments" >&2
        exit 1
      fi
      grep -q '^Usage:' rejected
    done

    # Validate synthesized EDIDs with edid-decode across SDR, HDR, high-clock, and >4095 widths.
    for spec in "1920 1080 60 false" "3840 2160 60 false" "3840 2160 144 true" \
      "3840 2160 240 false" "3840 2160 240 true" "3024 1964 120 true" "5120 1440 120 false"; do
      read -r w h fps hdr <<< "$spec"
      "$display" edid "$w" "$h" "$fps" "$hdr" > mode.edid
      test "$(wc -c < mode.edid)" -eq 384
      # edid-decode returns non-zero on non-fatal conformance advisories; inspect decoded tables directly.
      edid-decode mode.edid > mode.txt || true
      grep -q "Video Timing Modes Type 7 - Detailed Timings Data Block:" mode.txt
      grep -qE "DTD: +''${w}x''${h} " mode.txt
      if [ "$hdr" = true ]; then
        tag=h
      else
        tag=s
      fi
      grep -q "Display Product Name:.*''${w}x''${h}''${tag}''${fps}" mode.txt
      if grep -q "Vendor-Specific Data Block (HDMI" mode.txt; then
        echo "Unexpected HDMI VSDB in DisplayPort virtual EDID for $spec" >&2
        exit 1
      fi
      if [ "$hdr" = true ]; then
        grep -q "BT2020RGB" mode.txt
        grep -q "SMPTE ST2084" mode.txt
      else
        if grep -q "HDR Static Metadata Data Block" mode.txt; then
          echo "Unexpected HDR metadata in SDR EDID for $spec" >&2
          exit 1
        fi
      fi
    done
    cat > startup.sh <<'EOF'
    echo injected > "$PWD/shell-startup"
    EOF
    for arguments in "" "restart" "restart unknown" "status --help" "shell steam" \
      "stop steam extra" "logs /etc/passwd" "stop wireplumber" \
      "stop pipewire" "stop pipewire-pulse"; do
      if $control $arguments > rejected 2>&1; then
        echo "Unexpectedly accepted: $arguments" >&2
        exit 1
      fi
      grep -q '^Usage:' rejected
    done

    for service in 'steam; touch escaped' '$(touch escaped)' 'steam*' '--all' \
      'steam.service' 'steam sunshine'; do
      if $control status "$service" > rejected 2>&1; then
        echo "Unexpectedly accepted service: $service" >&2
        exit 1
      fi
      grep -q '^Usage:' rejected
    done
    test ! -e escaped

    for action in status stop restart logs; do
      for service in gamescope steam sunshine wireplumber pipewire pipewire-pulse; do
        case "$action:$service" in
          stop:wireplumber|stop:pipewire|stop:pipewire-pulse) continue ;;
        esac
        HOME=/tmp/caller-home BASH_ENV="$PWD/startup.sh" \
          INJECTED=unsafe SYSTEMD_PAGER=/bin/sh $control "$action" "$service" > result
        test ! -e shell-startup
        grep -qx -- '--no-pager' result
        grep -qx 'SYSTEMD_PAGER=cat' result
        grep -qx 'HOME=/home/steam-machine' result
        grep -qx "XDG_RUNTIME_DIR=/run/user/$(id -u)" result
        grep -qx "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus" result
        if grep -q '^INJECTED=' result; then exit 1; fi
        case "$service" in
          gamescope) unit=gamescope-session.service ;;
          steam) unit=steam-launcher.service ;;
          sunshine) unit=sunshine.service ;;
          wireplumber|pipewire|pipewire-pulse) unit="$service.service" ;;
        esac
        case "$action:$service" in
          stop:gamescope|restart:gamescope) unit=gamescope-session.target ;;
        esac
        grep -qx "$unit" result
        if [ "$action" = logs ]; then
          grep -qx -- '--user-unit' result
          grep -qx -- '--lines=100' result
        else
          grep -qx "$action" result
        fi
      done
    done
    touch "$out"
  ''
