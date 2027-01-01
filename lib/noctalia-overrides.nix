# Arguments are the incoming managed config and the user's settings, respectively.
{
  pkgs,
  noctalia ? pkgs.noctalia,
}:
''
  if [[ ! -e "$2" ]]; then exit 0; fi

  # Ask the incoming version for its defaults without loading user or system configuration.
  XDG_CONFIG_HOME=/var/empty XDG_CONFIG_DIRS=/var/empty XDG_STATE_HOME=/var/empty XDG_DATA_HOME=/var/empty \
    ${noctalia}/bin/noctalia config export full --credentials omit |
    ${pkgs.yq-go}/bin/yq -p toml -o json - "$1" "$2" |
    ${pkgs.jq}/bin/jq -sr '
      if length != 3 then error("incomplete Noctalia settings") else . end
      | . as [$defaults, $managed, $local]
      | $local
      | paths(type != "object") as $path
      | select(all($path[]; type == "string"))
      | getpath($path) as $value
      | ($managed | getpath($path)) as $nix
      | (if $nix != null then $nix else ($defaults | getpath($path)) end) as $base
      | select($base != null and $value != $base)
      | (if $nix != null then "Nix conflict" else "Non-default" end) as $kind
      | (if all(($base, $value); type == "boolean" or type == "number")
         then " (\($base) -> \($value))" else "" end) as $diff
      | "warning: Noctalia \($kind): \($path | join("."))\($diff)"
    '
''
