# T3 Code's server without the desktop app or the workspace's build tooling,
# mirroring upstream's CLI archive: the bundled server plus the dependencies the
# bundle leaves external. Upstream's own selection code picks those
# dependencies; their closure comes from the existing build's pnpm tree.
{
  lib,
  stdenv,
  runCommand,
  makeBinaryWrapper,
  nodejs,
  t3code-unwrapped,
  resourceMonitor,
  # What nixpkgs' t3code wrapper would put on PATH, without its per-file symlink tree.
  runtimePackages ? [ ],
}:
let
  copyServer = ''
    lean=$out/libexec/t3code
    mkdir -p "$lean"/apps/server/node_modules "$lean"/node_modules/.pnpm
    cp -a "$full"/apps/server/dist "$lean"/apps/server/

    ${lib.getExe nodejs} ${./select-runtime-externals.mjs} ${t3code-unwrapped.src} \
      > "$lean"/runtime-externals.txt
    queue=()
    while read -r name; do
      link=$full/apps/server/node_modules/$name
      if [ ! -L "$link" ]; then
        echo "runtime external $name is not installed for the server" >&2
        exit 1
      fi
      mkdir -p "$(dirname "$lean/apps/server/node_modules/$name")"
      cp -a "$link" "$lean/apps/server/node_modules/$name"
      queue+=("$(realpath "$link")")
    done < "$lean"/runtime-externals.txt

    # Copy each external's pnpm entry and, transitively, the entries its links point to.
    declare -A copied=()
    while [ ''${#queue[@]} -gt 0 ]; do
      target=''${queue[0]}
      queue=("''${queue[@]:1}")
      entry=''${target#"$full/node_modules/.pnpm/"}
      entry=''${entry%%/*}
      [ -n "''${copied[$entry]:-}" ] && continue
      copied[$entry]=1
      cp -a "$full/node_modules/.pnpm/$entry" "$lean/node_modules/.pnpm/"
      for dep in "$full/node_modules/.pnpm/$entry"/node_modules/* "$full/node_modules/.pnpm/$entry"/node_modules/@*/*; do
        [ -L "$dep" ] && queue+=("$(realpath "$dep")")
      done
    done

    # Upstream hoists the closure next to the bundle; keep the workspace's
    # top-level links into it so the bundle resolves those packages as before.
    for link in "$full"/node_modules/* "$full"/node_modules/@*/*; do
      [ -L "$link" ] || continue
      entry=$(realpath "$link")
      [[ $entry == "$full/node_modules/.pnpm/"* ]] || continue
      entry=''${entry#"$full/node_modules/.pnpm/"}
      if [ -n "''${copied[''${entry%%/*}]:-}" ]; then
        name=''${link#"$full/node_modules/"}
        mkdir -p "$(dirname "$lean/node_modules/$name")"
        cp -a "$link" "$lean/node_modules/$name"
      fi
    done

    find "$lean" -xtype l -delete
  '';

  # The server tree depends only on T3, so CI can cache it while the wrapper below follows
  # runtimePackages. Linux shares the full build with the desktop checks. macOS installs the
  # server straight from the build tree: copying, fixing up and registering the desktop
  # workspace's 90,000 files just to discard them is slow there.
  darwinServer = t3code-unwrapped.overrideAttrs {
    name = "t3code-server-unwrapped-${t3code-unwrapped.version}";
    installPhase = ''
      runHook preInstall
      full=$(pwd -P)
      ${copyServer}

      # As in nixpkgs: no executable bits except the PTY helper's, set before the
      # store becomes immutable, and a CLI for the completions hook.
      find "$lean" -type f -perm /111 -exec chmod a-x {} +
      find "$lean" -path '*/node-pty/prebuilds/darwin-*/spawn-helper' -exec chmod 755 {} +
      makeWrapper "$(command -v node)" "$out"/bin/t3 \
        --add-flags "$lean"/apps/server/dist/bin.mjs
      runHook postInstall
    '';
  };
  linuxServer = runCommand "t3code-server-unwrapped-${t3code-unwrapped.version}" { } ''
    full=${t3code-unwrapped}/libexec/t3code
    ${copyServer}
  '';
  server = if stdenv.hostPlatform.isDarwin then darwinServer else linuxServer;
in
runCommand "t3code-server-${t3code-unwrapped.version}"
  {
    nativeBuildInputs = [ makeBinaryWrapper ];
    inherit (t3code-unwrapped) version;
    passthru = (t3code-unwrapped.passthru or { }) // {
      inherit (t3code-unwrapped) src;
    };
    meta = t3code-unwrapped.meta // {
      mainProgram = "t3";
    };
  }
  ''
    lean=$out/libexec/t3code
    mkdir -p "$out/libexec"
    cp -a ${server}/libexec/t3code "$lean"
    makeWrapper ${lib.getExe nodejs} "$out"/bin/t3 \
      --add-flags "$lean"/apps/server/dist/bin.mjs \
      ${
        lib.optionalString (runtimePackages != [ ]) "--prefix PATH : ${lib.makeBinPath runtimePackages}"
      } \
      --set-default T3CODE_RESOURCE_MONITOR_PATH ${lib.getExe resourceMonitor}

    # The PTY addon is the one native module every session needs.
    (cd "$lean"/apps/server/dist && ${lib.getExe nodejs} --input-type=module -e "await import('node-pty')")
    HOME=$TMPDIR "$out"/bin/t3 --help > /dev/null
  ''
