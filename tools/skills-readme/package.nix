{ buildGoModule }:
buildGoModule {
  pname = "skills-readme";
  version = "1.0.0";
  src = ./.;
  vendorHash = null;
  env.CGO_ENABLED = "0";
  doCheck = true;
}
