#!/bin/bash
# ==============================================================================
# File: test_dry_run.sh
# Description: install_service.sh, rollback_service.sh, uninstall_service.sh
#              --dry-run 옵션이 실제 파일/상태를 변경하지 않음을 검증하는 테스트
# Author: 윤명준 (MJ Yune)
# Since: 2026-12-25
# ==============================================================================

set -u

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
COMMON_DIR="$(dirname "$SCRIPT_DIR")"
REPO_ROOT="$(dirname "$(dirname "$COMMON_DIR")")"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASSED=0
FAILED=0

assert_rc() {
    local actual="$1" expected="$2" msg="$3"
    if [ "$actual" -eq "$expected" ]; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (expected_rc=$expected, actual_rc=$actual)"
        FAILED=$((FAILED + 1))
    fi
}

assert_contains() {
    local haystack="$1" needle="$2" msg="$3"
    if echo "$haystack" | grep -qF "$needle"; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (missing '$needle')"
        FAILED=$((FAILED + 1))
    fi
}

assert_exists() {
    local path="$1" msg="$2"
    if [ -e "$path" ]; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (missing: $path)"
        FAILED=$((FAILED + 1))
    fi
}

assert_not_exists() {
    local path="$1" msg="$2"
    if [ ! -e "$path" ]; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (unexpectedly exists: $path)"
        FAILED=$((FAILED + 1))
    fi
}

MOCK_HOME="$TMP_ROOT/home"
MOCK_BIN="$TMP_ROOT/mock_bin"
mkdir -p "$MOCK_HOME" "$MOCK_BIN"

cat <<'EOF' > "$MOCK_BIN/java"
#!/bin/bash
echo "openjdk version 17"
exit 0
EOF
cat <<EOF > "$MOCK_BIN/getent"
#!/bin/bash
if [ "\$1" = "passwd" ]; then
    echo "\${2:-user}:x:1000:1000::${MOCK_HOME}:/bin/bash"
    exit 0
fi
exit 1
EOF
chmod +x "$MOCK_BIN/java" "$MOCK_BIN/getent"

export HOME="$MOCK_HOME"
export PATH="$MOCK_BIN:$PATH"

echo "🧪 [1] --help documents --dry-run on all 3 scripts"
for s in install_service.sh rollback_service.sh uninstall_service.sh; do
    bash "$REPO_ROOT/scripts/deploy/$s" --help | grep -q -- "--dry-run"
    assert_rc $? 0 "$s --help documents --dry-run"
done

echo "🧪 [2] install_service.sh --dry-run makes zero changes"
PKG="$TMP_ROOT/dryapp"
mkdir -p "$PKG/deploy" "$PKG/libs" "$PKG/config"
cp "$REPO_ROOT/scripts/deploy/"*.sh "$PKG/deploy/"
cp "$REPO_ROOT/scripts/common/"*.sh "$PKG/deploy/"
sed -i.bak 's/@appName@/dryapp/g' "$PKG/deploy/install_service.sh" "$PKG/deploy/rollback_service.sh" "$PKG/deploy/uninstall_service.sh"
rm -f "$PKG/deploy/"*.bak
echo "server: { port: 8080 }" > "$PKG/config/application.yml"
echo "jar" > "$PKG/libs/dryapp.jar"

OUT_INSTALL="$(bash "$PKG/deploy/install_service.sh" --user --mode=legacy --type=jar --dry-run --no-tui --yes 2>&1)"
assert_rc $? 0 "install_service.sh --dry-run exits 0"
assert_contains "$OUT_INSTALL" "DRY-RUN" "install dry-run prints report"
assert_not_exists "$MOCK_HOME/.local/share/dryapp" "install dry-run does not create install dir"
assert_not_exists "$MOCK_HOME/.local/bin/tail-log-dryapp.sh" "install dry-run does not create tail-log script"

echo "🧪 [3] rollback_service.sh --dry-run / --delete --dry-run / --clear --dry-run preserve snapshots"
APP_DIR="$TMP_ROOT/installed_dryapp"
mkdir -p "$APP_DIR/bin" "$APP_DIR/.rollback/rev_20261225_000001"
cp "$PKG/deploy/rollback_service.sh" "$PKG/deploy/uninstall_service.sh" "$PKG/deploy/bootstrap.sh" "$PKG/deploy/utils.sh" "$PKG/deploy/tui.sh" "$APP_DIR/bin/"
echo "keep-me" > "$APP_DIR/keep.txt"
tar -czf "$APP_DIR/.rollback/rev_20261225_000001/app_files.tar.gz" -C "$APP_DIR" keep.txt
cat <<EOF > "$APP_DIR/.rollback/rev_20261225_000001/meta.env"
REV_ID="rev_20261225_000001"
CREATED_AT="2026-12-25 00:00:01"
APP_NAME="dryapp"
DEST_DIR="$APP_DIR"
LOG_PATH="$TMP_ROOT/log"
DEPLOY_MODE="legacy"
RUNTIME_ENGINE="jar"
IS_USER_MODE="1"
INIT_SYSTEM="systemd-user"
EOF
ln -sfn "rev_20261225_000001" "$APP_DIR/.rollback/latest"

OUT_RB="$(bash "$APP_DIR/bin/rollback_service.sh" --dry-run --yes 2>&1)"
assert_rc $? 0 "rollback_service.sh --dry-run exits 0"
assert_contains "$OUT_RB" "DRY-RUN" "rollback dry-run prints report"
assert_exists "$APP_DIR/.rollback/rev_20261225_000001" "rollback dry-run preserves snapshot"

OUT_DEL="$(bash "$APP_DIR/bin/rollback_service.sh" --delete=rev_20261225_000001 --dry-run --yes 2>&1)"
assert_rc $? 0 "rollback_service.sh --delete --dry-run exits 0"
assert_exists "$APP_DIR/.rollback/rev_20261225_000001" "--delete --dry-run preserves snapshot"

OUT_CLR="$(bash "$APP_DIR/bin/rollback_service.sh" --clear --dry-run --yes 2>&1)"
assert_rc $? 0 "rollback_service.sh --clear --dry-run exits 0"
assert_exists "$APP_DIR/.rollback" "--clear --dry-run preserves .rollback dir"

echo "🧪 [4] uninstall_service.sh --dry-run preserves app dir and files"
OUT_UNINST="$(printf "1\n" | bash "$APP_DIR/bin/uninstall_service.sh" --user --dry-run --no-tui 2>&1)"
assert_rc $? 0 "uninstall_service.sh --dry-run exits 0"
assert_contains "$OUT_UNINST" "DRY-RUN" "uninstall dry-run prints report"
assert_exists "$APP_DIR/keep.txt" "uninstall dry-run preserves installed files"

echo "----------------------------------------------------------------"
echo "📊 test_dry_run.sh: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
