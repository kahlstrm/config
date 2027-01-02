_: prev: {
  wrapNeovimUnstable =
    editor: args:
    (prev.wrapNeovimUnstable editor args).overrideAttrs (old: {
      # lndir mirrors thousands of runtime files. Keep the usual fixup checks,
      # but give them one link when the wrapper hasn't customized the runtime.
      preFixup = (old.preFixup or "") + ''
        runtime="$out/share/nvim/runtime"
        if [[ -d "$runtime" && ! -L "$runtime" ]]; then
          diff -qr "${editor}/share/nvim/runtime" "$runtime"
          mv "$runtime" "$TMPDIR/nvim-runtime-links"
          ln -s "${editor}/share/nvim/runtime" "$runtime"
        fi
      '';
    });
}
