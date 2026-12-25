#!/bin/sh
# Tests for install.sh and scripts/neoquest using isolated temp HOME dirs and file:// sources.
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

REAL_NVIM=$(command -v nvim) || fail "nvim must be on PATH to run tests/install.sh"

# Build a local source tarball of this repo
SRC_STAGE="$TEST_ROOT/src-stage/neoquest.nvim-master"
mkdir -p "$SRC_STAGE/scripts"
cp -R "$REPO_ROOT/lua" "$SRC_STAGE/lua"
cp -R "$REPO_ROOT/plugin" "$SRC_STAGE/plugin"
cp "$REPO_ROOT/scripts/neoquest" "$SRC_STAGE/scripts/neoquest"
cp "$REPO_ROOT/LICENSE" "$SRC_STAGE/LICENSE"
SRC_TAR="$TEST_ROOT/neoquest-src.tar.gz"
tar -czf "$SRC_TAR" -C "$TEST_ROOT/src-stage" "neoquest.nvim-master"

# Build a second version source tarball for update testing
SRC_STAGE_V2="$TEST_ROOT/src-stage-v2/neoquest.nvim-master"
mkdir -p "$SRC_STAGE_V2/scripts"
cp -R "$REPO_ROOT/lua" "$SRC_STAGE_V2/lua"
cp -R "$REPO_ROOT/plugin" "$SRC_STAGE_V2/plugin"
sed 's/NEOQUEST_VERSION="0.3.0"/NEOQUEST_VERSION="0.3.1-updated"/' "$REPO_ROOT/scripts/neoquest" > "$SRC_STAGE_V2/scripts/neoquest"
chmod +x "$SRC_STAGE_V2/scripts/neoquest"
SRC_TAR_V2="$TEST_ROOT/neoquest-src-v2.tar.gz"
tar -czf "$SRC_TAR_V2" -C "$TEST_ROOT/src-stage-v2" "neoquest.nvim-master"

# Build a truncated/corrupted source tarball
TRUNC_TAR="$TEST_ROOT/truncated.tar.gz"
dd if="$SRC_TAR" of="$TRUNC_TAR" bs=1 count=128 2>/dev/null

# Build a local bundled-nvim tarball wrapping the host's real nvim (fast, offline, authentic)
NVIM_STAGE="$TEST_ROOT/nvim-stage/nvim-bundled/bin"
mkdir -p "$NVIM_STAGE"
cat > "$NVIM_STAGE/nvim" <<EOF
#!/bin/sh
exec "$REAL_NVIM" "\$@"
EOF
chmod +x "$NVIM_STAGE/nvim"
NVIM_TAR="$TEST_ROOT/nvim-bundled.tar.gz"
tar -czf "$NVIM_TAR" -C "$TEST_ROOT/nvim-stage" "nvim-bundled"
NVIM_SHA=$(sha256_file "$NVIM_TAR")

# Build an unrunnable bundled-nvim tarball (simulates musl/glibc failure)
BAD_NVIM_STAGE="$TEST_ROOT/bad-nvim-stage/nvim-bad/bin"
mkdir -p "$BAD_NVIM_STAGE"
cat > "$BAD_NVIM_STAGE/nvim" <<'EOF'
#!/bin/sh
exit 127
EOF
chmod +x "$BAD_NVIM_STAGE/nvim"
BAD_NVIM_TAR="$TEST_ROOT/nvim-bad.tar.gz"
tar -czf "$BAD_NVIM_TAR" -C "$TEST_ROOT/bad-nvim-stage" "nvim-bad"
BAD_NVIM_SHA=$(sha256_file "$BAD_NVIM_TAR")

# Create a minimal PATH directory that contains standard tools EXCEPT nvim
NO_NVIM_BIN="$TEST_ROOT/no-nvim-bin"
mkdir -p "$NO_NVIM_BIN"
for tool in sh env cp mv rm mkdir mktemp tar chmod cat grep sed awk cut head printf ln readlink dirname basename uname sha256sum shasum; do
  _tp=$(command -v "$tool" 2>/dev/null || true)
  if [ -n "$_tp" ]; then
    ln -sf "$_tp" "$NO_NVIM_BIN/$tool"
  fi
done

# -------------------------------------------------------------------------
# Test 1: Fresh install WITHOUT nvim on PATH (bundles nvim, verifies SHA-256)
# -------------------------------------------------------------------------
H1="$TEST_ROOT/home1"
mkdir -p "$H1"
OUT1=$(env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$NVIM_SHA" \
  sh "$REPO_ROOT/install.sh") || fail "Test 1: fresh install without nvim failed"

[ -x "$H1/.local/bin/neoquest" ] || fail "Test 1: command missing"
[ -x "$H1/data/neoquest/nvim/bin/nvim" ] || fail "Test 1: bundled nvim missing"
printf '%s\n' "$OUT1" | grep -q 'export PATH=' || fail "Test 1: expected PATH instruction"

env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --version | grep -q 'neoquest 0.3.0' || fail "Test 1: --version failed"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --self-test || fail "Test 1: --self-test failed without system nvim"

# Unknown subcommand exits 2
set +e
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" bogus >/dev/null 2>&1
RC_UNKNOWN=$?
set -e
[ "$RC_UNKNOWN" -eq 2 ] || fail "Test 1: unknown subcommand exited $RC_UNKNOWN, expected 2"
printf 'PASS Test 1: fresh install without nvim on PATH + unknown arg exit 2\n'

# -------------------------------------------------------------------------
# Test 2: Reuse system nvim >= 0.9 (does NOT download bundled nvim)
# -------------------------------------------------------------------------
H2="$TEST_ROOT/home2"
mkdir -p "$H2"
env HOME="$H2" XDG_DATA_HOME="$H2/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-not-download.tar.gz" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 2: install reusing system nvim failed"
[ ! -e "$H2/data/neoquest/nvim" ] || fail "Test 2: should not bundle nvim when system nvim >= 0.9 exists"
env HOME="$H2" XDG_DATA_HOME="$H2/data" "$H2/.local/bin/neoquest" --self-test || fail "Test 2: self-test failed"
printf 'PASS Test 2: reuse system nvim\n'

# -------------------------------------------------------------------------
# Test 3: Bad checksum fails and leaves no broken command
# -------------------------------------------------------------------------
H3="$TEST_ROOT/home3"
mkdir -p "$H3"
if env -i HOME="$H3" XDG_DATA_HOME="$H3/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="0000000000000000000000000000000000000000000000000000000000000000" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 3: bad checksum should have failed"
fi
[ ! -e "$H3/.local/bin/neoquest" ] || fail "Test 3: broken command left behind"
[ ! -e "$H3/data/neoquest" ] || fail "Test 3: broken install dir left behind"
printf 'PASS Test 3: bad checksum rejected cleanly\n'

# -------------------------------------------------------------------------
# Test 4: Unrunnable bundled nvim (musl/old glibc simulation) leaves no command
# -------------------------------------------------------------------------
H4="$TEST_ROOT/home4"
mkdir -p "$H4"
BAD_OUT=$(env -i HOME="$H4" XDG_DATA_HOME="$H4/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$BAD_NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$BAD_NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" 2>&1 || true)
[ ! -e "$H4/.local/bin/neoquest" ] || fail "Test 4: broken command left behind on unrunnable nvim"
printf '%s\n' "$BAD_OUT" | grep -qi 'package manager' || fail "Test 4: missing system package suggestion"
printf 'PASS Test 4: unrunnable bundled nvim reports package manager hint cleanly\n'

# -------------------------------------------------------------------------
# Test 5: Interrupted/corrupted download during update preserves old version
# -------------------------------------------------------------------------
if env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$TRUNC_TAR" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 5: truncated tarball should have failed"
fi
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --version | grep -q 'neoquest 0.3.0' || fail "Test 5: old install broke after failed update"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --self-test || fail "Test 5: old install failed self-test"
printf 'PASS Test 5: interrupted download keeps old version working\n'

# -------------------------------------------------------------------------
# Test 6: Clean update replaces version
# -------------------------------------------------------------------------
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 6: update failed"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --version | grep -q '0.3.1-updated' || fail "Test 6: updated version not active"
printf 'PASS Test 6: update replaces version cleanly\n'

# -------------------------------------------------------------------------
# Test 7: Paths with spaces work end-to-end
# -------------------------------------------------------------------------
H7="$TEST_ROOT/home with spaces"
D7="$TEST_ROOT/data with spaces"
mkdir -p "$H7" "$D7"
env HOME="$H7" XDG_DATA_HOME="$D7" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 7: install failed with spaces in path"
env HOME="$H7" XDG_DATA_HOME="$D7" \
  "$H7/.local/bin/neoquest" --self-test || fail "Test 7: self-test failed with spaces in path"
printf 'PASS Test 7: paths with spaces\n'

# -------------------------------------------------------------------------
# Test 8: Refuse to overwrite foreign $HOME/.local/bin/neoquest
# -------------------------------------------------------------------------
H8="$TEST_ROOT/home8"
mkdir -p "$H8/.local/bin"
printf '#!/bin/sh\necho custom-user-script\n' > "$H8/.local/bin/neoquest"
chmod +x "$H8/.local/bin/neoquest"
if env HOME="$H8" XDG_DATA_HOME="$H8/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 8: installer should refuse to overwrite foreign command"
fi
grep -q 'custom-user-script' "$H8/.local/bin/neoquest" || fail "Test 8: foreign command was altered"
printf 'PASS Test 8: refuses to replace foreign command\n'

# -------------------------------------------------------------------------
# Test 9: Uninstall deletes installer files and preserves saves
# -------------------------------------------------------------------------
mkdir -p "$H1/data/nvim"
printf '{"version":1,"xp":999}\n' > "$H1/data/nvim/neoquest_arcade.json"
UOUT=$(env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" uninstall) || fail "Test 9: uninstall failed"
[ ! -e "$H1/.local/bin/neoquest" ] || fail "Test 9: command symlink still exists"
[ ! -e "$H1/data/neoquest" ] || fail "Test 9: install dir still exists"
[ -f "$H1/data/nvim/neoquest_arcade.json" ] || fail "Test 9: save file was deleted!"
grep -q '"xp":999' "$H1/data/nvim/neoquest_arcade.json" || fail "Test 9: save file contents altered!"
printf '%s\n' "$UOUT" | grep -q 'neoquest_arcade.json' || fail "Test 9: uninstall did not print save location"
printf 'PASS Test 9: uninstall removes program and keeps saves\n'
