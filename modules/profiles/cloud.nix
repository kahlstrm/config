{ pkgs, ... }: {
  environment.systemPackages = with pkgs; [
    awscli2
    google-cloud-sdk
    ssm-session-manager-plugin
    kubectl
    tflint
    tenv
  ];
  environment.variables.TENV_AUTO_INSTALL = "true";
  home-manager.sharedModules = [ ../home-manager/cloud.nix ];
}
