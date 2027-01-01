{
  pkgs,
  ...
}:
{
  programs.zsh.shellAliases = {
    ghb = "gh browse";
    ghco = "gh pr checkout";
    ghprv = "gh pr view --web";
    copilot = "gh copilot";
  };
  programs.zsh.initContent = ''
    ghrl(){
      if [ -z "$1" ]; then
        echo 'Please provide github username'
        return
      fi
      if [ -z "$2" ] ; then
        gh repo list $1 -L 9999 --json name -q '.[].name'
        return
      fi
      gh repo list $1 -L 9999 --json name -q '.[].name' | grep $2
    }
  '';

  programs.gh = {
    enable = true;
    extensions = import ../../lib/gh-extensions.nix pkgs;
    # git has no credential helper configured; keep it that way
    gitCredentialHelper.enable = false;
  };
}
