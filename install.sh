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
BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/neoquest"

TMP_ROOT=""
TMP_LINK=""

cleanup() {
  if [ -n "$TMP_LINK" ] && [ -L "$TMP_LINK" ]; then
    rm -f "$TMP_LINK" 2>/dev/null || true
  fi
  if [ -n "$TMP_ROOT" ] && [ -d "$TMP_ROOT" ]; then
    rm -rf "$TMP_ROOT" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

die() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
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

check_install_dir_ownership() {
  if [ ! -e "$INSTALL_DIR" ] && [ ! -L "$INSTALL_DIR" ]; then
    return 0
  fi
  if [ -d "$INSTALL_DIR" ] && [ ! -L "$INSTALL_DIR" ] && [ -f "$INSTALL_DIR/.neoquest-installed" ]; then
    return 0
  fi
  die "Refusing to modify existing $INSTALL_DIR (missing NeoQuest installer marker .neoquest-installed)."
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

# 1. Verify we will not clobber an unrelated command or program directory
check_bin_ownership
check_install_dir_ownership

# 2. Prepare staging directory on the same filesystem as INSTALL_DIR
mkdir -p "$DATA_HOME" "$BIN_DIR"
TMP_ROOT=$(mktemp -d "$DATA_HOME/.neoquest-stage.XXXXXX")
STAGE_DIR="$TMP_ROOT/release"
mkdir -p "$STAGE_DIR"

# 3. Download and extract NeoQuest game files
SOURCE_URL="${NEOQUEST_SOURCE_URL:-https://github.com/$NEOQUEST_REPO/archive/refs/heads/$NEOQUEST_REF.tar.gz}"
SRC_TAR="$TMP_ROOT/neoquest-src.tar.gz"
printf 'Downloading NeoQuest...\n'
download_file "$SOURCE_URL" "$SRC_TAR" || die "Failed to download NeoQuest from $SOURCE_URL"

EXTRACT_DIR="$TMP_ROOT/src"
mkdir -p "$EXTRACT_DIR"
tar -xzf "$SRC_TAR" -C "$EXTRACT_DIR" || die "Failed to extract NeoQuest archive (corrupted or incomplete download)."

# Handle both top-level-folder tarballs (GitHub archive) and flat tarballs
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
cp -R "$TOP_DIR/plugin" "$STAGE_DIR/plugin"
mkdir -p "$STAGE_DIR/scripts"
cp "$TOP_DIR/scripts/neoquest" "$STAGE_DIR/scripts/neoquest"
chmod +x "$STAGE_DIR/scripts/neoquest"
if [ -f "$TOP_DIR/LICENSE" ]; then
  cp "$TOP_DIR/LICENSE" "$STAGE_DIR/LICENSE"
fi
printf 'neoquest-installed\n' > "$STAGE_DIR/.neoquest-installed"

# 4. Check for system Neovim >= 0.9; bundle pinned v0.12.7 if absent
SYS_NVIM=$(command -v nvim 2>/dev/null || true)
NEED_BUNDLE=1
if [ -n "$SYS_NVIM" ] && [ "${NEOQUEST_FORCE_BUNDLED_NVIM:-0}" != "1" ]; then
  if nvim_version_ok "$SYS_NVIM"; then
    NEED_BUNDLE=0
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
fi

# 5. Verify the staged installation actually launches (including Arcade) before activating
if ! "$STAGE_DIR/scripts/neoquest" --self-test >/dev/null 2>&1; then
  die "Staged NeoQuest failed launch verification; existing installation (if any) was not modified."
fi

# 6. Crash-safe activation:
#    - Publish complete new release under $INSTALL_DIR/releases/$REL_ID (previous release untouched).
#    - Atomically swap $BIN_PATH symlink to the new release's launcher file via rename(2).
#    - Only AFTER $BIN_PATH points to the new release, prune superseded releases.
mkdir -p "$INSTALL_DIR/releases"
if [ ! -f "$INSTALL_DIR/.neoquest-installed" ]; then
  printf 'neoquest-installed\n' > "$INSTALL_DIR/.neoquest-installed"
fi

REL_ID="rel-$(date +%s)-$$"
REL_DIR="$INSTALL_DIR/releases/$REL_ID"
mv "$STAGE_DIR" "$REL_DIR" || die "Failed to publish staged NeoQuest release."

TMP_LINK="$BIN_DIR/.neoquest.link.$$"
ln -s "$REL_DIR/scripts/neoquest" "$TMP_LINK" || die "Failed to create launcher symlink."
mv -f "$TMP_LINK" "$BIN_PATH" || die "Failed to activate launcher symlink."
TMP_LINK=""

# Prune older releases (never removing the newly active REL_DIR)
for _old in "$INSTALL_DIR/releases"/*; do
  if [ -d "$_old" ] && [ "$_old" != "$REL_DIR" ]; then
    rm -rf "$_old" 2>/dev/null || true
  fi
done
# Clean any legacy flat-layout directories left by earlier installer versions
for _leg in lua plugin scripts nvim LICENSE; do
  if [ -e "$INSTALL_DIR/$_leg" ]; then
    rm -rf "${INSTALL_DIR:?}/$_leg" 2>/dev/null || true
  fi
done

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
