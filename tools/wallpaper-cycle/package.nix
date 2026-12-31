{ buildGoModule }:
buildGoModule {
  pname = "wallpaper-cycle";
  version = "1.0.0";
  src = ./.;
  vendorHash = null;
  env.CGO_ENABLED = "0";
  doCheck = true;
}
