{
  port,
  slicerPort,
  failureDetectionPort,
}:
{ lib, pkgs, ... }:

let
  dataDir = "/var/lib/bambuddy";
  bambuddyVersion = pkgs.bambuddy.version;
  obicoRevision = "49c0bc7001a3fd8d56297fc3032ba287bfe1d50b";
  obicoMlImageDigest = "sha256:bf43e7c6b7c1eece29290a24d07a66c1be173bddcba6a6ffed494e5b0cdce0e6";
  slicerImageDigests = {
    "1.3.2" = "sha256:c28c16d9e11e5d7c326e05f4fb30838e2d918e6a3c301feedbb321b56bcbf647";
  };
  slicerImageDigest =
    slicerImageDigests.${bambuddyVersion}
      or (throw "No Bambu Studio API sidecar digest for Bambuddy ${bambuddyVersion}");
in
{
  systemd.services.bambuddy = {
    description = "Bambuddy Bambu Lab printer manager";
    documentation = [ "https://wiki.bambuddy.cool/" ];
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];

    environment = {
      BAMBU_STUDIO_API_URL = "http://127.0.0.1:${toString slicerPort}";
      DATA_DIR = dataDir;
      LOG_DIR = "${dataDir}/logs";
    };

    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.bambuddy} --host 127.0.0.1 --port ${toString port}";
      Restart = "on-failure";
      RestartSec = "5s";

      DynamicUser = true;
      StateDirectory = "bambuddy";
      StateDirectoryMode = "0700";

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  virtualisation.oci-containers = {
    backend = "docker";

    containers.bambu-studio-api = {
      image = "ghcr.io/maziggy/bambu-studio-api:bambuddy-${bambuddyVersion}@${slicerImageDigest}";
      ports = [ "127.0.0.1:${toString slicerPort}:3000" ];
      volumes = [ "bambu-studio-api:/app/data" ];
      environment = {
        NODE_ENV = "production";
        PORT = "3000";
      };
      extraOptions = [
        "--health-cmd=curl --fail http://127.0.0.1:3000/health"
        "--health-interval=30s"
        "--health-timeout=5s"
        "--health-start-period=10s"
        "--health-retries=3"
      ];
    };

    containers.obico-ml-api = {
      image = "ghcr.io/gabe565/obico/ml-api:sha-${obicoRevision}@${obicoMlImageDigest}";
      ports = [ "127.0.0.1:${toString failureDetectionPort}:3333" ];
      environment = {
        DEBUG = "True";
        FLASK_APP = "server.py";
      };
      cmd = [
        "bash"
        "-c"
        "gunicorn --bind 0.0.0.0:3333 --workers 1 wsgi"
      ];
      extraOptions = [
        "--health-cmd=curl --fail http://127.0.0.1:3333/hc/"
        "--health-interval=30s"
        "--health-timeout=10s"
        "--health-start-period=30s"
        "--health-retries=3"
      ];
    };
  };
}
