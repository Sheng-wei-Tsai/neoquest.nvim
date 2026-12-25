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
for tool in sh env cp mv rm rmdir mkdir mktemp tar chmod cat grep sed awk cut head printf ln readlink dirname basename uname sha256sum shasum date find ps sleep wc tr; do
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
BUNDLED_NVIM=$(find "$H1/data/neoquest/releases" -path '*/nvim/bin/nvim' -type f | head -n 1)
[ -n "$BUNDLED_NVIM" ] && [ -x "$BUNDLED_NVIM" ] || fail "Test 1: bundled nvim missing"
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
BUNDLED_H2=$(find "$H2/data/neoquest" -path '*/nvim/bin/nvim' -type f | head -n 1)
[ -z "$BUNDLED_H2" ] || fail "Test 2: should not bundle nvim when system nvim >= 0.9 exists"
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

# -------------------------------------------------------------------------
# Test 10 (Finding 1): Refuse to touch unmarked existing $XDG_DATA_HOME/neoquest
# -------------------------------------------------------------------------
H10="$TEST_ROOT/home10"
mkdir -p "$H10/data/neoquest"
printf 'important unrelated user notes\n' > "$H10/data/neoquest/notes"
OUT10=$(env HOME="$H10" XDG_DATA_HOME="$H10/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" 2>&1 || true)
if [ -e "$H10/.local/bin/neoquest" ]; then
  fail "Test 10: installer installed over unmarked existing program folder"
fi
[ -f "$H10/data/neoquest/notes" ] || fail "Test 10: unrelated notes file was deleted!"
grep -q 'important unrelated user notes' "$H10/data/neoquest/notes" || fail "Test 10: notes file altered!"
printf '%s\n' "$OUT10" | grep -qi 'marker\|exist\|refus' || fail "Test 10: missing clear refusal explanation: $OUT10"
printf 'PASS Test 10 (F1): refuses unmarked existing program folder and preserves files\n'

# -------------------------------------------------------------------------
# Test 11 (Finding 2): TERM at EVERY swap step keeps old or new copy runnable
# -------------------------------------------------------------------------
H11="$TEST_ROOT/home11"
mkdir -p "$H11"
env HOME="$H11" XDG_DATA_HOME="$H11/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 11: initial install failed"

for _step in mv_release ln_link mv_bin rm_old; do
  HOOK_DIR="$TEST_ROOT/hooks_$_step"
  mkdir -p "$HOOK_DIR"
  case "$_step" in
    mv_release)
      cat > "$HOOK_DIR/mv" <<'EOF'
#!/bin/sh
/bin/mv "$@"
_rc=$?
case "$*" in *"/releases/"*|*"/backup"*) kill -TERM "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$HOOK_DIR/mv"
      ;;
    ln_link)
      cat > "$HOOK_DIR/ln" <<'EOF'
#!/bin/sh
/bin/ln "$@"
_rc=$?
case "$*" in *".neoquest.link."*) kill -TERM "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$HOOK_DIR/ln"
      ;;
    mv_bin)
      cat > "$HOOK_DIR/mv" <<'EOF'
#!/bin/sh
/bin/mv "$@"
_rc=$?
case "$*" in *"/.local/bin/neoquest"*) kill -TERM "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$HOOK_DIR/mv"
      ;;
    rm_old)
      cat > "$HOOK_DIR/rm" <<'EOF'
#!/bin/sh
case "$*" in *"/releases/"*) /bin/rm "$@"; _rc=$?; kill -TERM "$PPID" 2>/dev/null || true; sleep 0.2; exit $_rc ;; esac
exec /bin/rm "$@"
EOF
      chmod +x "$HOOK_DIR/rm"
      ;;
  esac

  # Run update with TERM injected at this step (expected to be terminated or succeed if after swap)
  env HOME="$H11" XDG_DATA_HOME="$H11/data" PATH="$HOOK_DIR:$PATH" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
    sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 || true

  # Invariant: $BIN_PATH must NOT dangle, and --version + --self-test MUST succeed
  [ -x "$H11/.local/bin/neoquest" ] || fail "Test 11 ($_step): neoquest command missing or dangling after TERM"
  env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --version >/dev/null \
    || fail "Test 11 ($_step): --version failed after TERM"
  env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --self-test \
    || fail "Test 11 ($_step): --self-test failed after TERM"

  # A clean rerun must recover to v1 cleanly before the next step test
  env HOME="$H11" XDG_DATA_HOME="$H11/data" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 11 ($_step): recovery rerun failed"
done
printf 'PASS Test 11 (F2): TERM at every swap step preserves a runnable copy\n'

# -------------------------------------------------------------------------
# Test 12 (Finding 3): --self-test exits non-zero on failure; bad package rejected
# -------------------------------------------------------------------------
BAD_PKG_STAGE="$TEST_ROOT/bad-pkg/neoquest.nvim-master"
mkdir -p "$BAD_PKG_STAGE/scripts"
cp -R "$REPO_ROOT/lua" "$BAD_PKG_STAGE/lua"
rm -rf "$BAD_PKG_STAGE/lua/neoquest/arcade"
cp -R "$REPO_ROOT/plugin" "$BAD_PKG_STAGE/plugin"
cp "$REPO_ROOT/scripts/neoquest" "$BAD_PKG_STAGE/scripts/neoquest"
chmod +x "$BAD_PKG_STAGE/scripts/neoquest"
BAD_PKG_TAR="$TEST_ROOT/bad-pkg.tar.gz"
tar -czf "$BAD_PKG_TAR" -C "$TEST_ROOT/bad-pkg" "neoquest.nvim-master"

# Direct --self-test on broken checkout MUST exit non-zero
if "$BAD_PKG_STAGE/scripts/neoquest" --self-test >/dev/null 2>&1; then
  fail "Test 12: --self-test returned 0 on package missing arcade module"
fi

# Updating over working H11 with broken package MUST fail and keep H11 working
if env HOME="$H11" XDG_DATA_HOME="$H11/data" \
  NEOQUEST_SOURCE_URL="file://$BAD_PKG_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 12: installer accepted package missing arcade module"
fi
env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --self-test \
  || fail "Test 12: working install broke after rejected bad package"
printf 'PASS Test 12 (F3): --self-test exits non-zero and installer rejects broken package\n'

# -------------------------------------------------------------------------
# Test 13 (Hollow smoke save check): verify_save must fail non-zero on empty/incomplete save
# -------------------------------------------------------------------------
H13="$TEST_ROOT/home13"
mkdir -p "$H13/data"
if "$REPO_ROOT/scripts/arcade-smoke.sh" --verify-save "$H13" "$H13/data" >/dev/null 2>&1; then
  fail "Test 13: smoke --verify-save returned 0 on empty save dir!"
fi
printf 'PASS Test 13 (hollow test fix): smoke save verification fails non-zero on empty save\n'

# -------------------------------------------------------------------------
# Test 14 (Item 1): Nested symlink refusal & foreign subdir preservation
# -------------------------------------------------------------------------
H14="$TEST_ROOT/home14"
mkdir -p "$H14"
env HOME="$H14" XDG_DATA_HOME="$H14/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 14: initial install failed"

# 14a: Symlinked releases -> must refuse and preserve external dir
EXT14="$TEST_ROOT/ext14"
mkdir -p "$EXT14/notes"
printf 'keep-external\n' > "$EXT14/notes/user"
mv "$H14/data/neoquest/releases" "$TEST_ROOT/rel14_aside"
ln -s "$EXT14" "$H14/data/neoquest/releases"
if env HOME="$H14" XDG_DATA_HOME="$H14/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 14a: installer followed symlinked releases directory"
fi
[ -f "$EXT14/notes/user" ] || fail "Test 14a: external file deleted through symlinked releases!"
grep -q 'keep-external' "$EXT14/notes/user" || fail "Test 14a: external file altered!"
rm -f "$H14/data/neoquest/releases"
mv "$TEST_ROOT/rel14_aside" "$H14/data/neoquest/releases"

# 14b: Unmarked or non-rel-* subdir inside releases -> must be preserved during update
mkdir -p "$H14/data/neoquest/releases/user-stuff"
printf 'keep-subdir\n' > "$H14/data/neoquest/releases/user-stuff/note"
env HOME="$H14" XDG_DATA_HOME="$H14/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 14b: update failed with foreign subdir in releases"
[ -f "$H14/data/neoquest/releases/user-stuff/note" ] || fail "Test 14b: unmarked subdir inside releases was deleted!"
printf 'PASS Test 14 (Item 1): symlinked releases refused and foreign subdirs preserved\n'

# -------------------------------------------------------------------------
# Test 15 (Item 2): Concurrent updates keep a runnable command + previous release + dead lock recovery
# -------------------------------------------------------------------------
H15="$TEST_ROOT/home15"
mkdir -p "$H15"
env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 15: initial install failed"

# 15a: Run two overlapping updates concurrently
env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 &
PID_A=$!
env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 &
PID_B=$!
wait "$PID_A" || true
wait "$PID_B" || true
[ -x "$H15/.local/bin/neoquest" ] || fail "Test 15a: command dangling after concurrent updates"
env HOME="$H15" XDG_DATA_HOME="$H15/data" "$H15/.local/bin/neoquest" --self-test \
  || fail "Test 15a: --self-test failed after concurrent updates"

# 15b: Updating keeps both active and previous release (2 rel-* directories)
env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 15b: update to v2 failed"
REL_COUNT=$(find "$H15/data/neoquest/releases" -mindepth 1 -maxdepth 1 -type d -name 'rel-*' | wc -l | tr -d ' ')
[ "$REL_COUNT" -ge 2 ] || fail "Test 15b: expected at least 2 releases kept (active + previous), got $REL_COUNT"

# 15c: Stale install lock from dead PID recovers cleanly
mkdir -p "$H15/data/.neoquest-install.lock"
printf '999999|Mon Jan  1 00:00:00 1990|dead\n' > "$H15/data/.neoquest-install.lock/owner"
env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 15c: failed to recover dead install lock"
printf 'PASS Test 15 (Item 2): serialized updates, active+previous retained, dead lock recovered\n'

# -------------------------------------------------------------------------
# Test 16 (Item 3): Installer's own verifier catches missing plugin/neoquest.lua & old broken package
# -------------------------------------------------------------------------
# 16a: Missing plugin/neoquest.lua
NOP_STAGE="$TEST_ROOT/nop-pkg/neoquest.nvim-master"
mkdir -p "$NOP_STAGE/scripts" "$NOP_STAGE/plugin"
cp -R "$REPO_ROOT/lua" "$NOP_STAGE/lua"
cp "$REPO_ROOT/scripts/neoquest" "$NOP_STAGE/scripts/neoquest"
chmod +x "$NOP_STAGE/scripts/neoquest"
NOP_TAR="$TEST_ROOT/nop-pkg.tar.gz"
tar -czf "$NOP_TAR" -C "$TEST_ROOT/nop-pkg" "neoquest.nvim-master"

if env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$NOP_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 16a: installer accepted package missing plugin/neoquest.lua"
fi

# 16b: Old broken launcher whose --self-test lies (exits 0) + missing lua/neoquest/arcade
OLD_BAD_STAGE="$TEST_ROOT/old-bad/neoquest.nvim-master"
mkdir -p "$OLD_BAD_STAGE/scripts"
cp -R "$REPO_ROOT/lua" "$OLD_BAD_STAGE/lua"
rm -rf "$OLD_BAD_STAGE/lua/neoquest/arcade"
cp -R "$REPO_ROOT/plugin" "$OLD_BAD_STAGE/plugin"
cat > "$OLD_BAD_STAGE/scripts/neoquest" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--self-test" ]; then exit 0; fi
NEOQUEST_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
export NEOQUEST_ROOT
exec nvim -u NONE -i NONE -n --noplugin \
  -c 'lua vim.g.neoquest_standalone=true; vim.opt.runtimepath:prepend(vim.env.NEOQUEST_ROOT)' \
  -c 'runtime plugin/neoquest.lua' -c 'NeoQuest arcade'
EOF
chmod +x "$OLD_BAD_STAGE/scripts/neoquest"
OLD_BAD_TAR="$TEST_ROOT/old-bad.tar.gz"
tar -czf "$OLD_BAD_TAR" -C "$TEST_ROOT/old-bad" "neoquest.nvim-master"

if env HOME="$H15" XDG_DATA_HOME="$H15/data" \
  NEOQUEST_SOURCE_URL="file://$OLD_BAD_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 16b: installer accepted old broken package with lying --self-test"
fi
[ ! -f "$H15/data/nvim/neoquest_arcade.json" ] || fail "Test 16: verification touched user save file!"
printf 'PASS Test 16 (Item 3): installer verifier rejects missing plugin and old broken package without touching saves\n'

# -------------------------------------------------------------------------
# Test 17 (Item 4): SIGKILL during first install always allows retry
# -------------------------------------------------------------------------
for _kstep in mkdir_rel mv_root ln_bin; do
  H17="$TEST_ROOT/home17_$_kstep"
  KHOOK="$TEST_ROOT/khook_$_kstep"
  mkdir -p "$H17" "$KHOOK"
  case "$_kstep" in
    mkdir_rel)
      cat > "$KHOOK/mkdir" <<'EOF'
#!/bin/sh
/bin/mkdir "$@"
_rc=$?
case "$*" in *"/neoquest/releases"*) kill -9 "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$KHOOK/mkdir"
      ;;
    mv_root)
      cat > "$KHOOK/mv" <<'EOF'
#!/bin/sh
/bin/mv "$@"
_rc=$?
case "$*" in *"/data/neoquest"*) kill -9 "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$KHOOK/mv"
      ;;
    ln_bin)
      cat > "$KHOOK/ln" <<'EOF'
#!/bin/sh
/bin/ln "$@"
_rc=$?
case "$*" in *".neoquest.link."*) kill -9 "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$KHOOK/ln"
      ;;
  esac
  env HOME="$H17" XDG_DATA_HOME="$H17/data" PATH="$KHOOK:$PATH" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 || true

  # Retry MUST succeed cleanly!
  env HOME="$H17" XDG_DATA_HOME="$H17/data" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 17 ($_kstep): retry after SIGKILL on first install failed"
  env HOME="$H17" XDG_DATA_HOME="$H17/data" "$H17/.local/bin/neoquest" --self-test \
    || fail "Test 17 ($_kstep): self-test failed after retry"
done
printf 'PASS Test 17 (Item 4): SIGKILL at every first-install boundary allows clean retry\n'
