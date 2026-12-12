{ buildGoModule }:
buildGoModule {
  pname = "secrets-sync";
  version = "1.0.0";
  src = ./src;
  vendorHash = null;
  env.CGO_ENABLED = "0";
  doCheck = true;
  meta.mainProgram = "secrets-sync";
}
