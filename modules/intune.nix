{ lib, ... }:
{
  services.intune.enable = true;
  # Intune 1.2610.8 needs libfido2, missing from nixpkgs' explicit runtime path.
  nixpkgs.overlays = [
    (final: prev: {
      intune-portal = prev.intune-portal.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          for program in intune-agent intune-portal; do
            patchelf --add-rpath ${lib.makeLibraryPath [ final.libfido2 ]} "$out/bin/$program"
          done
        '';
      });
    })
  ];
  systemd.user.timers.intune-agent.wantedBy = [ "graphical-session.target" ];
  systemd.sockets.intune-daemon.wantedBy = [ "sockets.target" ];
  services.gnome.gnome-keyring.enable = lib.mkForce true;
  # for debugging
  programs.seahorse.enable = true;
}
