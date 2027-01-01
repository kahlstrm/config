{
  ...
}:
{
  programs.btop = {
    enable = true;
    package = null; # The system profile supplies the host-specific binary.
    # https://github.com/aristocratos/btop?tab=readme-ov-file#btopconf-auto-generated-if-not-found
    settings = {
      vim_keys = true;
      update_ms = 200;
    };
  };
}
