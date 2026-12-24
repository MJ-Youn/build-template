#!/bin/bash
# ==============================================================================
# File: test_tui.sh
# Description: Pure Bash TUI 라이브러리(tui.sh) 및 배포 스크립트 TUI 연동 단위 테스트
# Author: 윤명준 (MJ Yune)
# Since: 2026-12-24
# ==============================================================================

set -u

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
COMMON_DIR="$(dirname "$SCRIPT_DIR")"
REPO_ROOT="$(dirname "$(dirname "$COMMON_DIR")")"

PASSED=0
FAILED=0

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [ "$actual" = "$expected" ]; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (expected='$expected', actual='$actual')"
        FAILED=$((FAILED + 1))
    fi
}

assert_rc() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [ "$actual" -eq "$expected" ]; then
        echo "  ✅ PASS: $msg"
        PASSED=$((PASSED + 1))
    else
        echo "  ❌ FAIL: $msg (expected_rc=$expected, actual_rc=$actual)"
        FAILED=$((FAILED + 1))
    fi
}

echo "🧪 [1] Syntax checks (bash -n)"
for f in \
    "$COMMON_DIR/tui.sh" \
    "$COMMON_DIR/bootstrap.sh" \
    "$REPO_ROOT/scripts/deploy/install_service.sh" \
    "$REPO_ROOT/scripts/deploy/rollback_service.sh" \
    "$REPO_ROOT/scripts/deploy/uninstall_service.sh"; do
    bash -n "$f"
    assert_rc $? 0 "bash -n $(basename "$f")"
done

source "$COMMON_DIR/utils.sh"
source "$COMMON_DIR/tui.sh"

echo "🧪 [2] tui_is_enabled capability checks"
(NO_TUI=1 TUI_FORCE=1 tui_is_enabled)
assert_rc $? 1 "NO_TUI=1 disables TUI even with TUI_FORCE=1"

(CI=true TUI_FORCE=1 tui_is_enabled)
assert_rc $? 1 "CI=true disables TUI"

(NO_TUI=0 CI=0 TERM=dumb TUI_FORCE=0 tui_is_enabled)
assert_rc $? 1 "TERM=dumb disables TUI"

(NO_TUI=0 CI=0 TUI_FORCE=1 tui_is_enabled)
assert_rc $? 0 "TUI_FORCE=1 enables TUI when not NO_TUI/CI"

echo "🧪 [3] tui_select plain fallback"
NO_TUI=1
SELECTED=""
tui_select SELECTED "배포 방식" 1 "legacy|Legacy|직접 실행" "docker|Docker|컨테이너" <<< "" >/dev/null
assert_eq "$SELECTED" "docker" "tui_select empty enter picks default index 1"

SELECTED=""
tui_select SELECTED "배포 방식" 1 "legacy|Legacy|직접 실행" "docker|Docker|컨테이너" <<< "1" >/dev/null
assert_eq "$SELECTED" "legacy" "tui_select input 1 picks legacy"

SELECTED=""
tui_select SELECTED "배포 방식" 0 "legacy|Legacy" "docker|Docker" <<< $'invalid\n2' >/dev/null
assert_eq "$SELECTED" "docker" "tui_select retries invalid input then picks 2"

echo "🧪 [4] tui_input plain fallback & validator"
VAL=""
tui_input VAL "설치 경로" "/opt/myapp" <<< "" >/dev/null
assert_eq "$VAL" "/opt/myapp" "tui_input empty enter uses default"

VAL=""
tui_input VAL "설치 경로" "/opt/myapp" <<< "/custom/path" >/dev/null
assert_eq "$VAL" "/custom/path" "tui_input accepts custom value"

check_abs_path() {
    case "$1" in
        /*) echo "ok"; return 0 ;;
        *) echo "절대 경로 필요"; return 1 ;;
    esac
}
VAL=""
tui_input VAL "경로" "/opt/default" check_abs_path <<< $'relative\n/valid/abs' >/dev/null
assert_eq "$VAL" "/valid/abs" "tui_input retries on validator failure"

echo "🧪 [5] tui_confirm plain fallback"
tui_confirm "진행?" "N" <<< "" >/dev/null
assert_rc $? 1 "tui_confirm default N returns 1 on empty enter"

tui_confirm "진행?" "Y" <<< "" >/dev/null
assert_rc $? 0 "tui_confirm default Y returns 0 on empty enter"

tui_confirm "진행?" "N" <<< "y" >/dev/null
assert_rc $? 0 "tui_confirm 'y' returns 0"

echo "🧪 [6] tui_multiselect plain fallback"
MULTI=""
tui_multiselect MULTI "삭제 항목" "logs|로그 삭제|on" "image|이미지 삭제|off" <<< $'\n' >/dev/null
assert_eq "$MULTI" "logs" "tui_multiselect keeps default on/off states"

MULTI=""
tui_multiselect MULTI "삭제 항목" "logs|로그 삭제|off" "image|이미지 삭제|off" <<< $'y\ny' >/dev/null
assert_eq "$MULTI" "logs image" "tui_multiselect selects both items"

echo "🧪 [7] tui_spin plain fallback"
tui_spin "성공 테스트" true >/dev/null
assert_rc $? 0 "tui_spin propagates exit code 0"

tui_spin "실패 테스트" false >/dev/null
assert_rc $? 1 "tui_spin propagates exit code 1"

echo "🧪 [8] Layout rendering & bootstrap fallback"
HEADER_OUT="$(tui_header "🚀 테스트 헤더" "한글 서브타이틀")"
[[ "$HEADER_OUT" == *"테스트 헤더"* ]]
assert_rc $? 0 "tui_header prints title"

SUMMARY_OUT="$(tui_summary_box "요약" "앱 이름|my-app" "모드|User Mode")"
[[ "$SUMMARY_OUT" == *"my-app"* ]] && [[ "$SUMMARY_OUT" == *"User Mode"* ]]
assert_rc $? 0 "tui_summary_box prints key-value entries"

TMP_DIR="$(mktemp -d)"
cp "$COMMON_DIR/bootstrap.sh" "$TMP_DIR/bootstrap.sh"
FB_OUT="$(bash -c "source '$TMP_DIR/bootstrap.sh' >/dev/null; tui_is_enabled; echo \$?")"
assert_eq "$FB_OUT" "1" "bootstrap.sh fallback defines tui_is_enabled returning 1"
rm -rf "$TMP_DIR"

echo "🧪 [9] SGR Mouse & Step Bar checks"
MOUSE_CLICK_OUT="$(tui_read_key <<< $'\x1b[<0;15;12M')"
assert_eq "$MOUSE_CLICK_OUT" "MOUSE_CLICK:15:12" "tui_read_key parses SGR left click"

MOUSE_UP_OUT="$(tui_read_key <<< $'\x1b[<64;10;8M')"
assert_eq "$MOUSE_UP_OUT" "MOUSE_UP" "tui_read_key parses SGR wheel up"

MOUSE_DOWN_OUT="$(tui_read_key <<< $'\x1b[<65;10;8M')"
assert_eq "$MOUSE_DOWN_OUT" "MOUSE_DOWN" "tui_read_key parses SGR wheel down"

STEP_OUT="$(tui_step_bar 2 "방식,엔진,경로,확인")"
[[ "$STEP_OUT" == *"● 방식"* ]] && [[ "$STEP_OUT" == *"◉ 엔진"* ]] && [[ "$STEP_OUT" == *"○ 경로"* ]]
assert_rc $? 0 "tui_step_bar renders completed/current/pending steps"

echo "🧪 [10] CLI --help exposes --no-tui"
for s in \
    "$REPO_ROOT/scripts/deploy/install_service.sh" \
    "$REPO_ROOT/scripts/deploy/rollback_service.sh" \
    "$REPO_ROOT/scripts/deploy/uninstall_service.sh"; do
    bash "$s" --help | grep -q -- "--no-tui"
    assert_rc $? 0 "$(basename "$s") --help documents --no-tui"
done

echo "----------------------------------------------------------------"
echo "📊 test_tui.sh: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
