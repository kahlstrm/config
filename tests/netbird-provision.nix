{ pkgs }:
pkgs.runCommand "netbird-provision"
  {
    nativeBuildInputs = with pkgs; [
      age
      jq
      just
      openssh
      sops
    ];
  }
  ''
    set -euo pipefail
    export HOME=$PWD
    # The parent checkout can contain unrelated Kubernetes creation rules.
    cp ${../.sops.yaml} .sops.yaml
    mkdir -p hosts/zima
    ssh-keygen -q -t ed25519 -N "" -f host
    ssh-keygen -q -t ed25519 -N "" -f unrelated
    age-keygen -o recovery 2>keygen.log || { cat keygen.log >&2; exit 1; }
    keys=$(jq -nc --arg pub "$(cut -d' ' -f1,2 host.pub)" --arg rec "$(age-keygen -y recovery)" '{hosts:{"zima.kalski.xyz":$pub},recovery:$rec}')
    cat > terraform <<'EOF'
    #!${pkgs.runtimeShell}
    test "$*" = "output -json proxy_tokens" || exit 1
    printf '%s' "$fixture"
    exit "$result"
    EOF
    chmod +x terraform
    export PATH="$PWD:$PATH" fixture='{"zima":{"blue":"nbx_0123456789abcdefghijklmnopqrstuvwxyz"}}' result=0
    substitute ${../infra/netbird/proxy.just} proxy.just \
      --replace-fail "#!/usr/bin/env bash" "#!${pkgs.runtimeShell}"
    provision() {
      just -f proxy.just encrypt zima blue . "$keys"
    }
    provision
    file=hosts/zima/netbird-proxy.env
    decrypt() {
      sops decrypt --input-type binary --output-type binary "$file"
    }
    expected=NB_PROXY_TOKEN=nbx_0123456789abcdefghijklmnopqrstuvwxyz
    SOPS_AGE_SSH_PRIVATE_KEY_FILE="$PWD/host" decrypt | grep -qx "$expected"
    SOPS_AGE_KEY_FILE="$PWD/recovery" decrypt | grep -qx "$expected"
    if SOPS_AGE_SSH_PRIVATE_KEY_FILE="$PWD/unrelated" decrypt >/dev/null 2>&1; then
      echo "Unrelated host could decrypt the token" >&2
      exit 1
    fi

    cp "$file" original
    reject() {
      if provision >log 2>&1; then
        echo "Invalid handoff succeeded" >&2
        exit 1
      fi
      cmp original "$file"
      if grep -q nbx_ log; then
        echo "Token leaked into diagnostics" >&2
        exit 1
      fi
    }
    result=1
    reject
    result=0
    for fixture in '{}' '{"zima":{"blue":"nbx_bad\nINJECT=true"}}'; do
      reject
    done
    touch "$out"
  ''
