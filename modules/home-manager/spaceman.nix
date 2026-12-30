{ nixosConfigLocation }:
{
  config,
  useOutOfStoreSymlink,
  flakeRoot,
  ...
}:
{
  # Out-of-store symlink so Spaceman's Settings UI can save changes directly
  # (Spaceman follows symlinks when writing config.toml).
  home.file."Library/Application Support/Spaceman/config.toml".source =
    if useOutOfStoreSymlink then
      config.lib.file.mkOutOfStoreSymlink "${nixosConfigLocation}/config/spaceman/config.toml"
    else
      (flakeRoot + /config/spaceman/config.toml);
}
