#!/usr/bin/env bash
set -euxo pipefail

export CABAL_DIR="$SRC_DIR/.cabal"

# ghc 9.6.7 osx-arm64 shipped unlit linked to a stale ghc-9.2.8 libiconv_compat path;
# no-op on ghc builds without the stale path (the awk match guards the rewrite)
if [[ "$(uname)" == "Darwin" ]]; then
  for u in "$BUILD_PREFIX"/lib/ghc-*/lib/bin/unlit "$BUILD_PREFIX"/lib/ghc-*/bin/unlit-ghc-*; do
    [[ -f "$u" ]] || continue
    old=$(otool -L "$u" | awk '/ghc-9\.2\.8\/lib\/libiconv_compat\.dylib/{print $1}')
    if [[ -n "$old" ]]; then
      install_name_tool -change "$old" "@rpath/ghc-9.10.3/lib/libiconv_compat.dylib" "$u"
      codesign -f -s - "$u" || true
    fi
  done
fi

if [[ "${target_platform:-}" == win-* ]]; then
  # rattler-build sets USERPROFILE to the work dir; getAppUserDataDirectory fails unless these exist
  mkdir -p "$USERPROFILE/AppData/Roaming" "$USERPROFILE/AppData/Local"
  export APPDATA="$USERPROFILE/AppData/Roaming"
  export LOCALAPPDATA="$USERPROFILE/AppData/Local"
  # autoconf eval under msys eats backslashes in native paths
  for v in CC CXX CPP LD AR NM RANLIB; do
    if [[ -n "${!v:-}" && "${!v}" != *" "* ]]; then
      export "$v=$(cygpath -m "${!v}")"
    fi
  done
fi

# EXPERIMENT libbotan: static Botan build skipped, using host libbotan
# botan_prefix="$SRC_DIR/_botan"
# EXPERIMENT libbotan: Step 1 (configure/make/install of static Botan) skipped
# EXPERIMENT libbotan: PKG_CONFIG_PATH export for _botan skipped

# ---------------------------------------------------------------------------
# Step 2: git-annex
# ---------------------------------------------------------------------------
cabal update hackage.haskell.org,2026-12-22T00:00:00Z

cd "$SRC_DIR/git-annex"

extra_ghc_opts=()
inst_dir="$PREFIX/bin"
inc_dir="$PREFIX/include"
lib_dir="$PREFIX/lib"
magic_flag="-f+MagicMime"  # KEEP libmagic
# EXPERIMENT libbotan: botan_inc="$botan_prefix/include/botan-3"
# EXPERIMENT libbotan: botan_lib="$botan_prefix/lib"
# EXPERIMENT libbotan: cxx_rt="-optl-lstdc++"
if [[ "${target_platform:-}" == win-* ]]; then
  inst_dir="$LIBRARY_BIN"
  inc_dir="$LIBRARY_INC"
  lib_dir="$LIBRARY_LIB"
  # KEEP libmagic: not verified with ghc mingw yet
  magic_flag="-f-MagicMime"  # KEEP libmagic
  # EXPERIMENT libbotan: botan_inc="$(cygpath -m "$botan_inc")"
  # EXPERIMENT libbotan: botan_lib="$(cygpath -m "$botan_lib")"
  # ghc's windres wrapper mangles the manifest path; deps and build-tools (alex, happy) need the flag too
  printf 'package *\n  ghc-options: -fno-embed-manifest\n' >> cabal.project.local
  # cabal hands ghc's backslash gcc path to configure, whose msys eval eats the backslashes
  win_gcc="$(cygpath -m "$(command -v x86_64-w64-mingw32-gcc)")"
  extra_ghc_opts+=(--with-gcc="$win_gcc")
else
  if [[ "$(uname)" == "Darwin" ]]; then
    : # EXPERIMENT libbotan: cxx_rt="-optl-lc++"
  fi
  extra_ghc_opts+=(--ghc-options="-optl-Wl,-rpath,$PREFIX/lib")
fi
# EXPERIMENT libbotan: extra_ghc_opts+=(--ghc-options="$cxx_rt")

# splitmix >= 0.1.2 needs getentropy, missing from the glibc 2.17 sysroot (same as cabal-feedstock)
cabal_args=(
  --installdir="$inst_dir"
  --install-method=copy
  --overwrite-policy=always
  --enable-executable-stripping
  --constraint="splitmix <0.1.2"
  --constraint="aws <0.25.3"
  # yesod-static 1.6.1.3 (newest) uses memory's ByteArrayAccess and fails against crypton>=1.1 (ram);
  # NoLLMDependencies is git-annex's own flag that pins yesod-static<1.6.1.3, crypton<1.1, ram<0.21.
  # OldCrypton selects crypton<1.1 + memory to match.
  # aws 0.25.3 moved to ram's ByteArrayAccess; with crypton<1.1 (memory) it needs aws<0.25.3.
  -f+assistant -f-benchmark -f-tastytap -f+ospath -f+NoLLMDependencies -f+OldCrypton
  "$magic_flag"  # KEEP libmagic
  --extra-include-dirs="$inc_dir"
  --extra-lib-dirs="$lib_dir"
  # EXPERIMENT libbotan: --extra-include-dirs="$botan_inc"
  # EXPERIMENT libbotan: --extra-lib-dirs="$botan_lib"
  "${extra_ghc_opts[@]}"
)
if ! cabal install exe:git-annex --jobs="${CPU_COUNT:-2}" "${cabal_args[@]}"; then
  if [[ "${target_platform:-}" != win-* ]]; then
    exit 1
  fi
  echo "parallel cabal install failed; retrying serially with -v2"
  cabal install exe:git-annex --jobs=1 -v2 "${cabal_args[@]}"
fi

if [[ "${target_platform:-}" == win-* ]]; then
  cp "$inst_dir/git-annex.exe" "$inst_dir/git-annex-shell.exe"
  cp "$inst_dir/git-annex.exe" "$inst_dir/git-remote-annex.exe"
else
  ln -sf git-annex "$inst_dir/git-annex-shell"
  ln -sf git-annex "$inst_dir/git-remote-annex"
fi

# ---------------------------------------------------------------------------
# Step 3: licenses
# ---------------------------------------------------------------------------
cd "$SRC_DIR"
bash "$RECIPE_DIR/collect_licenses.sh"
