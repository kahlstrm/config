{ buildGoModule }:
buildGoModule {
  pname = "radxa-sata-oled";
  version = "1.0.0";
  src = ./oled;
  vendorHash = null;
  env.CGO_ENABLED = "0";
  doCheck = true;
  meta.mainProgram = "radxa-sata-oled";
}
