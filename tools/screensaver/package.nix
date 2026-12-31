{
  buildGoModule,
  ttfxBin ? "",
  bannerFile ? "",
}:
buildGoModule {
  pname = "screensaver";
  version = "1.0.0";
  src = ./.;
  vendorHash = null;
  env.CGO_ENABLED = "0";
  ldflags = [
    "-s"
    "-w"
    "-X main.defaultTTFX=${ttfxBin}"
    "-X main.defaultBanner=${bannerFile}"
  ];
  doCheck = true;
}
