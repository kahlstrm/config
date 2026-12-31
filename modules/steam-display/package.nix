{
  buildGoModule,
  virtualConnector ? "DP-2",
  tvConnector ? "HDMI-A-1",
  kvmConnector ? "DP-1",
}:
buildGoModule {
  pname = "steam-display";
  version = "1.0.0";
  src = ./.;
  vendorHash = null;
  doCheck = true;
  env.CGO_ENABLED = "0";
  subPackages = [
    "cmd/steam-display"
    "cmd/steam-display-control"
  ];
  checkPhase = ''
    runHook preCheck
    go test -v ./...
    runHook postCheck
  '';
  ldflags = [
    "-s"
    "-w"
    "-X main.virtualConnector=${virtualConnector}"
    "-X main.tvConnector=${tvConnector}"
    "-X main.kvmConnector=${kvmConnector}"
  ];
}
