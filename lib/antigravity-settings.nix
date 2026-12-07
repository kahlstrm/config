# Shell lines that additively merge `allow` entries into Antigravity's `permissions.allow`
# for both the standalone CLI and any existing T3 Code Antigravity ACP profiles.
{
  lib,
  jq,
  home,
  allow,
}:
''
  (
    allow_json=${lib.escapeShellArg (builtins.toJSON allow)}
    merge_antigravity_settings() {
      target="$1"
      if [ -L "$target" ]; then
        printf '%s is a symlink; leaving it untouched\n' "$target" >&2
        return 0
      fi
      mkdir -p "''${target%/*}"
      if [ ! -e "$target" ]; then
        merged=$(${jq} -n --argjson add "$allow_json" '{ permissions: { allow: ($add | unique) } }')
      elif merged=$(${jq} -s --argjson add "$allow_json" '
        if length == 1
          and (.[0] | type == "object")
          and (any(.[0] | ..; type == "number" and (isnan or isinfinite)) | not)
        then
          .[0] | .permissions.allow = (((.permissions.allow // []) + $add) | unique)
        else
          error("expected a single valid JSON object")
        end
      ' "$target"); then
        :
      else
        printf '%s is not valid JSON; leaving it untouched\n' "$target" >&2
        return 0
      fi

      tmp=$(mktemp "''${target}.XXXXXX")
      if printf '%s\n' "$merged" > "$tmp" && mv -f "$tmp" "$target"; then
        :
      else
        rm -f "$tmp"
        return 1
      fi
    }

    merge_antigravity_settings ${lib.escapeShellArg "${home}/.gemini/antigravity-cli/settings.json"}

    t3_root=${lib.escapeShellArg "${home}/.t3/userdata/providers/antigravity"}
    for acp_dir in "$t3_root"/*/antigravity-acp; do
      [ -d "$acp_dir" ] || continue
      merge_antigravity_settings "$acp_dir/settings.json"
    done
  )
''
