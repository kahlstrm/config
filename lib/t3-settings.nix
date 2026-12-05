# Shell lines that merge `settings` into a T3 JSON settings file; other settings stay editable in the UI.
{
  lib,
  jq,
  home,
  settings,
  filename ? "settings.json",
  unwrapKey ? null,
}:
let
  unwrapFilter = lib.optionalString (unwrapKey != null) ''
    | if has(${builtins.toJSON unwrapKey}) then
        if (.[${builtins.toJSON unwrapKey}] | type == "object") then .[${builtins.toJSON unwrapKey}]
        else error("expected JSON object")
        end
      else .
      end
  '';
in
''
  settings=${lib.escapeShellArg "${home}/.t3/userdata/${filename}"}
  mkdir -p "''${settings%/*}"
  if merged=$(
    if [ -e "$settings" ]; then
      ${jq} -s --argjson managed ${lib.escapeShellArg (builtins.toJSON settings)} '
        (if length == 0 then {}
         elif length == 1 and (.[0] | type == "object") then .[0]
         else error("expected JSON object")
         end)
        ${unwrapFilter}
        | . * $managed
      ' "$settings"
    else
      ${jq} -n --argjson managed ${lib.escapeShellArg (builtins.toJSON settings)} '$managed'
    fi
  ); then
    tmp="''${settings}.tmp.$$"
    if printf '%s\n' "$merged" > "$tmp" && mv -f "$tmp" "$settings"; then
      :
    else
      rm -f "$tmp"
      exit 1
    fi
  else
    echo "$settings is not valid JSON; leaving it for T3 to report" >&2
  fi
''
