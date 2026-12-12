{
  pkgs ? import <nixpkgs> { },
}:
# https://github.com/ohmyzsh/ohmyzsh/wiki/Customization
let
in
{
  out = pkgs.stdenv.mkDerivation {
    name = "zsh-customs";

    src = ./.;

    nativeBuildInputs = [ pkgs.zsh ];
    phases = [ "buildPhase" ];
    buildPhase = ''
      mkdir -p $out/themes
      cp $src/af-magic-customized.zsh-theme $out/themes/af-magic-customized.zsh-theme

      mkdir -p $out/plugins/git-extended $out/plugins/docker-aliases
      zsh -c "
        source ${pkgs.oh-my-zsh}/share/oh-my-zsh/plugins/git/git.plugin.zsh
        source $src/create-extended-git.zsh > $out/plugins/git-extended/git-extended.plugin.zsh
      "
      # Extract static docker aliases without the plugin's per-shell background completion fork.
      grep '^alias ' ${pkgs.oh-my-zsh}/share/oh-my-zsh/plugins/docker/docker.plugin.zsh \
        > $out/plugins/docker-aliases/docker-aliases.plugin.zsh
      grep -Fq "alias dps='docker ps'" $out/plugins/docker-aliases/docker-aliases.plugin.zsh

      # Copy modern Cobra `__complete` docker completion without pulling docker-client into runtime closure.
      mkdir -p $out/completions
      cp ${pkgs.docker-client}/share/zsh/site-functions/_docker $out/completions/_docker
      grep -Fq '__complete' $out/completions/_docker
    '';
  };
  plugins = [
    "git-extended"
    "docker-aliases"
  ];
  theme = "af-magic-customized";
}
