{ nixosConfigLocation }:
{ config, ... }:
{
  # Spaceman writes settings through this symlink.
  home.file."Library/Application Support/Spaceman/config.toml".source =
    config.lib.file.mkOutOfStoreSymlink "${nixosConfigLocation}/config/spaceman/config.toml";
}
