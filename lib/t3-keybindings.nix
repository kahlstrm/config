# Shell lines that upsert `keybindings` into T3's keybindings.json by command; other rules stay editable.
{
  lib,
  jq,
  home,
  keybindings,
}:
''
  keybindings=${lib.escapeShellArg "${home}/.t3/userdata/keybindings.json"}
  mkdir -p "''${keybindings%/*}"
  if merged=$(
    if [ -e "$keybindings" ]; then
      ${jq} -s --argjson managed ${lib.escapeShellArg (builtins.toJSON keybindings)} '
        (if length == 0 then []
         elif length == 1 and (.[0] | type == "array") then .[0]
         else error("expected JSON array")
         end)
        | ($managed | map(.command) | unique) as $cmds
        | map(select((type == "object" and has("command") and (.command | IN($cmds[]))) | not)) + $managed
      ' "$keybindings"
    else
      ${jq} -n --argjson managed ${lib.escapeShellArg (builtins.toJSON keybindings)} '$managed'
    fi
  ); then
    tmp="''${keybindings}.tmp.$$"
    if printf '%s\n' "$merged" > "$tmp" && mv -f "$tmp" "$keybindings"; then
      :
    else
      rm -f "$tmp"
      exit 1
    fi
  else
    echo "$keybindings is not valid JSON; leaving it for T3 to report" >&2
  fi
''
