let
  keys = import ../lib/ssh-keys.nix;
  rule = {
    path_regex = "infra/local-kubernetes/.+\\.sops\\.yaml$";
    encrypted_regex = "^(data|stringData)$";
    key_groups = [
      {
        age = [
          keys.recovery
          keys.kubernetes.klusse
        ];
      }
    ];
  };
  valid = config: config == { creation_rules = [ rule ]; };
  config = builtins.fromJSON (builtins.readFile ../.sops.yaml);
in
assert
  valid config
  || throw "Check the Kubernetes SOPS rule and public recipients against lib/ssh-keys.nix";
true
