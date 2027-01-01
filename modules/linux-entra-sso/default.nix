{ pkgs, ... }:
let
  linux-entra-sso = import ./package.nix { inherit pkgs; };
  chromiumExtensionPolicy = builtins.toJSON {
    ExtensionSettings.jlnfnnolkbjieggibinobhkjdfbpcohn = {
      installation_mode = "normal_installed";
      update_url = "https://clients2.google.com/service/update2/crx";
    };
  };
in
{
  environment.etc."opt/chrome/native-messaging-hosts/linux_entra_sso.json".source =
    "${linux-entra-sso}/etc/opt/chrome/native-messaging-hosts/linux_entra_sso.json";
  # Brave is Chromium-branded, so it reads system native messaging hosts from /etc/chromium.
  environment.etc."chromium/native-messaging-hosts/linux_entra_sso.json".source =
    "${linux-entra-sso}/etc/chromium/native-messaging-hosts/linux_entra_sso.json";

  environment.etc."opt/chrome/policies/managed/linux-entra-sso.json".text = chromiumExtensionPolicy;
  environment.etc."brave/policies/managed/linux-entra-sso.json".text = chromiumExtensionPolicy;
}
