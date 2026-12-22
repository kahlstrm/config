{ config, inputs, ... }:
{
  imports = [
    ../modules/agents/environment
    ../modules/agent-kubernetes
    ../modules/agent-talos
    ../modules/agents/vm/guest.nix
    ../modules/amp-runner.nix
    inputs.microvm.nixosModules.microvm
    inputs.agenix.nixosModules.default
  ];
  nixpkgs = {
    config.allowUnfree = true;
    overlays = [ inputs.microvm.overlays.default ];
  };
  local.agentEnvironment = {
    authorizedKeys = (import ../lib/ssh-keys.nix).administrators;
    revision = inputs.self.rev or "dirty";
    coAuthor = "Kalle Ahlström <kalle.ahlstrom@iki.fi>";
    deploy = {
      enable = true;
      configuration = "agents";
      bootMode = "host";
    };
  };
  microvm.vcpu = config.local.agentVM.settings.cores;
  microvm.mem = config.local.agentVM.settings.memoryMiB;
  local.agentVM = {
    name = "agents";
    settings = import ../modules/agents/vm/settings.nix;
    passwordlessSudo = true;
    diskDirectory = "/mnt/agents";
    volumeSizes = {
      home = 260 * 1024;
      var = 8 * 1024;
      nix = 32 * 1024;
    };
  };
  age.secrets.agent-github-app = {
    file = ../secrets/agent-github-app.age;
    owner = "agent";
  };
  local.agentGithub = {
    enable = true;
    app = {
      id = "5243823";
      installationId = "169415746";
      keyFile = config.age.secrets.agent-github-app.path;
    };
  };
}
