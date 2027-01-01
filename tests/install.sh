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

# Snapshot all files & symlinks (type, target/sha256) under a directory for byte-identity checks
tree_digest() {
  _td_dir="$1"
  (
    cd "$_td_dir"
    find . | sort | while IFS= read -r _p; do
      if [ -L "$_p" ]; then
        printf 'L %s -> %s\n' "$_p" "$(readlink "$_p")"
      elif [ -f "$_p" ]; then
        printf 'F %s %s\n' "$_p" "$(sha256_file "$_p")"
      elif [ -d "$_p" ]; then
        printf 'D %s\n' "$_p"
      fi
    done
  )
}

# Never download the published Duel helper during tests; Test 17 covers it with local files.
export NEOQUEST_LINK_VERSION=none

REAL_NVIM=$(command -v nvim) || fail "nvim must be on PATH to run tests/install.sh"

# Build a local source tarball of this repo
SRC_STAGE="$TEST_ROOT/src-stage/neoquest.nvim-master"
mkdir -p "$SRC_STAGE/scripts" "$SRC_STAGE/link/internal/deck"
cp -R "$REPO_ROOT/lua" "$SRC_STAGE/lua"
cp -R "$REPO_ROOT/plugin" "$SRC_STAGE/plugin"
cp "$REPO_ROOT/scripts/neoquest" "$SRC_STAGE/scripts/neoquest"
cp "$REPO_ROOT/link/internal/deck/deck.json" "$SRC_STAGE/link/internal/deck/deck.json"
cp "$REPO_ROOT/LICENSE" "$SRC_STAGE/LICENSE"
SRC_TAR="$TEST_ROOT/neoquest-src.tar.gz"
tar -czf "$SRC_TAR" -C "$TEST_ROOT/src-stage" "neoquest.nvim-master"

# Build a second version source tarball for update testing
SRC_STAGE_V2="$TEST_ROOT/src-stage-v2/neoquest.nvim-master"
mkdir -p "$SRC_STAGE_V2/scripts" "$SRC_STAGE_V2/link/internal/deck"
cp -R "$REPO_ROOT/lua" "$SRC_STAGE_V2/lua"
cp -R "$REPO_ROOT/plugin" "$SRC_STAGE_V2/plugin"
cp "$REPO_ROOT/link/internal/deck/deck.json" "$SRC_STAGE_V2/link/internal/deck/deck.json"
sed 's/NEOQUEST_VERSION="0.10.0"/NEOQUEST_VERSION="0.10.1-updated"/' "$REPO_ROOT/scripts/neoquest" > "$SRC_STAGE_V2/scripts/neoquest"
chmod +x "$SRC_STAGE_V2/scripts/neoquest"
SRC_TAR_V2="$TEST_ROOT/neoquest-src-v2.tar.gz"
tar -czf "$SRC_TAR_V2" -C "$TEST_ROOT/src-stage-v2" "neoquest.nvim-master"

# Build a truncated/corrupted source tarball
TRUNC_TAR="$TEST_ROOT/truncated.tar.gz"
dd if="$SRC_TAR" of="$TRUNC_TAR" bs=1 count=128 2>/dev/null

# Build a local bundled-nvim tarball wrapping the host's real nvim and reporting pinned v0.12.7
NVIM_STAGE="$TEST_ROOT/nvim-stage/nvim-bundled/bin"
mkdir -p "$NVIM_STAGE"
cat > "$NVIM_STAGE/nvim" <<EOF
#!/bin/sh
if [ "\${1:-}" = "--version" ]; then
  printf 'NVIM v0.12.7\nBuild type: Release\n'
  exit 0
fi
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
for tool in sh env cp mv rm rmdir mkdir mktemp tar gzip chmod cat grep sed awk cut head printf ln readlink dirname basename uname sha256sum shasum date find sleep wc tr od du sort; do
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

[ -L "$H1/.local/bin/neoquest" ] && [ -x "$H1/.local/bin/neoquest" ] || fail "Test 1: command symlink missing"
BUNDLED_NVIM=$(find "$H1/data/neoquest/releases" -maxdepth 3 -path '*/nvim-v0.12.7-*/bin/nvim' -type f | head -n 1)
[ -n "$BUNDLED_NVIM" ] && [ -x "$BUNDLED_NVIM" ] || fail "Test 1: unique bundled nvim dir missing"
printf '%s\n' "$OUT1" | grep -q 'export PATH=' || fail "Test 1: expected PATH instruction"

env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --version | grep -q 'neoquest 0.10.0' || fail "Test 1: --version failed"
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
# Test 2: Reuse system nvim >= 0.10 (does NOT download bundled nvim)
# -------------------------------------------------------------------------
H2="$TEST_ROOT/home2"
mkdir -p "$H2"
env HOME="$H2" XDG_DATA_HOME="$H2/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-not-download.tar.gz" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 2: install reusing system nvim failed"
BUNDLED_H2=$(find "$H2/data/neoquest" -path '*/nvim*/bin/nvim' -type f | head -n 1)
[ -z "$BUNDLED_H2" ] || fail "Test 2: should not bundle nvim when system nvim >= 0.10 exists"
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
[ ! -e "$H3/.local/bin/neoquest" ] && [ ! -L "$H3/.local/bin/neoquest" ] || fail "Test 3: broken command left behind"
[ ! -e "$H3/data/neoquest" ] || fail "Test 3: broken install dir left behind"
printf 'PASS Test 3: bad checksum rejected cleanly\n'

# -------------------------------------------------------------------------
# Test 4: Unrunnable bundled nvim reports package manager hint cleanly
# -------------------------------------------------------------------------
H4="$TEST_ROOT/home4"
mkdir -p "$H4"
BAD_OUT=$(env -i HOME="$H4" XDG_DATA_HOME="$H4/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$BAD_NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$BAD_NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" 2>&1 || true)
[ ! -e "$H4/.local/bin/neoquest" ] && [ ! -L "$H4/.local/bin/neoquest" ] || fail "Test 4: broken command left behind"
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
  "$H1/.local/bin/neoquest" --version | grep -q 'neoquest 0.10.0' || fail "Test 5: old install broke after failed update"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --self-test || fail "Test 5: old install failed self-test"
printf 'PASS Test 5: interrupted download keeps old version working\n'

# -------------------------------------------------------------------------
# Test 6: Clean update switches version AND reuses pinned bundled Neovim
# -------------------------------------------------------------------------
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-reuse-bundled-nvim.tar.gz" \
  NEOQUEST_NVIM_SHA256="0000000000000000000000000000000000000000000000000000000000000000" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 6: update did not reuse installed bundled Neovim"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --version | grep -q '0.10.1-updated' || fail "Test 6: updated version not active"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --self-test || fail "Test 6: updated install failed self-test"
NVIM_DIRS=$(find "$H1/data/neoquest/releases" -mindepth 1 -maxdepth 1 -type d -name 'nvim-v0.12.7-*' | wc -l | tr -d ' ')
[ "$NVIM_DIRS" -eq 1 ] || fail "Test 6: expected 1 reused bundled nvim dir, got $NVIM_DIRS"
printf 'PASS Test 6: update switches version atomically and reuses pinned bundled Neovim\n'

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
# Test 8: Refuse to replace foreign command (regular file OR foreign symlink)
# -------------------------------------------------------------------------
H8="$TEST_ROOT/home8"
mkdir -p "$H8/.local/bin"
printf '#!/bin/sh\n# neoquest-managed-launcher\necho custom-user-script\n' > "$H8/.local/bin/neoquest"
chmod +x "$H8/.local/bin/neoquest"
if env HOME="$H8" XDG_DATA_HOME="$H8/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 8a: installer replaced regular file at BIN_PATH"
fi
grep -q 'custom-user-script' "$H8/.local/bin/neoquest" || fail "Test 8a: foreign file altered"

# Symlink pointing outside releases/ must also be refused
H8B="$TEST_ROOT/home8b"
mkdir -p "$H8B/.local/bin"
printf '#!/bin/sh\necho external\n' > "$H8B/other"
chmod +x "$H8B/other"
ln -s "$H8B/other" "$H8B/.local/bin/neoquest"
if env HOME="$H8B" XDG_DATA_HOME="$H8B/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 8b: installer replaced symlink outside releases/"
fi
[ "$(readlink "$H8B/.local/bin/neoquest")" = "$H8B/other" ] || fail "Test 8b: foreign symlink altered"
printf 'PASS Test 8: refuses to replace foreign command file or symlink\n'

# -------------------------------------------------------------------------
# Test 9 (Finding 6): uninstall removes ONLY command symlink, prints folder/size/saves/rm cmd,
# deletes NO folders, and reinstall afterward succeeds
# -------------------------------------------------------------------------
mkdir -p "$H1/data/nvim"
printf '{"v":1,"id":"t1","type":"round","lesson":"1.1","ms":1000,"keys":5,"crits":5,"kills":1,"day":"2026-12-25"}\n' > "$H1/data/nvim/neoquest_arcade.jsonl"
UOUT=$(env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" uninstall) || fail "Test 9: uninstall failed"
[ ! -e "$H1/.local/bin/neoquest" ] && [ ! -L "$H1/.local/bin/neoquest" ] || fail "Test 9: command symlink still exists"
[ -d "$H1/data/neoquest/releases" ] || fail "Test 9: uninstall deleted program folder!"
[ -f "$H1/data/nvim/neoquest_arcade.jsonl" ] || fail "Test 9: save file was deleted!"
printf '%s\n' "$UOUT" | grep -q "$H1/data/neoquest" || fail "Test 9: uninstall did not print program folder"
printf '%s\n' "$UOUT" | grep -q 'rm -rf' || fail "Test 9: uninstall did not print exact rm -rf command"
printf '%s\n' "$UOUT" | grep -q 'neoquest_arcade.jsonl' || fail "Test 9: uninstall did not print saves path"
printf '%s\n' "$UOUT" | grep -q 'nvim/neoquest/progress.json' || fail "Test 9: uninstall printed the wrong RPG save path"

# Reinstalling after uninstall with existing releases/foreign files MUST succeed!
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-reuse.tar.gz" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 9: reinstall after uninstall failed"
env -i HOME="$H1" XDG_DATA_HOME="$H1/data" PATH="$NO_NVIM_BIN" \
  "$H1/.local/bin/neoquest" --self-test || fail "Test 9: self-test failed after reinstall"
printf 'PASS Test 9 (Finding 6): uninstall removes only symlink, prints folder/size/saves/rm cmd, reinstall works\n'

# -------------------------------------------------------------------------
# Test 10 (Findings 1, 2, 6 & Part D): Foreign files & symlinks at EVERY managed path
# stay 100% byte-identical after install, update, failed install, and uninstall
# -------------------------------------------------------------------------
H10="$TEST_ROOT/home10"
VICTIM="$TEST_ROOT/victim10"
mkdir -p "$H10/data/neoquest/releases/rel-fake" \
  "$H10/data/neoquest/scripts" "$H10/data/neoquest/lua" "$H10/data/neoquest/plugin" "$H10/data/neoquest/nvim" \
  "$VICTIM/lock_target" "$VICTIM/rel_target" "$VICTIM/dir_target"

# Finding 1 repro: symlinked .neoquest-install.lock pointing to foreign dir with owner & .owner.mine
printf '999999|past|1\n' > "$VICTIM/lock_target/owner"
printf 'foreign-owner-file\n' > "$VICTIM/lock_target/.owner.mine"
ln -s "$VICTIM/lock_target" "$H10/data/.neoquest-install.lock"

# Finding 2 repro: legacy flat layout launcher + user notes in scripts, lua, plugin, nvim
printf '#!/bin/sh\n# neoquest-managed-launcher\nexit 0\n' > "$H10/data/neoquest/scripts/neoquest"
printf 'user-note-scripts\n' > "$H10/data/neoquest/scripts/notes.txt"
printf 'user-note-lua\n' > "$H10/data/neoquest/lua/notes.txt"
printf 'user-note-plugin\n' > "$H10/data/neoquest/plugin/notes.txt"
printf 'user-note-nvim\n' > "$H10/data/neoquest/nvim/notes.txt"
printf 'user-note-root\n' > "$H10/data/neoquest/private.txt"
printf 'user-note-rel\n' > "$H10/data/neoquest/releases/readme.txt"
printf 'user-note-fake\n' > "$H10/data/neoquest/releases/rel-fake/user.txt"
printf 'victim-rel\n' > "$VICTIM/rel_target/keep.txt"
printf 'victim-dir\n' > "$VICTIM/dir_target/keep.txt"
ln -s "$VICTIM/rel_target" "$H10/data/neoquest/releases/sym-foreign"
ln -s "$VICTIM/dir_target" "$H10/data/neoquest/sym-managed"

# Snapshot every foreign file & victim tree before install, update, failed install, uninstall
FOREIGN_BEFORE="$TEST_ROOT/f10_before"
VICTIM_BEFORE=$(tree_digest "$VICTIM")
{
  for _ff in \
    "$H10/data/neoquest/scripts/neoquest" \
    "$H10/data/neoquest/scripts/notes.txt" \
    "$H10/data/neoquest/lua/notes.txt" \
    "$H10/data/neoquest/plugin/notes.txt" \
    "$H10/data/neoquest/nvim/notes.txt" \
    "$H10/data/neoquest/private.txt" \
    "$H10/data/neoquest/releases/readme.txt" \
    "$H10/data/neoquest/releases/rel-fake/user.txt"; do
    printf '%s %s\n' "$_ff" "$(sha256_file "$_ff")"
  done
  printf 'L1 %s\n' "$(readlink "$H10/data/.neoquest-install.lock")"
  printf 'L2 %s\n' "$(readlink "$H10/data/neoquest/releases/sym-foreign")"
  printf 'L3 %s\n' "$(readlink "$H10/data/neoquest/sym-managed")"
} > "$FOREIGN_BEFORE"

# 1) Install over unmarked neoquest dir containing foreign files + symlinks
env HOME="$H10" XDG_DATA_HOME="$H10/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 10: install over existing neoquest dir failed"
# 2) Update
env HOME="$H10" XDG_DATA_HOME="$H10/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 10: update failed"
# 3) Failed install (truncated archive)
if env HOME="$H10" XDG_DATA_HOME="$H10/data" \
  NEOQUEST_SOURCE_URL="file://$TRUNC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 10: truncated archive should have failed"
fi
# 4) Uninstall
env HOME="$H10" XDG_DATA_HOME="$H10/data" \
  "$H10/.local/bin/neoquest" uninstall >/dev/null || fail "Test 10: uninstall failed"

FOREIGN_AFTER="$TEST_ROOT/f10_after"
VICTIM_AFTER=$(tree_digest "$VICTIM")
{
  for _ff in \
    "$H10/data/neoquest/scripts/neoquest" \
    "$H10/data/neoquest/scripts/notes.txt" \
    "$H10/data/neoquest/lua/notes.txt" \
    "$H10/data/neoquest/plugin/notes.txt" \
    "$H10/data/neoquest/nvim/notes.txt" \
    "$H10/data/neoquest/private.txt" \
    "$H10/data/neoquest/releases/readme.txt" \
    "$H10/data/neoquest/releases/rel-fake/user.txt"; do
    [ -f "$_ff" ] || fail "Test 10: foreign file disappeared: $_ff"
    printf '%s %s\n' "$_ff" "$(sha256_file "$_ff")"
  done
  printf 'L1 %s\n' "$(readlink "$H10/data/.neoquest-install.lock")"
  printf 'L2 %s\n' "$(readlink "$H10/data/neoquest/releases/sym-foreign")"
  printf 'L3 %s\n' "$(readlink "$H10/data/neoquest/sym-managed")"
} > "$FOREIGN_AFTER"

diff -u "$FOREIGN_BEFORE" "$FOREIGN_AFTER" || fail "Test 10: foreign files/symlinks changed!"
[ "$VICTIM_BEFORE" = "$VICTIM_AFTER" ] || fail "Test 10: victim symlink targets were modified!"

# Also verify symlink at INSTALL_DIR and symlink at INSTALL_DIR/releases are refused & target stays byte-identical
H10S="$TEST_ROOT/home10_sym"
mkdir -p "$H10S/data"
ln -s "$VICTIM/dir_target" "$H10S/data/neoquest"
if env HOME="$H10S" XDG_DATA_HOME="$H10S/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 10: symlinked INSTALL_DIR should be refused"
fi
H10R="$TEST_ROOT/home10_relsym"
mkdir -p "$H10R/data/neoquest"
ln -s "$VICTIM/rel_target" "$H10R/data/neoquest/releases"
if env HOME="$H10R" XDG_DATA_HOME="$H10R/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 10: symlinked releases dir should be refused"
fi
[ "$(tree_digest "$VICTIM")" = "$VICTIM_BEFORE" ] || fail "Test 10: symlink target modified on refused install!"
printf 'PASS Test 10 (Findings 1/2/6 & D): foreign tree & symlinks at every managed path byte-identical\n'

# -------------------------------------------------------------------------
# Test 11 (Part D): 3 overlapping installs with SIGKILL at random points always keep a working command
# -------------------------------------------------------------------------
H11="$TEST_ROOT/home11"
mkdir -p "$H11"
env HOME="$H11" XDG_DATA_HOME="$H11/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 11: initial install failed"

for _round in 1 2 3 4; do
  env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 &
  P1=$!
  env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 &
  P2=$!
  env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 &
  P3=$!
  # Kill at staggered delays to hit mid-run / publish / swap boundaries
  sleep "0.$((_round))"
  kill -9 "$P1" 2>/dev/null || true
  sleep 0.05
  kill -9 "$P2" 2>/dev/null || true
  wait "$P1" 2>/dev/null || true
  wait "$P2" 2>/dev/null || true
  wait "$P3" 2>/dev/null || true

  [ -L "$H11/.local/bin/neoquest" ] && [ -x "$H11/.local/bin/neoquest" ] || fail "Test 11 (round $_round): command broken after overlapping KILLs"
  env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --version >/dev/null || fail "Test 11: --version failed"
  env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --self-test || fail "Test 11: --self-test failed"
done

# Fresh install killed with SIGKILL at publish/link steps always allows retry
for _kstep in mkdir_rel mv_rel ln_bin; do
  H11F="$TEST_ROOT/home11_$_kstep"
  KHOOK="$TEST_ROOT/khook_$_kstep"
  mkdir -p "$H11F" "$KHOOK"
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
    mv_rel)
      cat > "$KHOOK/mv" <<'EOF'
#!/bin/sh
/bin/mv "$@"
_rc=$?
case "$*" in *"/releases/rel-"*) kill -9 "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$KHOOK/mv"
      ;;
    ln_bin)
      cat > "$KHOOK/ln" <<'EOF'
#!/bin/sh
/bin/ln "$@"
_rc=$?
case "$*" in *".neoquest-link."*) kill -9 "$PPID" 2>/dev/null || true; sleep 0.2 ;; esac
exit $_rc
EOF
      chmod +x "$KHOOK/ln"
      ;;
  esac
  env HOME="$H11F" XDG_DATA_HOME="$H11F/data" PATH="$KHOOK:$PATH" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$REPO_ROOT/install.sh" >/dev/null 2>&1 || true

  env HOME="$H11F" XDG_DATA_HOME="$H11F/data" \
    NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 11 ($_kstep): retry after fresh SIGKILL failed"
  env HOME="$H11F" XDG_DATA_HOME="$H11F/data" "$H11F/.local/bin/neoquest" --self-test \
    || fail "Test 11 ($_kstep): self-test failed after retry"
done
printf 'PASS Test 11 (Part D): 3 overlapping installs with SIGKILL & fresh KILL retries preserve working command\n'

# -------------------------------------------------------------------------
# Test 12: --self-test exits non-zero; installer verifier rejects missing arcade, missing plugin, old broken pkg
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

if "$BAD_PKG_STAGE/scripts/neoquest" --self-test >/dev/null 2>&1; then
  fail "Test 12a: --self-test returned 0 on package missing arcade module"
fi
if env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$BAD_PKG_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 12a: installer accepted package missing arcade module"
fi

NOP_STAGE="$TEST_ROOT/nop-pkg/neoquest.nvim-master"
mkdir -p "$NOP_STAGE/scripts" "$NOP_STAGE/plugin"
cp -R "$REPO_ROOT/lua" "$NOP_STAGE/lua"
cp "$REPO_ROOT/scripts/neoquest" "$NOP_STAGE/scripts/neoquest"
chmod +x "$NOP_STAGE/scripts/neoquest"
NOP_TAR="$TEST_ROOT/nop-pkg.tar.gz"
tar -czf "$NOP_TAR" -C "$TEST_ROOT/nop-pkg" "neoquest.nvim-master"

if env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$NOP_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 12b: installer accepted package missing plugin/neoquest.lua"
fi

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

if env HOME="$H11" XDG_DATA_HOME="$H11/data" NEOQUEST_SOURCE_URL="file://$OLD_BAD_TAR" sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
  fail "Test 12c: installer accepted old broken package with lying --self-test"
fi
[ ! -f "$H11/data/nvim/neoquest_arcade.jsonl" ] && [ ! -f "$H11/data/nvim/neoquest_arcade.json" ] || fail "Test 12: verification touched user save file!"
env HOME="$H11" XDG_DATA_HOME="$H11/data" "$H11/.local/bin/neoquest" --self-test || fail "Test 12: existing install broke"
printf 'PASS Test 12: --self-test & installer verifier reject missing arcade/plugin and lying old package\n'

# -------------------------------------------------------------------------
# Test 13: Smoke save verification fails non-zero on empty save dir
# -------------------------------------------------------------------------
H13="$TEST_ROOT/home13"
mkdir -p "$H13/data"
if "$REPO_ROOT/scripts/arcade-smoke.sh" --verify-save "$H13" "$H13/data" >/dev/null 2>&1; then
  fail "Test 13: smoke --verify-save returned 0 on empty save dir!"
fi
printf 'PASS Test 13: smoke save verification fails non-zero on empty save\n'

# -------------------------------------------------------------------------
# Test 14 (Finding 6): Updating with system nvim keeps existing bundled nvim linked,
# and missing-nvim error tells the user the exact installer command
# -------------------------------------------------------------------------
H14="$TEST_ROOT/home14"
mkdir -p "$H14"
# 14a: Install without system nvim (bundles pinned v0.12.7)
env -i HOME="$H14" XDG_DATA_HOME="$H14/data" PATH="$NO_NVIM_BIN" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 14a: initial bundled install failed"
# 14b: Update WITH system nvim on PATH
env HOME="$H14" XDG_DATA_HOME="$H14/data" \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR_V2" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-not-download.tar.gz" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 14b: update with system nvim failed"
# 14c: Launch again with system nvim GONE from PATH -> MUST still run via linked bundled nvim!
env -i HOME="$H14" XDG_DATA_HOME="$H14/data" PATH="$NO_NVIM_BIN" \
  "$H14/.local/bin/neoquest" --self-test \
  || fail "Test 14c (Finding 6): release lost bundled nvim fallback after update with system nvim"

# 14d: System-nvim-only install launched without nvim on PATH prints exact installer command
ERR14=$(env -i HOME="$H2" XDG_DATA_HOME="$H2/data" PATH="$NO_NVIM_BIN" \
  "$H2/.local/bin/neoquest" --self-test 2>&1 || true)
printf '%s\n' "$ERR14" | grep -q 'curl -fsSL https://raw.githubusercontent.com/' \
  || fail "Test 14d (Finding 6): missing-nvim error did not include installer command: $ERR14"
printf 'PASS Test 14 (Finding 6): bundled nvim link preserved across system-nvim update + reinstall command shown\n'

# -------------------------------------------------------------------------
# Test 15: a script cut off mid-download runs nothing and fails
# -------------------------------------------------------------------------
H15="$TEST_ROOT/home15"
mkdir -p "$H15"
SIZE15=$(wc -c < "$REPO_ROOT/install.sh")
for PCT in 25 50 75 99; do
  head -c $((SIZE15 * PCT / 100)) "$REPO_ROOT/install.sh" > "$TEST_ROOT/cut.sh"
  if env HOME="$H15" XDG_DATA_HOME="$H15/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    sh "$TEST_ROOT/cut.sh" >/dev/null 2>&1; then
    fail "Test 15: installer cut at $PCT% reported success"
  fi
  [ -z "$(ls -A "$H15")" ] || fail "Test 15: installer cut at $PCT% left files behind"
done
printf 'PASS Test 15: truncated installer runs nothing and fails\n'

# -------------------------------------------------------------------------
# Test 16: launcher disables the slow-terminal query that blocks Neovim 0.13 startup
# -------------------------------------------------------------------------
SHIM16="$TEST_ROOT/shim16"
mkdir -p "$SHIM16"
cat > "$SHIM16/nvim" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then echo "NVIM v0.13.0"; else echo "NOTTYFAST=${NVIM_NOTTYFAST:-unset}"; fi
EOF
chmod +x "$SHIM16/nvim"
OUT16=$(env -u NVIM_NOTTYFAST PATH="$SHIM16:$PATH" "$REPO_ROOT/scripts/neoquest")
[ "$OUT16" = "NOTTYFAST=1" ] || fail "Test 16: launcher did not set NVIM_NOTTYFAST: $OUT16"
printf 'PASS Test 16: launcher avoids the E1568 startup prompt\n'

# -------------------------------------------------------------------------
# Test 17: Duel helper optional install (unpinned, valid file://, bad checksum, update, uninstall)
# -------------------------------------------------------------------------
H17="$TEST_ROOT/h17"
mkdir -p "$H17"
OUT17A=$(env HOME="$H17" XDG_DATA_HOME="$H17/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  sh "$REPO_ROOT/install.sh" 2>&1)
printf '%s' "$OUT17A" | grep -q 'Duel helper is not included' || fail "Test 17a: missing unpinned Duel notice"
[ -x "$H17/.local/bin/neoquest" ] || fail "Test 17a: single-player command missing"
# Verify installed copy ships byte-identical deck.json and opens Duel lobby without helper
INST_DECK17=$(find "$H17/data/neoquest/releases" -name deck.json | head -n 1)
[ -n "$INST_DECK17" ] || fail "Test 17a: installed copy missing deck.json"
cmp -s "$REPO_ROOT/link/internal/deck/deck.json" "$INST_DECK17" || fail "Test 17a: installed deck.json differs from source"
env HOME="$H17" XDG_DATA_HOME="$H17/data" "$H17/.local/bin/neoquest" --self-test || fail "Test 17a: installed --self-test (Duel lobby without helper) failed"

# Fake helper binary for file:// checksum tests
FAKE_LINK17="$TEST_ROOT/fake-neoquest-link"
printf '#!/bin/sh\necho fake-link\n' > "$FAKE_LINK17"
chmod +x "$FAKE_LINK17"
if command -v sha256sum >/dev/null 2>&1; then
  LINK17_SHA=$(sha256sum "$FAKE_LINK17" | awk '{print $1}')
else
  LINK17_SHA=$(shasum -a 256 "$FAKE_LINK17" | awk '{print $1}')
fi

# Bad checksum must NOT break single-player install
H17B="$TEST_ROOT/h17b"
mkdir -p "$H17B"
OUT17B=$(env HOME="$H17B" XDG_DATA_HOME="$H17B/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_LINK_VERSION="0.1.0" NEOQUEST_LINK_URL="file://$FAKE_LINK17" \
  NEOQUEST_LINK_SHA256="0000000000000000000000000000000000000000000000000000000000000000" \
  sh "$REPO_ROOT/install.sh" 2>&1)
printf '%s' "$OUT17B" | grep -q 'SHA-256 mismatch' || fail "Test 17b: expected bad checksum warning"
"$H17B/.local/bin/neoquest" --version >/dev/null || fail "Test 17b: single-player broken after bad helper checksum"
if find "$H17B/data/neoquest/releases" -name neoquest-link | grep -q .; then
  fail "Test 17b: bad checksum helper should not be installed"
fi

# Valid pinned file:// helper installs, updates cleanly, and uninstalls cleanly
H17C="$TEST_ROOT/h17c"
mkdir -p "$H17C"
env HOME="$H17C" XDG_DATA_HOME="$H17C/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_LINK_VERSION="0.1.0" NEOQUEST_LINK_URL="file://$FAKE_LINK17" \
  NEOQUEST_LINK_SHA256="$LINK17_SHA" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1
find "$H17C/data/neoquest/releases" -name neoquest-link | grep -q . || fail "Test 17c: valid helper not installed"
env HOME="$H17C" XDG_DATA_HOME="$H17C/data" "$H17C/.local/bin/neoquest" --self-test || fail "Test 17c: installed --self-test (Duel lobby with helper) failed"
# Update
env HOME="$H17C" XDG_DATA_HOME="$H17C/data" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_LINK_VERSION="0.1.0" NEOQUEST_LINK_URL="file://$FAKE_LINK17" \
  NEOQUEST_LINK_SHA256="$LINK17_SHA" \
  sh "$REPO_ROOT/install.sh" >/dev/null 2>&1
env HOME="$H17C" XDG_DATA_HOME="$H17C/data" "$H17C/.local/bin/neoquest" uninstall >/dev/null 2>&1
[ ! -e "$H17C/.local/bin/neoquest" ] || fail "Test 17c: uninstall did not remove launcher symlink"

# A failed download, a helper that cannot run, and an unknown platform all keep single-player working
printf '#!/bin/sh\nexit 126\n' > "$TEST_ROOT/broken-link"
SHIM17="$TEST_ROOT/shim17"
mkdir -p "$SHIM17"
printf '#!/bin/sh\necho Plan9\n' > "$SHIM17/uname"
chmod +x "$SHIM17/uname"
for case17 in "download failed|$PATH|file:///nonexistent/link|$LINK17_SHA" \
  "cannot run|$PATH|file://$TEST_ROOT/broken-link|$(sha256_file "$TEST_ROOT/broken-link")" \
  "no Duel helper for this platform|$SHIM17:$PATH|file://$FAKE_LINK17|$LINK17_SHA"; do
  want17=${case17%%|*}; rest17=${case17#*|}
  path17=${rest17%%|*}; rest17=${rest17#*|}
  H17D=$(mktemp -d "$TEST_ROOT/h17d.XXXXXX")
  OUT17D=$(env HOME="$H17D" XDG_DATA_HOME="$H17D/data" PATH="$path17" NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
    NEOQUEST_LINK_VERSION="0.1.0" NEOQUEST_LINK_URL="${rest17%%|*}" NEOQUEST_LINK_SHA256="${rest17#*|}" \
    sh "$REPO_ROOT/install.sh" 2>&1) || fail "Test 17d ($want17): install failed"
  printf '%s' "$OUT17D" | grep -q "$want17" || fail "Test 17d: expected '$want17', got: $OUT17D"
  "$H17D/.local/bin/neoquest" --version >/dev/null || fail "Test 17d ($want17): single-player broken"
  if find "$H17D/data" -name neoquest-link | grep -q .; then fail "Test 17d ($want17): unusable helper installed"; fi
done
printf 'PASS Test 17: Duel helper optional install (unpinned, bad checksum fallback, valid file://, update, uninstall)\n'

# -------------------------------------------------------------------------
# Test 18 (Item 4): neoquest serve --lan propagates failure exit code; duel --server without value exits 2
# -------------------------------------------------------------------------
FAIL_LINK18="$TEST_ROOT/fail-link"
cat > "$FAIL_LINK18" <<'EOF'
#!/bin/sh
echo "bad flag" >&2
exit 2
EOF
chmod +x "$FAIL_LINK18"
if env NEOQUEST_LINK_BIN="$FAIL_LINK18" "$REPO_ROOT/scripts/neoquest" serve --lan --bogus >/dev/null 2>&1; then
  fail "Test 18a: neoquest serve --lan exited 0 when helper failed"
fi
RC18B=0
OUT18B=$("$REPO_ROOT/scripts/neoquest" duel --server 2>&1) || RC18B=$?
[ "$RC18B" -eq 2 ] || fail "Test 18b: neoquest duel --server without value exited $RC18B, want 2"
printf '%s' "$OUT18B" | grep -q 'Usage:' || fail "Test 18b: neoquest duel --server without value did not print usage"
printf 'PASS Test 18 (Item 4): serve --lan returns real exit code and duel --server requires value\n'

# -------------------------------------------------------------------------
# Test 19: a system nvim older than 0.10 counts as missing; 0.10 itself is reused
# -------------------------------------------------------------------------
OLD19="$TEST_ROOT/old-nvim-bin"
MIN19="$TEST_ROOT/min-nvim-bin"
OLD_RAN19="$TEST_ROOT/old-nvim-ran"
mkdir -p "$OLD19" "$MIN19"
cat > "$OLD19/nvim" <<EOF
#!/bin/sh
if [ "\${1:-}" = "--version" ]; then echo "NVIM v0.9.5"; exit 0; fi
touch "$OLD_RAN19"
exit 1
EOF
cat > "$MIN19/nvim" <<EOF
#!/bin/sh
if [ "\${1:-}" = "--version" ]; then echo "NVIM v0.10.0"; exit 0; fi
exec "$REAL_NVIM" "\$@"
EOF
chmod +x "$OLD19/nvim" "$MIN19/nvim"

# 19a: the installer bundles its own copy, and the launcher runs that copy
H19="$TEST_ROOT/home19"
mkdir -p "$H19"
OUT19=$(env -i HOME="$H19" XDG_DATA_HOME="$H19/data" PATH="$OLD19:$NO_NVIM_BIN" NEOQUEST_LINK_VERSION=none \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file://$NVIM_TAR" \
  NEOQUEST_NVIM_SHA256="$NVIM_SHA" \
  sh "$REPO_ROOT/install.sh" 2>&1) || fail "Test 19a: install with system nvim 0.9.5 failed: $OUT19"
printf '%s\n' "$OUT19" | grep -q 'Downloading bundled Neovim v0.12.7' || fail "Test 19a: bundled nvim was not used: $OUT19"
env -i HOME="$H19" XDG_DATA_HOME="$H19/data" PATH="$OLD19:$NO_NVIM_BIN" \
  "$H19/.local/bin/neoquest" --self-test || fail "Test 19a: launcher did not use the bundled nvim"
[ ! -e "$OLD_RAN19" ] || fail "Test 19a: nvim 0.9.5 was started"

# 19b: with no bundled copy, both launcher errors name the new minimum
for arg19 in --self-test arcade; do
  ERR19=$(env -i HOME="$H19" PATH="$OLD19:$NO_NVIM_BIN" "$REPO_ROOT/scripts/neoquest" "$arg19" 2>&1) \
    && fail "Test 19b ($arg19): launcher accepted nvim 0.9.5"
  printf '%s\n' "$ERR19" | grep -q 'Neovim >= 0\.10 ' || fail "Test 19b ($arg19): wrong error: $ERR19"
done

# 19c: 0.10.0 is new enough for the installer and the launcher
H19C="$TEST_ROOT/home19c"
mkdir -p "$H19C"
env -i HOME="$H19C" XDG_DATA_HOME="$H19C/data" PATH="$MIN19:$NO_NVIM_BIN" NEOQUEST_LINK_VERSION=none \
  NEOQUEST_SOURCE_URL="file://$SRC_TAR" \
  NEOQUEST_NVIM_URL="file:///nonexistent/must-not-download.tar.gz" \
  sh "$REPO_ROOT/install.sh" >/dev/null || fail "Test 19c: system nvim 0.10.0 was not reused"
env -i HOME="$H19C" XDG_DATA_HOME="$H19C/data" PATH="$MIN19:$NO_NVIM_BIN" \
  "$H19C/.local/bin/neoquest" --self-test || fail "Test 19c: launcher rejected nvim 0.10.0"
printf 'PASS Test 19: system nvim older than 0.10 is treated as missing\n'

# -------------------------------------------------------------------------
# Test 20: the default download is the stable branch; NEOQUEST_REF selects another (no network)
# -------------------------------------------------------------------------
CURL20="$TEST_ROOT/curl20"
mkdir -p "$CURL20" "$TEST_ROOT/home20"
cat > "$CURL20/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$TEST_ROOT/curl20.log"
exit 22
EOF
chmod +x "$CURL20/curl"
for ref20 in "" some-branch; do
  : > "$TEST_ROOT/curl20.log"
  if env -i HOME="$TEST_ROOT/home20" PATH="$CURL20:$NO_NVIM_BIN" ${ref20:+NEOQUEST_REF="$ref20"} \
    sh "$REPO_ROOT/install.sh" >/dev/null 2>&1; then
    fail "Test 20: install succeeded without a download"
  fi
  grep -qF "https://github.com/Sheng-wei-Tsai/neoquest.nvim/archive/refs/heads/${ref20:-stable}.tar.gz" "$TEST_ROOT/curl20.log" \
    || fail "Test 20: expected branch ${ref20:-stable}, got: $(cat "$TEST_ROOT/curl20.log")"
done
printf 'PASS Test 20: installer downloads the stable branch by default\n'

# -------------------------------------------------------------------------
# Test 21: the source archive leaves out docs/, tests/ and Go tests only, and stays at 400,000 bytes or less
# -------------------------------------------------------------------------
git -C "$REPO_ROOT" archive --worktree-attributes -o "$TEST_ROOT/archive21.tar" HEAD || fail "Test 21: git archive failed"
tar -tf "$TEST_ROOT/archive21.tar" | grep -v '/$' | sort > "$TEST_ROOT/archive21.txt"
git -C "$REPO_ROOT" ls-tree -r --name-only HEAD | grep -v -e '^docs/' -e '^tests/' -e '_test\.go$' | sort > "$TEST_ROOT/want21.txt"
diff -u "$TEST_ROOT/want21.txt" "$TEST_ROOT/archive21.txt" || fail "Test 21: archive has the wrong files"
SIZE21=$(gzip -9 < "$TEST_ROOT/archive21.tar" | wc -c | tr -d ' ')
[ "$SIZE21" -le 400000 ] || fail "Test 21: archive is $SIZE21 bytes, more than 400000"
printf 'PASS Test 21: source archive has no docs/, tests/ or Go tests (%s bytes)\n' "$SIZE21"

# -------------------------------------------------------------------------
# Test 22: the Duel helper is the one pinned by the downloaded game, not by the script that runs.
# The public command runs install.sh from master, which can be newer than the game on stable.
# -------------------------------------------------------------------------
SRC22="$TEST_ROOT/src22"
mkdir -p "$SRC22" "$TEST_ROOT/curl22"
tar -xzf "$SRC_TAR" -C "$SRC22"
sed -e 's/^LINK_VERSION=.*/LINK_VERSION="${NEOQUEST_LINK_VERSION:-7.8.9}"/' \
  -e "s/LINK_SHA256=\"[0-9a-f]\{64\}\"/LINK_SHA256=\"$LINK17_SHA\"/" "$REPO_ROOT/install.sh" > "$SRC22/neoquest.nvim-master/install.sh"
tar -czf "$TEST_ROOT/src22.tar.gz" -C "$SRC22" neoquest.nvim-master
rm -f "$SRC22/neoquest.nvim-master/install.sh"
tar -czf "$TEST_ROOT/src22-none.tar.gz" -C "$SRC22" neoquest.nvim-master
# Stands in for the release page: the only helper it has is the fake one.
cat > "$TEST_ROOT/curl22/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$2" >> "$TEST_ROOT/curl22.log"
cp "$FAKE_LINK17" "\$4"
EOF
chmod +x "$TEST_ROOT/curl22/curl"
install22() {
  : > "$TEST_ROOT/curl22.log"
  env -u NEOQUEST_LINK_VERSION HOME="$1" XDG_DATA_HOME="$1/data" PATH="$TEST_ROOT/curl22:$PATH" \
    NEOQUEST_SOURCE_URL="file://$2" sh "$REPO_ROOT/install.sh" 2>&1
}
H22="$TEST_ROOT/h22"
mkdir -p "$H22/a" "$H22/b"
OUT22=$(install22 "$H22/a" "$TEST_ROOT/src22.tar.gz") || fail "Test 22: install failed: $OUT22"
grep -q '/releases/download/link-v7\.8\.9/neoquest-link-' "$TEST_ROOT/curl22.log" || fail "Test 22: wrong helper: $(cat "$TEST_ROOT/curl22.log")"
find "$H22/a/data/neoquest/releases" -name neoquest-link | grep -q . || fail "Test 22: helper not installed: $OUT22"
OUT22=$(install22 "$H22/b" "$TEST_ROOT/src22-none.tar.gz") || fail "Test 22: install without pins failed: $OUT22"
printf '%s' "$OUT22" | grep -q 'Duel helper is not included' || fail "Test 22: a game without pins got a helper: $OUT22"
[ ! -s "$TEST_ROOT/curl22.log" ] || fail "Test 22: downloaded a helper without a pin"
printf 'PASS Test 22: the Duel helper comes from the pins of the downloaded game\n'
