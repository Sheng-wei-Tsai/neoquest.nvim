#!/bin/sh
# NeoQuest one-line installer (POSIX sh, no sudo).
# Publishes unique releases under ${XDG_DATA_HOME:-$HOME/.local/share}/neoquest/releases
# and atomically switches $HOME/.local/bin/neoquest without deleting user files or using locks.
set -eu

# The braces make sh read the whole script first, so a cut-off download runs nothing.
{

NEOQUEST_REPO="${NEOQUEST_REPO:-Sheng-wei-Tsai/neoquest.nvim}"
NEOQUEST_REF="${NEOQUEST_REF:-stable}"
NVIM_VERSION="v0.12.7"
# Duel helper release. "none" installs single-player only.
LINK_VERSION="${NEOQUEST_LINK_VERSION:-0.2.0}"

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="$DATA_HOME/neoquest"
RELEASES_DIR="$INSTALL_DIR/releases"
BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/neoquest"

TMP_ROOT=""
TMP_LINK_DIR=""

# shellcheck disable=SC2329 # called by the trap below
cleanup() {
  if [ -n "$TMP_LINK_DIR" ] && [ -d "$TMP_LINK_DIR" ]; then
    rm -rf "$TMP_LINK_DIR" 2>/dev/null || true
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

rand_hex() {
  if [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
    od -An -tx1 -N4 /dev/urandom 2>/dev/null | tr -d ' \t\n'
  else
    awk 'BEGIN{srand(); printf "%08x", int(rand() * 4294967295)}'
  fi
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
  if [ "$_nv_maj" -eq 0 ] 2>/dev/null && [ "$_nv_min" -ge 10 ] 2>/dev/null; then
    return 0
  fi
  return 1
}

nvim_is_pinned() {
  _np_bin="$1"
  [ -x "$_np_bin" ] || return 1
  _np_line=$("$_np_bin" --version 2>/dev/null | head -n 1) || return 1
  case "$_np_line" in
    "NVIM $NVIM_VERSION"|"NVIM $NVIM_VERSION "*) return 0 ;;
  esac
  return 1
}

find_existing_bundled_nvim() {
  [ ! -L "$RELEASES_DIR" ] && [ -d "$RELEASES_DIR" ] || return 1
  for _cand in "$RELEASES_DIR/nvim-$NVIM_VERSION-"*; do
    [ ! -L "$_cand" ] && [ -d "$_cand" ] || continue
    [ ! -L "$_cand/bin" ] && [ ! -L "$_cand/bin/nvim" ] || continue
    if nvim_is_pinned "$_cand/bin/nvim"; then
      printf '%s\n' "$_cand"
      return 0
    fi
  done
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

is_managed_bin_link() {
  [ -L "$1" ] || return 1
  _mb_target=$(readlink "$1" 2>/dev/null || true)
  case "$_mb_target" in
    *"/.."*|*"../"*) return 1 ;;
    "$RELEASES_DIR/rel-"*"/scripts/neoquest") return 0 ;;
  esac
  return 1
}

check_paths() {
  if [ -e "$BIN_PATH" ] || [ -L "$BIN_PATH" ]; then
    is_managed_bin_link "$BIN_PATH" \
      || die "Refusing to replace existing $BIN_PATH (not a symlink into $RELEASES_DIR)."
  fi
  if [ -L "$INSTALL_DIR" ]; then
    die "Refusing to follow symlink at $INSTALL_DIR."
  fi
  if [ -e "$INSTALL_DIR" ] && [ ! -d "$INSTALL_DIR" ]; then
    die "Refusing to modify non-directory $INSTALL_DIR."
  fi
  if [ -L "$RELEASES_DIR" ]; then
    die "Refusing to follow symlink at $RELEASES_DIR."
  fi
  if [ -e "$RELEASES_DIR" ] && [ ! -d "$RELEASES_DIR" ]; then
    die "Refusing to modify non-directory $RELEASES_DIR."
  fi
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
      die "Unsupported platform ($_da_os $_da_arch). Please install Neovim >= 0.10 via your package manager first."
      ;;
  esac
}

# Fails (without stopping the install) when there is no prebuilt helper for this machine.
detect_link_asset() {
  case "$(uname -s):$(uname -m)" in
    Darwin:arm64|Darwin:aarch64)
      LINK_ASSET="neoquest-link-darwin-arm64"
      LINK_SHA256="01ab02d44613f475a237cce40ef0987fae54e4fc520b710d6214af73b6d9900e"
      ;;
    Darwin:x86_64)
      LINK_ASSET="neoquest-link-darwin-amd64"
      LINK_SHA256="1eb128c65c99ce8777f87fdaa23b76b27bf6ac3c8312fd5778125b529eccf0f3"
      ;;
    Linux:arm64|Linux:aarch64)
      LINK_ASSET="neoquest-link-linux-arm64"
      LINK_SHA256="867e690c053e74996604dd7e632e392f6f68a2022a6526d0d5f3aac5742cb186"
      ;;
    Linux:x86_64|Linux:amd64)
      LINK_ASSET="neoquest-link-linux-amd64"
      LINK_SHA256="5b454ac15df85b7cd9b71ee9da2076efe5cee850618c2978755ac091d452cb2e"
      ;;
    *) return 1 ;;
  esac
}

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

  env HOME="$_vs_home" \
    XDG_DATA_HOME="$_vs_home/data" \
    XDG_CONFIG_HOME="$_vs_home/config" \
    XDG_STATE_HOME="$_vs_home/state" \
    TERM="xterm-256color" \
    PATH="$_vs_shim:$PATH" \
    "$_vs_stage/scripts/neoquest" >/dev/null 2>&1
}

# 1. Verify paths without touching any existing files
check_paths

# 2. Prepare staging workspace on the same filesystem as DATA_HOME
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
if [ -f "$TOP_DIR/link/internal/deck/deck.json" ]; then
  mkdir -p "$STAGE_DIR/link/internal/deck"
  cp "$TOP_DIR/link/internal/deck/deck.json" "$STAGE_DIR/link/internal/deck/deck.json"
fi

# 3b. Duel helper (neoquest-link), pinned by version and SHA-256.
#     The pins come from the install.sh of the downloaded game: this script is often newer than that
#     game, and the two only work as a pair.
#     A failure here must NEVER break the single-player install.
if [ -z "${NEOQUEST_LINK_VERSION:-}" ]; then
  # shellcheck disable=SC2016 # the pattern matches the text of that line, not its value
  LINK_VERSION=$(sed -n 's/^LINK_VERSION="${NEOQUEST_LINK_VERSION:-\([0-9.]*\)}"$/\1/p' "$TOP_DIR/install.sh" 2>/dev/null || true)
fi
if [ "${LINK_VERSION:-none}" = "none" ]; then
  printf 'Note: Duel helper is not included (single-player ready).\n'
elif ! detect_link_asset; then
  printf 'Note: no Duel helper for this platform (single-player ready).\n'
else
  LINK_URL="${NEOQUEST_LINK_URL:-https://github.com/$NEOQUEST_REPO/releases/download/link-v$LINK_VERSION/$LINK_ASSET}"
  LINK_SHA256="${NEOQUEST_LINK_SHA256:-$(sed -n "/LINK_ASSET=\"$LINK_ASSET\"/{n;s/.*LINK_SHA256=\"\([0-9a-f]*\)\".*/\1/p;}" "$TOP_DIR/install.sh" 2>/dev/null || true)}"
  LINK_TMP="$TMP_ROOT/neoquest-link"
  printf 'Downloading Duel helper %s...\n' "$LINK_VERSION"
  # Subshell: download_file may call die, which must not stop the install.
  if ! ( trap - EXIT; download_file "$LINK_URL" "$LINK_TMP" ); then
    printf 'Warning: Duel helper download failed; single-player installed without Duel. Run this installer again to retry.\n' >&2
  elif [ "$(sha256_file "$LINK_TMP")" != "$LINK_SHA256" ]; then
    printf 'Warning: Duel helper SHA-256 mismatch; single-player installed without Duel.\n' >&2
  elif ! { chmod +x "$LINK_TMP" && "$LINK_TMP" version >/dev/null 2>&1; }; then
    printf 'Warning: Duel helper cannot run on this system; single-player installed without Duel.\n' >&2
  else
    mkdir -p "$STAGE_DIR/bin"
    mv "$LINK_TMP" "$STAGE_DIR/bin/neoquest-link"
    if [ -f "$TOP_DIR/link/THIRD_PARTY_NOTICES" ]; then
      cp "$TOP_DIR/link/THIRD_PARTY_NOTICES" "$STAGE_DIR/bin/THIRD_PARTY_NOTICES"
    fi
    printf 'Installed Duel helper (neoquest-link %s).\n' "$LINK_VERSION"
  fi
fi

# 4. Use system Neovim >= 0.10, reuse pinned bundled Neovim, or download pinned v0.12.7
SYS_NVIM=$(command -v nvim 2>/dev/null || true)
VERIFY_NVIM=""
NEW_NVIM_DIR=""

if [ -n "$SYS_NVIM" ] && [ "${NEOQUEST_FORCE_BUNDLED_NVIM:-0}" != "1" ] && nvim_version_ok "$SYS_NVIM"; then
  VERIFY_NVIM="$SYS_NVIM"
  printf 'Using system Neovim: %s\n' "$SYS_NVIM"
  if REUSED_NVIM=$(find_existing_bundled_nvim); then
    ln -s "$REUSED_NVIM" "$STAGE_DIR/nvim"
  fi
elif REUSED_NVIM=$(find_existing_bundled_nvim); then
  ln -s "$REUSED_NVIM" "$STAGE_DIR/nvim"
  VERIFY_NVIM="$REUSED_NVIM/bin/nvim"
  printf 'Reusing bundled Neovim %s: %s\n' "$NVIM_VERSION" "$REUSED_NVIM"
else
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
    printf 'Please install Neovim >= 0.10 via your system package manager (e.g. apt, apk, dnf, or brew) and re-run install.sh.\n' >&2
    exit 1
  fi
  NEW_NVIM_DIR="$STAGE_DIR/nvim"
  VERIFY_NVIM="$STAGE_DIR/nvim/bin/nvim"
fi

# 5. Installer-owned launch verification in disposable HOME/XDG dirs
if ! verify_staged_release "$STAGE_DIR" "$VERIFY_NVIM"; then
  die "Staged NeoQuest failed launch verification; existing installation (if any) was not modified."
fi

# 6. Publish unique release folder (and unique bundled Neovim folder if downloaded), never overwriting
RUN_ID="$(date +%s)-$$-$(rand_hex)"
REL_DIR="$RELEASES_DIR/rel-$RUN_ID"
mkdir -p "$RELEASES_DIR"

if [ -n "$NEW_NVIM_DIR" ]; then
  PUB_NVIM_DIR="$RELEASES_DIR/nvim-$NVIM_VERSION-$RUN_ID"
  [ ! -e "$PUB_NVIM_DIR" ] || die "Collision publishing $PUB_NVIM_DIR."
  mv "$NEW_NVIM_DIR" "$PUB_NVIM_DIR" || die "Failed to publish bundled Neovim."
  ln -s "$PUB_NVIM_DIR" "$STAGE_DIR/nvim" || die "Failed to link bundled Neovim into release."
fi

[ ! -e "$REL_DIR" ] || die "Collision publishing $REL_DIR."
mv "$STAGE_DIR" "$REL_DIR" || die "Failed to publish staged NeoQuest release."

# 7. Atomically switch the command symlink (temp symlink lives inside our own mktemp dir)
check_paths
TMP_LINK_DIR=$(mktemp -d "$BIN_DIR/.neoquest-link.XXXXXX")
ln -s "$REL_DIR/scripts/neoquest" "$TMP_LINK_DIR/neoquest" || die "Failed to create launcher symlink."
mv -f "$TMP_LINK_DIR/neoquest" "$BIN_PATH" || die "Failed to activate launcher symlink."

# 8. Confirm command resolves and runs before reporting success
if [ ! -x "$BIN_PATH" ] || ! "$BIN_PATH" --version >/dev/null 2>&1; then
  die "Activation check failed: $BIN_PATH does not resolve to a runnable NeoQuest command."
fi

printf 'NeoQuest installed to %s\n' "$REL_DIR"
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
exit 0
}
