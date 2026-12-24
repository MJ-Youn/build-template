#!/bin/bash
# ==============================================================================
# File: tui.sh
# Description: 외부 의존성 없는 Pure Bash Full-Screen ANSI TUI 컴포넌트 라이브러리
#              - Alternate Screen Buffer(\033[?1049h/\033[?1049l) 기반 한 화면 전환
#              - SGR 마우스 클릭 및 스크롤 휠(\033[?1000h\033[?1006h) 지원
#              - 비대화형(non-TTY), CI, --no-tui 환경에서는 자동으로 Plain 폴백
#              - 한글/이모지 너비 차이로 깨지지 않는 좌측 보더(Lipgloss 스타일)
#              - Bash 3.2(macOS) 및 Bash 4+/5+(Linux) 호환
# Author: 윤명준 (MJ Yune)
# Since: 2026-12-24
# ==============================================================================

# --- [Color & Style Tokens] ---
TUI_RESET="${NC:-\033[0m}"
TUI_BOLD="${BOLD:-\033[1m}"
TUI_DIM='\033[2m'
TUI_CYAN="${CYAN:-\033[0;36m}"
TUI_BLUE="${BLUE:-\033[0;34m}"
TUI_GREEN="${GREEN:-\033[0;32m}"
TUI_YELLOW="${YELLOW:-\033[0;33m}"
TUI_RED="${RED:-\033[0;31m}"
TUI_REVERSE='\033[7m'

# TUI 제어 전역 상태 (호출 스크립트에서 override 가능)
NO_TUI="${NO_TUI:-0}"
TUI_FORCE="${TUI_FORCE:-0}"
TUI_MOUSE="${TUI_MOUSE:-1}"
_TUI_TRAP_INSTALLED=0
_TUI_CURSOR_HIDDEN=0
_TUI_ALT_SCREEN=0
_TUI_MOUSE_ACTIVE=0
_TUI_CUR_ROW=1

# --- [Capability & Terminal Lifecycle] ---

# @description 현재 환경에서 대화형 TUI 사용 가능 여부 판별
# @return 0: TUI 활성, 1: 비활성 (Plain 폴백)
tui_is_enabled() {
    if [ "${NO_TUI:-0}" = "1" ] || [ "${NO_TUI:-}" = "true" ]; then
        return 1
    fi
    if [ "${CI:-}" = "true" ] || [ "${CI:-}" = "1" ]; then
        return 1
    fi
    if [ "${TUI_FORCE:-0}" = "1" ]; then
        return 0
    fi
    if [ ! -t 0 ] || [ ! -t 1 ]; then
        return 1
    fi
    if [ "${TERM:-}" = "dumb" ] || [ -z "${TERM:-}" ]; then
        return 1
    fi
    return 0
}

# @description 현재 풀스크린(Alternate Screen) 활성 여부 확인
tui_is_alt_screen() {
    [ "${_TUI_ALT_SCREEN:-0}" -eq 1 ]
}

# @description 마우스 트래킹 활성화 (SGR 확장 모드: 클릭 + 스크롤 휠)
_tui_enable_mouse() {
    if [ "${TUI_MOUSE:-1}" = "1" ] && tui_is_enabled && [ "${_TUI_MOUSE_ACTIVE:-0}" -eq 0 ]; then
        printf '\033[?1000h\033[?1006h'
        _TUI_MOUSE_ACTIVE=1
    fi
}

# @description 마우스 트래킹 비활성화
_tui_disable_mouse() {
    if [ "${_TUI_MOUSE_ACTIVE:-0}" -eq 1 ]; then
        printf '\033[?1006l\033[?1000l'
        _TUI_MOUSE_ACTIVE=0
    fi
}

# @description 커서 숨기기
_tui_hide_cursor() {
    if tui_is_enabled && [ "${_TUI_CURSOR_HIDDEN:-0}" -eq 0 ]; then
        printf '\033[?25l'
        _TUI_CURSOR_HIDDEN=1
    fi
}

# @description 커서 표시
_tui_show_cursor() {
    if [ "${_TUI_CURSOR_HIDDEN:-0}" -eq 1 ]; then
        printf '\033[?25h'
        _TUI_CURSOR_HIDDEN=0
    fi
}

# @description 풀스크린(Alternate Screen Buffer) 진입
tui_screen_enter() {
    if ! tui_is_enabled; then
        return 0
    fi
    tui_install_trap
    if [ "${_TUI_ALT_SCREEN:-0}" -eq 0 ]; then
        printf '\033[?1049h\033[2J\033[H'
        _TUI_ALT_SCREEN=1
    fi
    _tui_hide_cursor
    _tui_enable_mouse
    _TUI_CUR_ROW=1
}

# @description 풀스크린 종료 및 원래 터미널/마우스/커서 안전 복원 (멱등)
tui_screen_exit() {
    _tui_disable_mouse
    _tui_show_cursor
    if [ "${_TUI_ALT_SCREEN:-0}" -eq 1 ]; then
        printf '\033[?1049l'
        _TUI_ALT_SCREEN=0
    fi
    if [ -t 0 ]; then
        stty echo 2>/dev/null || true
    fi
}

# @description 종료 시 터미널 상태(마우스/커서/대체화면/echo) 안전 복구
tui_cleanup() {
    tui_screen_exit
}

# @description 터미널 복구 trap 1회 등록
tui_install_trap() {
    if [ "${_TUI_TRAP_INSTALLED:-0}" -eq 0 ]; then
        trap 'tui_cleanup' EXIT
        trap 'tui_cleanup; exit 130' INT TERM
        _TUI_TRAP_INSTALLED=1
    fi
}

# @description 단일 키 또는 SGR 마우스 이벤트 읽기
#              stdout 출력:
#                UP | DOWN | LEFT | RIGHT | ENTER | SPACE | ESC | BACKSPACE | EOF | <char>
#                MOUSE_CLICK:<col>:<row> | MOUSE_UP | MOUSE_DOWN | MOUSE_IGNORE
tui_read_key() {
    local key=""
    local rest=""
    local seq=""
    local ch=""
    IFS= read -rsn1 key 2>/dev/null || { echo "EOF"; return 1; }

    case "$key" in
        "")
            echo "ENTER"
            ;;
        " ")
            echo "SPACE"
            ;;
        $'\x1b')
            IFS= read -rsn1 -t 1 rest 2>/dev/null || true
            if [ "$rest" = "[" ] || [ "$rest" = "O" ]; then
                IFS= read -rsn1 -t 1 rest 2>/dev/null || true
                case "$rest" in
                    A) echo "UP" ;;
                    B) echo "DOWN" ;;
                    C) echo "RIGHT" ;;
                    D) echo "LEFT" ;;
                    "<")
                        # SGR 마우스 시퀀스: <btn;col;rowM (press) 또는 m (release)
                        seq=""
                        while IFS= read -rsn1 -t 1 ch 2>/dev/null; do
                            if [ "$ch" = "M" ] || [ "$ch" = "m" ]; then
                                break
                            fi
                            seq="${seq}${ch}"
                        done
                        if [ "$ch" = "M" ] && [[ "$seq" =~ ^([0-9]+)\;([0-9]+)\;([0-9]+)$ ]]; then
                            local btn="${BASH_REMATCH[1]}"
                            local mcol="${BASH_REMATCH[2]}"
                            local mrow="${BASH_REMATCH[3]}"
                            case "$btn" in
                                0)  echo "MOUSE_CLICK:${mcol}:${mrow}" ;;
                                64) echo "MOUSE_UP" ;;
                                65) echo "MOUSE_DOWN" ;;
                                *)  echo "MOUSE_IGNORE" ;;
                            esac
                        else
                            echo "MOUSE_IGNORE"
                        fi
                        ;;
                    *)
                        echo "ESC"
                        ;;
                esac
            else
                echo "ESC"
            fi
            ;;
        $'\x7f'|$'\b')
            echo "BACKSPACE"
            ;;
        *)
            echo "$key"
            ;;
    esac
}

# --- [Layout Helpers] ---

# @description UTF-8 한글(2컬럼)/ASCII(1컬럼) 표시 너비 계산 및 우측 공백 패딩
# @param $1 문자열
# @param $2 목표 표시 너비 (기본값: 12)
_tui_pad_right() {
    local text="$1"
    local target_width="${2:-12}"
    local byte_len char_len non_ascii display_width pad i
    byte_len=$(LC_ALL=C printf '%s' "$text" | wc -c | tr -d ' ')
    char_len=${#text}
    non_ascii=$(( (byte_len - char_len) / 2 ))
    [ "$non_ascii" -lt 0 ] && non_ascii=0
    display_width=$(( char_len + non_ascii ))
    pad=$(( target_width - display_width ))
    printf '%s' "$text"
    i=0
    while [ "$i" -lt "$pad" ]; do
        printf ' '
        i=$((i + 1))
    done
}

# @description 줄을 출력하며 풀스크린 행 카운터(_TUI_CUR_ROW) 갱신
_tui_println() {
    echo -e "${1:-}"
    _TUI_CUR_ROW=$((_TUI_CUR_ROW + 1))
}

# @description 한글/이모지 너비 차이로 깨지지 않는 좌측 보더 헤더 출력
# @param $1 메인 타이틀
# @param $2 부제목 / 메타 정보 (Optional)
tui_header() {
    local title="$1"
    local subtitle="${2:-}"
    local line="────────────────────────────────────────────────────────────────"

    _tui_println ""
    _tui_println "${TUI_BOLD}${TUI_BLUE}${line}${TUI_RESET}"
    _tui_println "${TUI_BOLD}${TUI_CYAN}┃${TUI_RESET}  ${TUI_BOLD}${title}${TUI_RESET}"
    if [ -n "$subtitle" ]; then
        _tui_println "${TUI_BOLD}${TUI_CYAN}┃${TUI_RESET}  ${TUI_DIM}${subtitle}${TUI_RESET}"
    fi
    _tui_println "${TUI_BOLD}${TUI_BLUE}${line}${TUI_RESET}"
}

# @description 풀스크린 상단 고정 스텝 진행 바 출력
# @param $1 현재 스텝 (1-based)
# @param $2 전체 스텝 이름들 (쉼표 구분, 예: "방식,엔진,경로,확인")
tui_step_bar() {
    local current_step="${1:-1}"
    local labels_csv="${2:-}"
    [ -z "$labels_csv" ] && return 0

    local old_ifs="$IFS"
    IFS=',' read -r -a steps <<< "$labels_csv"
    IFS="$old_ifs"

    local out="  "
    local i=0
    local total=${#steps[@]}
    while [ "$i" -lt "$total" ]; do
        local num=$((i + 1))
        local label="${steps[$i]}"
        if [ "$i" -gt 0 ]; then
            out="${out} ${TUI_DIM}──${TUI_RESET} "
        fi
        if [ "$num" -lt "$current_step" ]; then
            out="${out}${TUI_GREEN}● ${label}${TUI_RESET}"
        elif [ "$num" -eq "$current_step" ]; then
            out="${out}${TUI_BOLD}${TUI_CYAN}◉ ${label}${TUI_RESET}"
        else
            out="${out}${TUI_DIM}○ ${label}${TUI_RESET}"
        fi
        i=$((i + 1))
    done

    _tui_println ""
    _tui_println "$out"
}

# @description 풀스크린 한 화면 프레임 초기화 + 상단 고정 헤더/스텝바 그리기
# @param $1 타이틀
# @param $2 부제목
# @param $3 현재 스텝 번호 (0이면 스텝바 생략)
# @param $4 스텝 라벨 CSV
tui_frame_begin() {
    local title="$1"
    local subtitle="${2:-}"
    local current_step="${3:-0}"
    local labels_csv="${4:-}"

    if tui_is_alt_screen; then
        printf '\033[2J\033[H'
        _TUI_CUR_ROW=1
    fi
    tui_header "$title" "$subtitle"
    if [ "$current_step" -gt 0 ] && [ -n "$labels_csv" ]; then
        tui_step_bar "$current_step" "$labels_csv"
    fi
}

# @description 단계 표시 섹션 구분선 출력
tui_section() {
    local title="$1"
    _tui_println ""
    _tui_println "${TUI_BOLD}${TUI_CYAN}▸ ${title}${TUI_RESET}"
}

# @description 키-값 정렬 출력 (요약 카드 내부용)
tui_kv() {
    local key="$1"
    local val="$2"
    local padded_key
    padded_key="$(_tui_pad_right "$key" 12)"
    _tui_println "  ${TUI_CYAN}│${TUI_RESET}  ${TUI_BOLD}${padded_key}${TUI_RESET} : ${val}"
}

# @description 좌측 보더 요약 카드 출력
tui_summary_box() {
    local title="$1"
    shift
    local line="────────────────────────────────────────────────────────────────"

    _tui_println ""
    _tui_println "  ${TUI_BOLD}${TUI_CYAN}╭─ ${title}${TUI_RESET}"
    _tui_println "  ${TUI_CYAN}│${TUI_RESET}"
    local item k v padded_k
    for item in "$@"; do
        k="${item%%|*}"
        v="${item#*|}"
        padded_k="$(_tui_pad_right "$k" 12)"
        _tui_println "  ${TUI_CYAN}│${TUI_RESET}  ${TUI_BOLD}${padded_k}${TUI_RESET} : ${v}"
    done
    _tui_println "  ${TUI_CYAN}│${TUI_RESET}"
    _tui_println "  ${TUI_CYAN}╰${line}${TUI_RESET}"
    _tui_println ""
}

# --- [Interactive Input Components] ---

# @description 방향키(↑/↓, j/k) + 마우스 클릭/스크롤 휠 단일 선택 메뉴
# @param $1 결과를 저장할 변수명
# @param $2 질문 텍스트
# @param $3 기본 선택 인덱스 (0-based)
# @param $@ 선택 항목 목록 ("value|label|description" 또는 "value|label")
# @return 0: 선택 완료, 2: ESC(이전 단계), 130: q(취소/종료)
tui_select() {
    local __out_var="$1"
    local prompt="$2"
    local default_idx="${3:-0}"
    shift 3

    local count=$#
    if [ "$count" -le 0 ]; then
        return 1
    fi

    local values=()
    local labels=()
    local descs=()
    local raw v rest l d
    for raw in "$@"; do
        v="${raw%%|*}"
        rest="${raw#*|}"
        if [ "$rest" = "$raw" ]; then
            l="$v"
            d=""
        elif [[ "$rest" == *"|"* ]]; then
            l="${rest%%|*}"
            d="${rest#*|}"
        else
            l="$rest"
            d=""
        fi
        values+=("$v")
        labels+=("$l")
        descs+=("$d")
    done

    local selected="$default_idx"
    if [ "$selected" -lt 0 ] || [ "$selected" -ge "$count" ]; then
        selected=0
    fi

    # Plain 폴백 (비-TTY 또는 --no-tui)
    if ! tui_is_enabled; then
        echo ""
        echo -e "   ${TUI_BOLD}${prompt}${TUI_RESET}"
        local i=0
        while [ "$i" -lt "$count" ]; do
            local num=$((i + 1))
            if [ -n "${descs[$i]}" ]; then
                echo -e "   ${TUI_CYAN}${num}) ${labels[$i]}${TUI_RESET}  - ${descs[$i]}"
            else
                echo -e "   ${TUI_CYAN}${num}) ${labels[$i]}${TUI_RESET}"
            fi
            i=$((i + 1))
        done
        local default_num=$((selected + 1))
        local answer=""
        while true; do
            read -p "   선택 [1-${count}] (기본값: ${default_num}): " answer
            answer="${answer:-$default_num}"
            if [[ "$answer" =~ ^[0-9]+$ ]] && [ "$answer" -ge 1 ] && [ "$answer" -le "$count" ]; then
                local chosen_idx=$((answer - 1))
                printf -v "$__out_var" '%s' "${values[$chosen_idx]}"
                return 0
            fi
            echo -e "   ${TUI_YELLOW}⚠️  잘못된 입력입니다. 1~${count} 사이의 숫자를 입력해주세요.${TUI_RESET}"
        done
    fi

    # 대화형 TUI 렌더링 (풀스크린이면 마우스 히트맵 포함)
    tui_install_trap
    _tui_hide_cursor
    _tui_enable_mouse

    _tui_println ""
    _tui_println "  ${TUI_BOLD}${prompt}${TUI_RESET}"
    _tui_println "  ${TUI_DIM}(↑/↓ · 마우스 클릭/휠 이동 · Enter 선택 · ESC 이전 · q 종료)${TUI_RESET}"
    _tui_println ""

    local start_row="$_TUI_CUR_ROW"
    local render_lines=$((count + 2))
    local footer_row=$((start_row + count + 1))
    local first_draw=1
    local key=""

    while true; do
        if [ "$first_draw" -eq 0 ]; then
            printf '\033[%dA' "$render_lines"
        fi
        first_draw=0

        local i=0
        while [ "$i" -lt "$count" ]; do
            printf '\r\033[2K'
            if [ "$i" -eq "$selected" ]; then
                if [ -n "${descs[$i]}" ]; then
                    echo -e "  ${TUI_BOLD}${TUI_CYAN}❯ ${labels[$i]}${TUI_RESET} ${TUI_DIM}— ${descs[$i]}${TUI_RESET}"
                else
                    echo -e "  ${TUI_BOLD}${TUI_CYAN}❯ ${labels[$i]}${TUI_RESET}"
                fi
            else
                if [ -n "${descs[$i]}" ]; then
                    echo -e "    ${labels[$i]} ${TUI_DIM}— ${descs[$i]}${TUI_RESET}"
                else
                    echo -e "    ${labels[$i]}"
                fi
            fi
            i=$((i + 1))
        done

        # 마우스 클릭 가능한 하단 액션 버튼
        printf '\r\033[2K\n'
        printf '\r\033[2K'
        echo -e "  ${TUI_DIM}[ ← 이전 ]   [ Enter 선택 ]   [ × 종료 ]${TUI_RESET}"

        key="$(tui_read_key)" || { return 130; }
        case "$key" in
            UP|k|MOUSE_UP)
                selected=$(( (selected - 1 + count) % count ))
                ;;
            DOWN|j|MOUSE_DOWN)
                selected=$(( (selected + 1) % count ))
                ;;
            MOUSE_CLICK:*)
                local rest_m="${key#MOUSE_CLICK:}"
                local mcol="${rest_m%%:*}"
                local mrow="${rest_m#*:}"
                if tui_is_alt_screen; then
                    local clicked_idx=$((mrow - start_row))
                    if [ "$clicked_idx" -ge 0 ] && [ "$clicked_idx" -lt "$count" ]; then
                        selected="$clicked_idx"
                        _TUI_CUR_ROW=$((start_row + render_lines))
                        printf -v "$__out_var" '%s' "${values[$selected]}"
                        return 0
                    elif [ "$mrow" -eq "$footer_row" ]; then
                        if [ "$mcol" -le 13 ]; then
                            return 2
                        elif [ "$mcol" -ge 16 ] && [ "$mcol" -le 29 ]; then
                            printf -v "$__out_var" '%s' "${values[$selected]}"
                            return 0
                        elif [ "$mcol" -ge 31 ] && [ "$mcol" -le 42 ]; then
                            return 130
                        fi
                    fi
                fi
                ;;
            ENTER)
                if ! tui_is_alt_screen; then
                    printf '\033[%dA' "$render_lines"
                    local c=0
                    while [ "$c" -lt "$render_lines" ]; do
                        printf '\r\033[2K\n'
                        c=$((c + 1))
                    done
                    printf '\033[%dA' "$render_lines"
                    echo -e "  ${TUI_GREEN}✓${TUI_RESET} ${TUI_BOLD}${labels[$selected]}${TUI_RESET}"
                    _tui_show_cursor
                fi
                _TUI_CUR_ROW=$((start_row + render_lines))
                printf -v "$__out_var" '%s' "${values[$selected]}"
                return 0
                ;;
            ESC|LEFT)
                if ! tui_is_alt_screen; then
                    _tui_show_cursor
                fi
                return 2
                ;;
            q|Q)
                if ! tui_is_alt_screen; then
                    _tui_show_cursor
                fi
                return 130
                ;;
        esac
    done
}

# @description 체크박스 다중 선택 메뉴 (키보드 + 마우스 클릭/휠)
# @param $1 결과를 저장할 변수명 (선택된 value들이 공백으로 연결됨)
# @param $2 질문 텍스트
# @param $@ 항목 목록 ("value|label|on/off")
# @return 0: 확정, 2: ESC(이전), 130: q(종료)
tui_multiselect() {
    local __out_var="$1"
    local prompt="$2"
    shift 2

    local count=$#
    if [ "$count" -le 0 ]; then
        printf -v "$__out_var" '%s' ""
        return 0
    fi

    local values=()
    local labels=()
    local states=()
    local raw v rest l s
    for raw in "$@"; do
        v="${raw%%|*}"
        rest="${raw#*|}"
        l="${rest%%|*}"
        s="${rest#*|}"
        [ "$s" = "$rest" ] && s="off"
        values+=("$v")
        labels+=("$l")
        if [ "$s" = "on" ] || [ "$s" = "1" ] || [ "$s" = "true" ]; then
            states+=(1)
        else
            states+=(0)
        fi
    done

    # Plain 폴백
    if ! tui_is_enabled; then
        local result=""
        local i=0
        while [ "$i" -lt "$count" ]; do
            local def_str="N"
            [ "${states[$i]}" -eq 1 ] && def_str="Y"
            local ans=""
            read -p "   ❓ ${labels[$i]}? (y/N, 기본: ${def_str}): " ans
            ans="${ans:-$def_str}"
            if [[ "$ans" =~ ^[Yy]$ ]]; then
                result="${result:+${result} }${values[$i]}"
            fi
            i=$((i + 1))
        done
        printf -v "$__out_var" '%s' "$result"
        return 0
    fi

    tui_install_trap
    _tui_hide_cursor
    _tui_enable_mouse

    _tui_println ""
    _tui_println "  ${TUI_BOLD}${prompt}${TUI_RESET}"
    _tui_println "  ${TUI_DIM}(↑/↓ · 마우스 클릭 토글 · Space 선택/해제 · Enter 확정 · ESC 이전)${TUI_RESET}"
    _tui_println ""

    local start_row="$_TUI_CUR_ROW"
    local render_lines=$((count + 2))
    local footer_row=$((start_row + count + 1))
    local cursor=0
    local first_draw=1
    local key=""

    while true; do
        if [ "$first_draw" -eq 0 ]; then
            printf '\033[%dA' "$render_lines"
        fi
        first_draw=0

        local i=0
        while [ "$i" -lt "$count" ]; do
            printf '\r\033[2K'
            local mark="[ ]"
            if [ "${states[$i]}" -eq 1 ]; then
                mark="${TUI_GREEN}[✓]${TUI_RESET}"
            fi
            if [ "$i" -eq "$cursor" ]; then
                echo -e "  ${TUI_BOLD}${TUI_CYAN}❯${TUI_RESET} ${mark} ${TUI_BOLD}${labels[$i]}${TUI_RESET}"
            else
                echo -e "    ${mark} ${labels[$i]}"
            fi
            i=$((i + 1))
        done

        printf '\r\033[2K\n'
        printf '\r\033[2K'
        echo -e "  ${TUI_DIM}[ ← 이전 ]   [ Enter 확정 ]   [ × 종료 ]${TUI_RESET}"

        key="$(tui_read_key)" || { return 130; }
        case "$key" in
            UP|k|MOUSE_UP)
                cursor=$(( (cursor - 1 + count) % count ))
                ;;
            DOWN|j|MOUSE_DOWN)
                cursor=$(( (cursor + 1) % count ))
                ;;
            SPACE)
                if [ "${states[$cursor]}" -eq 1 ]; then
                    states[$cursor]=0
                else
                    states[$cursor]=1
                fi
                ;;
            MOUSE_CLICK:*)
                local rest_m="${key#MOUSE_CLICK:}"
                local mcol="${rest_m%%:*}"
                local mrow="${rest_m#*:}"
                if tui_is_alt_screen; then
                    local clicked_idx=$((mrow - start_row))
                    if [ "$clicked_idx" -ge 0 ] && [ "$clicked_idx" -lt "$count" ]; then
                        cursor="$clicked_idx"
                        if [ "${states[$cursor]}" -eq 1 ]; then
                            states[$cursor]=0
                        else
                            states[$cursor]=1
                        fi
                    elif [ "$mrow" -eq "$footer_row" ]; then
                        if [ "$mcol" -le 13 ]; then
                            return 2
                        elif [ "$mcol" -ge 16 ] && [ "$mcol" -le 29 ]; then
                            local result=""
                            local i=0
                            while [ "$i" -lt "$count" ]; do
                                [ "${states[$i]}" -eq 1 ] && result="${result:+${result} }${values[$i]}"
                                i=$((i + 1))
                            done
                            printf -v "$__out_var" '%s' "$result"
                            return 0
                        elif [ "$mcol" -ge 31 ] && [ "$mcol" -le 42 ]; then
                            return 130
                        fi
                    fi
                fi
                ;;
            ENTER)
                local result=""
                local chosen_labels=""
                local i=0
                while [ "$i" -lt "$count" ]; do
                    if [ "${states[$i]}" -eq 1 ]; then
                        result="${result:+${result} }${values[$i]}"
                        chosen_labels="${chosen_labels:+${chosen_labels}, }${labels[$i]}"
                    fi
                    i=$((i + 1))
                done
                if ! tui_is_alt_screen; then
                    printf '\033[%dA' "$render_lines"
                    local c=0
                    while [ "$c" -lt "$render_lines" ]; do
                        printf '\r\033[2K\n'
                        c=$((c + 1))
                    done
                    printf '\033[%dA' "$render_lines"
                    if [ -n "$chosen_labels" ]; then
                        echo -e "  ${TUI_GREEN}✓${TUI_RESET} 선택됨: ${TUI_BOLD}${chosen_labels}${TUI_RESET}"
                    else
                        echo -e "  ${TUI_DIM}✓ 선택된 항목 없음${TUI_RESET}"
                    fi
                    _tui_show_cursor
                fi
                printf -v "$__out_var" '%s' "$result"
                return 0
                ;;
            ESC)
                return 2
                ;;
            q|Q)
                return 130
                ;;
        esac
    done
}

# @description 기본값 프리필 + 선택적 인라인 검증 콜백 지원 입력창
# @param $1 결과를 저장할 변수명
# @param $2 라벨 텍스트
# @param $3 기본값 (Optional)
# @param $4 검증 함수명 (Optional, 실패 시 0 이외 반환 및 메시지 출력)
# @return 0: 입력 완료
tui_input() {
    local __out_var="$1"
    local label="$2"
    local default_val="${3:-}"
    local validator="${4:-}"

    local val=""
    local was_mouse="${_TUI_MOUSE_ACTIVE:-0}"
    if [ "$was_mouse" -eq 1 ]; then
        _tui_disable_mouse
    fi
    if tui_is_enabled; then
        _tui_show_cursor
    fi

    while true; do
        if tui_is_enabled && [ "${BASH_VERSINFO[0]:-0}" -ge 4 ]; then
            _tui_println "  ${TUI_CYAN}›${TUI_RESET} ${TUI_BOLD}${label}${TUI_RESET}"
            read -e -r -i "$default_val" -p "    > " val
            _TUI_CUR_ROW=$((_TUI_CUR_ROW + 1))
        elif tui_is_enabled; then
            if [ -n "$default_val" ]; then
                _tui_println "  ${TUI_CYAN}›${TUI_RESET} ${TUI_BOLD}${label}${TUI_RESET} ${TUI_DIM}(Enter: ${default_val})${TUI_RESET}"
            else
                _tui_println "  ${TUI_CYAN}›${TUI_RESET} ${TUI_BOLD}${label}${TUI_RESET}"
            fi
            read -e -r -p "    > " val
            _TUI_CUR_ROW=$((_TUI_CUR_ROW + 1))
        else
            if [ -n "$default_val" ]; then
                read -r -p "   ${label} (기본값: ${default_val}): " val
            else
                read -r -p "   ${label}: " val
            fi
        fi

        val="${val:-$default_val}"

        if [ -n "$validator" ] && declare -F "$validator" >/dev/null 2>&1; then
            local err_msg=""
            if err_msg="$("$validator" "$val" 2>&1)"; then
                if tui_is_enabled; then
                    [ -n "$err_msg" ] && _tui_println "    ${TUI_GREEN}✓ ${err_msg}${TUI_RESET}"
                fi
                break
            else
                _tui_println "    ${TUI_RED}✗ ${err_msg:-유효하지 않은 입력입니다.}${TUI_RESET}"
                continue
            fi
        fi
        break
    done

    if tui_is_alt_screen; then
        _tui_hide_cursor
    fi
    if [ "$was_mouse" -eq 1 ]; then
        _tui_enable_mouse
    fi

    printf -v "$__out_var" '%s' "$val"
    return 0
}

# @description 좌/우 토글 + 마우스 클릭 지원 확인 창
# @param $1 질문 텍스트
# @param $2 기본값 (Y 또는 N, 기본값: N)
# @return 0: 예(Yes), 1: 아니오(No)
tui_confirm() {
    local prompt="$1"
    local default_ans="${2:-N}"
    local is_yes=0
    if [[ "$default_ans" =~ ^[Yy]$ ]]; then
        is_yes=1
    fi

    # Plain 폴백
    if ! tui_is_enabled; then
        local hint="y/N"
        [ "$is_yes" -eq 1 ] && hint="Y/n"
        local ans=""
        read -r -p "   ❓ ${prompt} (${hint}): " ans
        ans="${ans:-$default_ans}"
        [[ "$ans" =~ ^[Yy]$ ]] && return 0 || return 1
    fi

    tui_install_trap
    _tui_hide_cursor
    _tui_enable_mouse

    _tui_println ""
    _tui_println "  ${TUI_BOLD}${prompt}${TUI_RESET}"
    _tui_println "  ${TUI_DIM}(←/→ 토글 · 마우스 버튼 클릭 · Enter 확정)${TUI_RESET}"
    local btn_row="$_TUI_CUR_ROW"

    local key=""
    local first_draw=1
    while true; do
        if [ "$first_draw" -eq 0 ]; then
            printf '\r\033[2K'
        fi
        first_draw=0

        if [ "$is_yes" -eq 1 ]; then
            printf "  ${TUI_REVERSE}${TUI_GREEN}  [ 예 ]  ${TUI_RESET}   ${TUI_DIM} [ 아니오 ] ${TUI_RESET}"
        else
            printf "  ${TUI_DIM}  [ 예 ]  ${TUI_RESET}   ${TUI_REVERSE}${TUI_RED} [ 아니오 ] ${TUI_RESET}"
        fi

        key="$(tui_read_key)" || { echo ""; return 1; }
        case "$key" in
            LEFT|RIGHT|h|l|SPACE|MOUSE_UP|MOUSE_DOWN)
                if [ "$is_yes" -eq 1 ]; then is_yes=0; else is_yes=1; fi
                ;;
            MOUSE_CLICK:*)
                local rest_m="${key#MOUSE_CLICK:}"
                local mcol="${rest_m%%:*}"
                local mrow="${rest_m#*:}"
                if tui_is_alt_screen && [ "$mrow" -eq "$btn_row" ]; then
                    if [ "$mcol" -ge 3 ] && [ "$mcol" -le 12 ]; then
                        _TUI_CUR_ROW=$((btn_row + 1))
                        echo ""
                        return 0
                    elif [ "$mcol" -ge 15 ] && [ "$mcol" -le 28 ]; then
                        _TUI_CUR_ROW=$((btn_row + 1))
                        echo ""
                        return 1
                    fi
                fi
                ;;
            y|Y)
                echo ""
                _TUI_CUR_ROW=$((btn_row + 1))
                return 0
                ;;
            n|N|ESC)
                echo ""
                _TUI_CUR_ROW=$((btn_row + 1))
                return 1
                ;;
            ENTER)
                echo ""
                _TUI_CUR_ROW=$((btn_row + 1))
                if [ "$is_yes" -eq 1 ]; then
                    return 0
                else
                    return 1
                fi
                ;;
        esac
    done
}

# @description 백그라운드 명령 실행 + 스피너 표시 + 실패 시 캡처 로그 출력
# @param $1 진행 메시지
# @param $@ 실행할 명령어 및 인자
# @return 명령어 종료 코드
tui_spin() {
    local message="$1"
    shift

    if ! tui_is_enabled; then
        echo -e "   ℹ️  ${message}"
        "$@"
        return $?
    fi

    tui_install_trap
    _tui_hide_cursor

    local tmp_log
    tmp_log=$(mktemp 2>/dev/null || echo "/tmp/tui_spin_$$.log")

    "$@" >"$tmp_log" 2>&1 &
    local pid=$!

    local frames=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
    local i=0
    while kill -0 "$pid" 2>/dev/null; do
        printf '\r\033[2K  %b%s%b  %s' "$TUI_CYAN" "${frames[$i]}" "$TUI_RESET" "$message"
        i=$(( (i + 1) % ${#frames[@]} ))
        sleep 0.1
    done

    local exit_code=0
    wait "$pid" || exit_code=$?

    printf '\r\033[2K'
    if [ "$exit_code" -eq 0 ]; then
        _tui_println "  ${TUI_GREEN}✅${TUI_RESET} ${message}"
    else
        _tui_println "  ${TUI_RED}❌${TUI_RESET} ${message} (실패, 종료 코드: ${exit_code})"
        if [ -s "$tmp_log" ]; then
            _tui_println "  ${TUI_DIM}── 실행 로그 ───────────────────────────────────────────${TUI_RESET}"
            sed 's/^/     /' "$tmp_log"
            _tui_println "  ${TUI_DIM}────────────────────────────────────────────────────────${TUI_RESET}"
        fi
    fi

    rm -f "$tmp_log"
    if ! tui_is_alt_screen; then
        _tui_show_cursor
    fi
    return "$exit_code"
}
