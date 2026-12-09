# Adapts the macOS example to a GitHub runner's logged-in user with offline installers.
port:
{ pkgs, lib, ... }:
{
  local.agentEnvironment = {
    user = "runner";
    t3Port = port;
    toolInstallers = import ./agent-tool-installers.nix { inherit pkgs lib; };
  };
  # Matches the 6 build users install-nix-action creates, avoiding 26 dscl calls on activation.
  nix.nrBuildUsers = 6;
  # Matches tests/agent-guest.nix so the intentional first-run opencode failure retries at once.
  launchd.user.agents.agent-tools.serviceConfig.ThrottleInterval = lib.mkForce 1;
}
