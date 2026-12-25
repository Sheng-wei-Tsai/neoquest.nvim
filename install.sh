#!/bin/sh
# NeoQuest one-line installer (POSIX sh, no sudo).
# Installs versioned releases under ${XDG_DATA_HOME:-$HOME/.local/share}/neoquest
# and atomically updates $HOME/.local/bin/neoquest without editing shell rc files.
set -eu

NEOQUEST_REPO="${NEOQUEST_REPO:-Sheng-wei-Tsai/neoquest.nvim}"
NEOQUEST_REF="${NEOQUEST_REF:-master}"
NVIM_VERSION="v0.12.7"

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="$DATA_HOME/neoquest"
LOCK_DIR="$DATA_HOME/.neoquest-install.lock"
BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/neoquest"

TMP_ROOT=""
TMP_LINK=""
LOCK_TOKEN=""

pid_start_time() {
  if command -v ps >/dev/null 2>&1; then
    ps -o lstart= -p "$1" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true
  fi
}

owner_is_alive() {
  _oa_pid="$1"
  _oa_start="$2"
  [ -n "$_oa_pid" ] || return 1
  kill -0 "$_oa_pid" 2>/dev/null || return 1
  if [ -n "$_oa_start" ] && command -v ps >/dev/null 2>&1; then
    _oa_cur=$(pid_start_time "$_oa_pid")
    [ -n "$_oa_cur" ] && [ "$_oa_cur" = "$_oa_start" ] || return 1
  fi
  return 0
}

remove_lock_dir_files() {
  _rl_dir="$1"
  for _rl_f in "$_rl_dir"/owner "$_rl_dir"/.owner.*; do
    if [ -f "$_rl_f" ] || [ -L "$_rl_f" ]; then
      rm -f "$_rl_f" 2>/dev/null || true
    fi
  done
  rmdir "$_rl_dir" 2>/dev/null || true
}

release_install_lock() {
  if [ -n "$LOCK_TOKEN" ] && [ -f "$LOCK_DIR/owner" ]; then
    _cur_tok=$(cat "$LOCK_DIR/owner" 2>/dev/null || true)
    if [ "$_cur_tok" = "$LOCK_TOKEN" ]; then
      remove_lock_dir_files "$LOCK_DIR"
    fi
  fi
  LOCK_TOKEN=""
}

cleanup() {
  if [ -n "$TMP_LINK" ] && [ -L "$TMP_LINK" ]; then
    rm -f "$TMP_LINK" 2>/dev/null || true
  fi
  if [ -n "$TMP_ROOT" ] && [ -d "$TMP_ROOT" ]; then
    rm -rf "$TMP_ROOT" 2>/dev/null || true
  fi
  release_install_lock
}
trap cleanup EXIT INT TERM

die() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}

acquire_install_lock() {
  mkdir -p "$DATA_HOME"
  _al_start=$(pid_start_time "$$")
  _al_tok="$$|${_al_start}|$(date +%s)"
  _al_tries=0

  while [ "$_al_tries" -lt 300 ]; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      _al_tmp="$LOCK_DIR/.owner.$$"
      if printf '%s\n' "$_al_tok" > "$_al_tmp" 2>/dev/null && mv -f "$_al_tmp" "$LOCK_DIR/owner" 2>/dev/null; then
        LOCK_TOKEN="$_al_tok"
        return 0
      fi
      remove_lock_dir_files "$LOCK_DIR"
      die "Failed to initialize install lock in $LOCK_DIR."
    fi

    # Lock exists: check if owner is alive (including PID reuse via start time)
    if [ -f "$LOCK_DIR/owner" ]; then
      _al_raw=$(cat "$LOCK_DIR/owner" 2>/dev/null || true)
      _al_opid=$(printf '%s' "$_al_raw" | cut -d'|' -f1)
      _al_ostart=$(printf '%s' "$_al_raw" | cut -d'|' -f2)
      if ! owner_is_alive "$_al_opid" "$_al_ostart"; then
        _al_recheck=$(cat "$LOCK_DIR/owner" 2>/dev/null || true)
        if [ "$_al_recheck" = "$_al_raw" ]; then
          remove_lock_dir_files "$LOCK_DIR"
          continue
        fi
      fi
    else
      # Uninitialized lock (e.g. crash before owner rename): inspect .owner.<pid> or reclaim after brief wait
      _al_stale=0
      for _al_f in "$LOCK_DIR"/.owner.*; do
        if [ -f "$_al_f" ]; then
          _al_tpid=$(basename -- "$_al_f" | sed 's/^\.owner\.//')
          if ! kill -0 "$_al_tpid" 2>/dev/null; then
            _al_stale=1
          fi
        fi
      done
      if [ "$_al_stale" -eq 1 ] || [ "$_al_tries" -ge 20 ]; then
        if [ ! -f "$LOCK_DIR/owner" ]; then
          remove_lock_dir_files "$LOCK_DIR"
          continue
        fi
      fi
    fi

    sleep 0.1
    _al_tries=$((_al_tries + 1))
  done

  die "Another NeoQuest install/update/uninstall is in progress (lock: $LOCK_DIR)."
}

nvim_version_ok() {
  _nv_bin="$1"
  [ -x "$_nv_bin" ] || return 1
  _nv_line=$("$_nv_bin" --version 2>/dev/null | head -n 1) || return 1
  _nv_ver=$(printf '%s\n' "$_nv_line" | sed -n 's/^NVIM v\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  [ -n "$_nv_ver" ] || return 1
  _nv_maj=$(printf '%s\n' "$_nv_ver" | cut -d. -f1)
  _nv_min=$(printf '%s\n' "$_nv_ver" | cut -d. -f2)
  if [ "$_nv_maj" -gt 0 ] 2>/dev/null; then
    return 0
  fi
  if [ "$_nv_maj" -eq 0 ] 2>/dev/null && [ "$_nv_min" -ge 9 ] 2>/dev/null; then
    return 0
  fi
  return 1
}

download_file() {
  _df_url="$1"
  _df_out="$2"
  case "$_df_url" in
    file://*)
      _df_src="${_df_url#file://}"
      [ -f "$_df_src" ] || return 1
      cp "$_df_src" "$_df_out"
      return $?
      ;;
  esac
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$_df_url" -o "$_df_out"
    return $?
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$_df_out" "$_df_url"
    return $?
  else
    die "Neither curl nor wget was found on PATH."
  fi
}

sha256_file() {
  _sf_path="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$_sf_path" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$_sf_path" | awk '{print $1}'
  else
    die "Neither sha256sum nor shasum was found to verify downloads."
  fi
}

check_bin_ownership() {
  if [ ! -e "$BIN_PATH" ] && [ ! -L "$BIN_PATH" ]; then
    return 0
  fi
  if [ -L "$BIN_PATH" ]; then
    _cb_target=$(readlink "$BIN_PATH" || true)
    case "$_cb_target" in
      "$INSTALL_DIR/"*)
        return 0
        ;;
    esac
  fi
  if [ -f "$BIN_PATH" ] && grep -q 'neoquest-managed-launcher' "$BIN_PATH" 2>/dev/null; then
    return 0
  fi
  die "Refusing to replace existing $BIN_PATH (not created by NeoQuest installer)."
}

check_managed_paths() {
  if [ -L "$INSTALL_DIR" ]; then
    die "Refusing to modify $INSTALL_DIR because it is a symlink."
  fi
  if [ ! -e "$INSTALL_DIR" ]; then
    return 0
  fi
  if [ ! -d "$INSTALL_DIR" ] || [ -L "$INSTALL_DIR/.neoquest-installed" ] || [ ! -f "$INSTALL_DIR/.neoquest-installed" ]; then
    die "Refusing to modify existing $INSTALL_DIR (missing NeoQuest installer marker .neoquest-installed)."
  fi
  if [ -L "$INSTALL_DIR/releases" ]; then
    die "Refusing to follow symlink at $INSTALL_DIR/releases."
  fi
  if [ -e "$INSTALL_DIR/releases" ] && [ ! -d "$INSTALL_DIR/releases" ]; then
    die "Refusing to modify non-directory $INSTALL_DIR/releases."
  fi
  for _mp in lua plugin scripts nvim; do
    if [ -L "$INSTALL_DIR/$_mp" ]; then
      die "Refusing to modify symlink at $INSTALL_DIR/$_mp."
    fi
  done
}

resolve_current_release_dir() {
  if [ ! -L "$BIN_PATH" ]; then
    return 0
  fi
  _rc_t=$(readlink "$BIN_PATH" 2>/dev/null || true)
  case "$_rc_t" in
    "$INSTALL_DIR/releases/rel-"*"/scripts/neoquest")
      dirname -- "$(dirname -- "$_rc_t")"
      ;;
  esac
}

detect_nvim_asset() {
  _da_os=$(uname -s)
  _da_arch=$(uname -m)
  case "$_da_os:$_da_arch" in
    Darwin:arm64|Darwin:aarch64)
      NVIM_ASSET="nvim-macos-arm64.tar.gz"
      NVIM_SHA256="465d836c7a5bf950f026c4f2debc4764f5699a26e56f431da098bcbbfeab2c70"
      ;;
    Darwin:x86_64)
      NVIM_ASSET="nvim-macos-x86_64.tar.gz"
      NVIM_SHA256="1a50e1483158dd5a12e7ebdbdef194848950e25589e948ddfa00ec02fd49c7b5"
      ;;
    Linux:arm64|Linux:aarch64)
      NVIM_ASSET="nvim-linux-arm64.tar.gz"
      NVIM_SHA256="30a7b798b35426f6d3197c6b780f6f3860125c14f8cc12d10df1d43e60aee4eb"
      ;;
    Linux:x86_64|Linux:amd64)
      NVIM_ASSET="nvim-linux-x86_64.tar.gz"
      NVIM_SHA256="bb488a65a18b75c4bf35f128ac91b962eab845ba0e89685f33609b70f6090a12"
      ;;
    *)
      die "Unsupported platform ($_da_os $_da_arch). Please install Neovim >= 0.9 via your package manager first."
      ;;
  esac
}

# Installer-owned launch verification: starts the staged launcher the way a player does
# using disposable XDG/HOME dirs, verifies :NeoQuest exists and the Arcade screen opens, then quits.
verify_staged_release() {
  _vs_stage="$1"
  _vs_nvim="$2"
  _vs_home="$TMP_ROOT/verify_home"
  _vs_shim="$TMP_ROOT/verify_shim"
  mkdir -p "$_vs_home/data" "$_vs_home/config" "$_vs_home/state" "$_vs_shim"

  cat > "$_vs_shim/nvim" <<EOF
#!/bin/sh
if [ "\${1:-}" = "--version" ]; then
  exec "$_vs_nvim" --version
fi
exec "$_vs_nvim" --headless "\$@" -c 'lua
  local ok, err = pcall(function()
    assert(vim.fn.exists(":NeoQuest") == 2, "missing :NeoQuest command")
    local arena = require("neoquest.arcade.arena")
    local home = require("neoquest.arcade.home")
    assert(arena.is_open() or home.is_open(), "arcade screen did not open")
    arena.close()
    home.close()
  end)
  if not ok then
    io.stderr:write(tostring(err) .. "\n")
    os.exit(1)
  end
  os.exit(0)
'
EOF
  chmod +x "$_vs_shim/nvim"

  if ! env HOME="$_vs_home" \
      XDG_DATA_HOME="$_vs_home/data" \
      XDG_CONFIG_HOME="$_vs_home/config" \
      XDG_STATE_HOME="$_vs_home/state" \
      TERM="xterm-256color" \
      PATH="$_vs_shim:$PATH" \
      "$_vs_stage/scripts/neoquest" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

# 1. Serialize install/update/uninstall before inspecting or changing anything
acquire_install_lock

# 2. Verify ownership and reject symlinks in any managed path component
check_bin_ownership
check_managed_paths

# 3. Prepare staging directory on the same filesystem as INSTALL_DIR
mkdir -p "$DATA_HOME" "$BIN_DIR"
TMP_ROOT=$(mktemp -d "$DATA_HOME/.neoquest-stage.XXXXXX")
STAGE_DIR="$TMP_ROOT/release"
mkdir -p "$STAGE_DIR"

# 4. Download and extract NeoQuest game files
SOURCE_URL="${NEOQUEST_SOURCE_URL:-https://github.com/$NEOQUEST_REPO/archive/refs/heads/$NEOQUEST_REF.tar.gz}"
SRC_TAR="$TMP_ROOT/neoquest-src.tar.gz"
printf 'Downloading NeoQuest...\n'
download_file "$SOURCE_URL" "$SRC_TAR" || die "Failed to download NeoQuest from $SOURCE_URL"

EXTRACT_DIR="$TMP_ROOT/src"
mkdir -p "$EXTRACT_DIR"
tar -xzf "$SRC_TAR" -C "$EXTRACT_DIR" || die "Failed to extract NeoQuest archive (corrupted or incomplete download)."

TOP_DIR=""
for _cand in "$EXTRACT_DIR"/*; do
  if [ -d "$_cand" ] && [ -d "$_cand/lua/neoquest" ]; then
    TOP_DIR="$_cand"
    break
  fi
done
if [ -z "$TOP_DIR" ] && [ -d "$EXTRACT_DIR/lua/neoquest" ]; then
  TOP_DIR="$EXTRACT_DIR"
fi
[ -n "$TOP_DIR" ] || die "Downloaded archive does not contain NeoQuest game files."

cp -R "$TOP_DIR/lua" "$STAGE_DIR/lua"
if [ -d "$TOP_DIR/plugin" ]; then
  cp -R "$TOP_DIR/plugin" "$STAGE_DIR/plugin"
fi
mkdir -p "$STAGE_DIR/scripts"
[ -f "$TOP_DIR/scripts/neoquest" ] || die "Downloaded archive is missing scripts/neoquest."
cp "$TOP_DIR/scripts/neoquest" "$STAGE_DIR/scripts/neoquest"
chmod +x "$STAGE_DIR/scripts/neoquest"
if [ -f "$TOP_DIR/LICENSE" ]; then
  cp "$TOP_DIR/LICENSE" "$STAGE_DIR/LICENSE"
fi
printf 'neoquest-installed\n' > "$STAGE_DIR/.neoquest-installed"

# 5. Check for system Neovim >= 0.9; bundle pinned v0.12.7 if absent
SYS_NVIM=$(command -v nvim 2>/dev/null || true)
VERIFY_NVIM=""
NEED_BUNDLE=1
if [ -n "$SYS_NVIM" ] && [ "${NEOQUEST_FORCE_BUNDLED_NVIM:-0}" != "1" ]; then
  if nvim_version_ok "$SYS_NVIM"; then
    NEED_BUNDLE=0
    VERIFY_NVIM="$SYS_NVIM"
    printf 'Using system Neovim: %s\n' "$SYS_NVIM"
  fi
fi

if [ "$NEED_BUNDLE" -eq 1 ]; then
  detect_nvim_asset
  NVIM_URL="${NEOQUEST_NVIM_URL:-https://github.com/neovim/neovim/releases/download/$NVIM_VERSION/$NVIM_ASSET}"
  EXPECTED_SHA="${NEOQUEST_NVIM_SHA256:-$NVIM_SHA256}"
  NVIM_TAR="$TMP_ROOT/nvim.tar.gz"

  printf 'Downloading bundled Neovim %s...\n' "$NVIM_VERSION"
  download_file "$NVIM_URL" "$NVIM_TAR" || die "Failed to download Neovim from $NVIM_URL"

  ACTUAL_SHA=$(sha256_file "$NVIM_TAR")
  if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
    die "SHA-256 mismatch for Neovim archive (expected $EXPECTED_SHA, got $ACTUAL_SHA)."
  fi

  NVIM_EXTRACT="$TMP_ROOT/nvim-extract"
  mkdir -p "$NVIM_EXTRACT"
  tar -xzf "$NVIM_TAR" -C "$NVIM_EXTRACT" || die "Failed to extract Neovim archive."

  NVIM_TOP=""
  for _nc in "$NVIM_EXTRACT"/*; do
    if [ -x "$_nc/bin/nvim" ]; then
      NVIM_TOP="$_nc"
      break
    fi
  done
  if [ -z "$NVIM_TOP" ] && [ -x "$NVIM_EXTRACT/bin/nvim" ]; then
    NVIM_TOP="$NVIM_EXTRACT"
  fi
  [ -n "$NVIM_TOP" ] || die "Extracted Neovim archive did not contain bin/nvim."

  mv "$NVIM_TOP" "$STAGE_DIR/nvim"

  if ! nvim_version_ok "$STAGE_DIR/nvim/bin/nvim"; then
    printf 'Error: Bundled Neovim could not run on this system (for example musl libc or an older glibc).\n' >&2
    printf 'Please install Neovim >= 0.9 via your system package manager (e.g. apt, apk, dnf, or brew) and re-run install.sh.\n' >&2
    exit 1
  fi
  VERIFY_NVIM="$STAGE_DIR/nvim/bin/nvim"
fi

# 6. Installer-owned launch verification (does not trust the downloaded package's --self-test)
if ! verify_staged_release "$STAGE_DIR" "$VERIFY_NVIM"; then
  die "Staged NeoQuest failed launch verification; existing installation (if any) was not modified."
fi

# 7. Crash-safe activation:
#    - First install prepares the complete marked tree inside TMP_ROOT/init_root and renames
#      it atomically into INSTALL_DIR so an unmarked INSTALL_DIR can never exist.
#    - Updates keep both the newly active release and the previous release, and never prune
#      whatever release BIN_PATH currently points to or any foreign/unmarked entry.
PREV_REL_DIR=$(resolve_current_release_dir || true)
REL_ID="rel-$(date +%s)-$$"
if [ -e "$INSTALL_DIR/releases/$REL_ID" ]; then
  REL_ID="rel-$(date +%s)-$$-1"
fi

if [ ! -e "$INSTALL_DIR" ]; then
  INIT_ROOT="$TMP_ROOT/init_root"
  mkdir -p "$INIT_ROOT/releases"
  printf 'neoquest-installed\n' > "$INIT_ROOT/.neoquest-installed"
  mv "$STAGE_DIR" "$INIT_ROOT/releases/$REL_ID" || die "Failed to stage initial release."
  mv "$INIT_ROOT" "$INSTALL_DIR" || die "Failed to activate initial NeoQuest directory."
  REL_DIR="$INSTALL_DIR/releases/$REL_ID"
else
  if [ ! -d "$INSTALL_DIR/releases" ]; then
    mkdir "$INSTALL_DIR/releases" || die "Failed to create $INSTALL_DIR/releases."
  fi
  REL_DIR="$INSTALL_DIR/releases/$REL_ID"
  mv "$STAGE_DIR" "$REL_DIR" || die "Failed to publish staged NeoQuest release."
fi

TMP_LINK="$BIN_DIR/.neoquest.link.$$"
ln -s "$REL_DIR/scripts/neoquest" "$TMP_LINK" || die "Failed to create launcher symlink."
mv -f "$TMP_LINK" "$BIN_PATH" || die "Failed to activate launcher symlink."
TMP_LINK=""

# 8. Safe pruning: keep active + previous release; delete ONLY real rel-* dirs with marker
ACTIVE_REL_DIR=$(resolve_current_release_dir || true)
for _old in "$INSTALL_DIR/releases"/*; do
  [ -e "$_old" ] || [ -L "$_old" ] || continue
  if [ "$_old" = "$REL_DIR" ] || [ "$_old" = "$PREV_REL_DIR" ] || [ "$_old" = "$ACTIVE_REL_DIR" ]; then
    continue
  fi
  _old_base=$(basename -- "$_old")
  case "$_old_base" in
    rel-*)
      if [ ! -L "$_old" ] && [ -d "$_old" ] && [ ! -L "$_old/.neoquest-installed" ] && [ -f "$_old/.neoquest-installed" ]; then
        rm -rf "$_old" 2>/dev/null || true
      else
        printf 'Preserved unmanaged entry in releases: %s\n' "$_old"
      fi
      ;;
    *)
      printf 'Preserved unmanaged entry in releases: %s\n' "$_old"
      ;;
  esac
done

# Legacy flat-layout cleanup ONLY when the old flat layout is positively recognised
if [ ! -L "$INSTALL_DIR/scripts" ] && [ -d "$INSTALL_DIR/scripts" ] \
  && [ ! -L "$INSTALL_DIR/scripts/neoquest" ] && [ -f "$INSTALL_DIR/scripts/neoquest" ] \
  && grep -q 'neoquest-managed-launcher' "$INSTALL_DIR/scripts/neoquest" 2>/dev/null; then
  for _leg in lua plugin scripts nvim LICENSE; do
    if [ ! -L "$INSTALL_DIR/$_leg" ] && [ -e "$INSTALL_DIR/$_leg" ]; then
      rm -rf "${INSTALL_DIR:?}/$_leg" 2>/dev/null || true
    fi
  done
fi

# 9. Final verification that BIN_PATH resolves and runs before reporting success
if [ ! -x "$BIN_PATH" ] || ! "$BIN_PATH" --version >/dev/null 2>&1; then
  die "Activation check failed: $BIN_PATH does not resolve to a runnable NeoQuest command."
fi

printf 'NeoQuest installed to %s\n' "$INSTALL_DIR"
printf 'Command ready at %s\n' "$BIN_PATH"

case ":${PATH:-}:" in
  *":$BIN_DIR:"*)
    printf 'Run "neoquest" to start playing!\n'
    ;;
  *)
    printf '\nNote: %s is not on your PATH.\n' "$BIN_DIR"
    printf 'Add this line to your shell profile, then restart your terminal:\n'
    # shellcheck disable=SC2016
    printf '  export PATH="$HOME/.local/bin:$PATH"\n'
    ;;
esac
