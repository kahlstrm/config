final: prev: {
  t3code = prev.callPackage ../pkgs/t3code.nix { inherit (prev) t3code; };
}
