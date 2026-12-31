{ lib, options, ... }:
{
  imports = [ ./graphical-defaults.nix ];
  # Disable the graphical desktop's implicit speech service and voice data.
  services.speechd.enable = false;

  services.journald =
    if options.services.journald ? settings then
      { settings.Journal.SystemMaxUse = lib.mkDefault "512M"; }
    else
      {
        extraConfig = lib.mkDefault ''
          SystemMaxUse=512M
        '';
      };

  i18n = {
    defaultLocale = "en_US.UTF-8";
  };

  # Skip offline NixOS option manuals and /share/{doc,info} to cut eval and build cost;
  # keep package man pages enabled.
  documentation = {
    nixos.enable = lib.mkDefault false;
    doc.enable = lib.mkDefault false;
    info.enable = lib.mkDefault false;
  };
}
