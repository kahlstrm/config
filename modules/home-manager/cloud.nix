{ lib, pkgs, ... }:
let
  terraform = "${pkgs.oh-my-zsh}/share/oh-my-zsh/plugins/terraform";
in
{
  programs.zsh.shellAliases.k = "kubectl";
  programs.zsh.initContent = lib.mkMerge [
    # Add completions after the base fpath setup and before compinit.
    (lib.mkOrder 555 ''fpath=("${terraform}" $fpath)'')
    (lib.mkOrder 805 ''source "${terraform}/terraform.plugin.zsh"'')
    (lib.mkOrder 990 ''
      ssm-ec2() {
        local instances id global_args=() ssm_args=()

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --profile)
              [[ -z "''${2:-}" ]] && echo "Error: --profile requires a value." >&2 && return 1
              global_args+=(--profile "$2"); shift 2 ;;
            --region)
              [[ -z "''${2:-}" ]] && echo "Error: --region requires a value." >&2 && return 1
              global_args+=(--region "$2"); shift 2 ;;
            *) ssm_args+=("$1"); shift ;;
          esac
        done

        if ! instances=$(aws ec2 describe-instances \
          "''${global_args[@]}" \
          --query "Reservations[].Instances[?State.Name=='running'].[InstanceId, Tags[?Key=='Name'].Value|[0]]" \
          --output text); then
          echo "Failed to list EC2 instances (check AWS profile/credentials)." >&2
          return 1
        fi

        [ -z "$instances" ] && echo "No running instances found." >&2 && return 1

        id=$(printf '%s\n' "$instances" | fzf | awk '{print $1}')
        [ -z "$id" ] && echo "No instance selected." >&2 && return 1

        aws ssm start-session "''${global_args[@]}" --target "$id" "''${ssm_args[@]}"
      }

      # Fallback AWS completion (aws_completer uses bash-style completion).
      if command -v aws_completer >/dev/null 2>&1; then
        autoload -Uz bashcompinit && bashcompinit
        complete -C aws_completer aws
      fi
    '')
  ];
}
