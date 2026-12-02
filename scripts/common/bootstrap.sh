#!/bin/bash
# ==============================================================================
# File: bootstrap.sh
# Description: 유틸리티 로드 및 폴백 정의를 위한 부트스트랩 스크립트
# Author: Jules (Code Health Agent)
# Since: 2026-02-11
# ==============================================================================

BOOTSTRAP_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"

# utils.sh 로드 시도
UTILS_PATH="$BOOTSTRAP_DIR/utils.sh"
if [ -f "$UTILS_PATH" ]; then
    source "$UTILS_PATH"
else
    # utils.sh를 찾을 수 없는 경우 기본 함수 정의 (Fallback)
    echo "Warning: utils.sh not found at $UTILS_PATH. Using basic logging."

    # ANSI color codes
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[0;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    BOLD='\033[1m'
    NC='\033[0m' # No Color

    log_header() {
        local message="$1"
        local icon="${2:-🚀}"
        echo -e "\n${BOLD}${BLUE}=== $icon $message ===${NC}"
    }
    log_step() { echo -e "\n${BOLD}${CYAN}➡️  $1${NC}"; }
    log_info() { echo -e "   ℹ️  $1"; }
    log_success() { echo -e "${BOLD}${GREEN}✅  $1${NC}"; }
    log_warning() { echo -e "${BOLD}${YELLOW}⚠️  $1${NC}"; }
    log_error() { echo -e "${BOLD}${RED}❌  $1${NC}"; }

    # 기본 유틸리티 함수 폴백
    add_path_to_profile() { return 1; }
    get_tail_bin_dir() {
        local is_user_mode="${1:-1}"
        local user_home="${2:-$HOME}"
        if [ "$is_user_mode" -eq 1 ]; then
            echo "$user_home/.local/bin"
        else
            echo "/usr/local/bin"
        fi
    }
    get_pid_file_path() {
        local is_user_mode="${1:-1}"
        local app_name="$2"
        local dest_dir="$3"
        if [ "$is_user_mode" -eq 0 ]; then
            echo "/run/${app_name}/${app_name}.pid"
        else
            if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -w "$XDG_RUNTIME_DIR" ]; then
                echo "$XDG_RUNTIME_DIR/${app_name}/${app_name}.pid"
            elif [ -d "/run/user/$(id -u)" ] && [ -w "/run/user/$(id -u)" ]; then
                echo "/run/user/$(id -u)/${app_name}/${app_name}.pid"
            else
                echo "${dest_dir}/run/${app_name}.pid"
            fi
        fi
    }
    is_safe_path() {
        local path=$1
        if [ -z "$path" ]; then return 1; fi
        local normalized_path
        normalized_path=$(readlink -f "$path" 2>/dev/null || echo "$path")
        if [[ ! "$normalized_path" =~ ^/ ]] || [[ "$normalized_path" == "/" ]]; then return 1; fi
        case "$normalized_path" in
            "/bin" | "/boot" | "/dev" | "/etc" | "/home" | "/lib" | "/lib64" | "/media" | "/mnt" | "/opt" | "/proc" | "/root" | "/run" | "/sbin" | "/srv" | "/sys" | "/tmp" | "/usr" | "/var" | "/usr/bin" | "/usr/sbin" | "/usr/lib" | "/var/log" | "/usr/local/bin" | "/usr/local/sbin" | "/usr/local/lib" | "/log") return 1 ;;
            "/bin/"* | "/boot/"* | "/dev/"* | "/etc/"* | "/lib/"* | "/lib64/"* | "/proc/"* | "/root/"* | "/run/"* | "/sbin/"* | "/sys/"* | "/usr/bin/"* | "/usr/sbin/"* | "/usr/lib/"* | "/usr/local/bin/"* | "/usr/local/sbin/"* | "/usr/local/lib/"*) return 1 ;;
        esac
        return 0
    }
    detect_docker_compose_cmd() { return 1; }
    detect_docker_runtime_mode() {
        DOCKER_RUNTIME_MODE="unavailable"
        DOCKER_CMD="docker"
        return 1
    }
    ensure_compose_user_setting() { return 1; }
    is_docker_container() { return 1; }
    wait_for_condition() {
        local condition_cmd="$1"
        local timeout="${2:-5}"
        local interval="${3:-0.2}"
        local start_time=$SECONDS
        while true; do
            if eval "$condition_cmd" >/dev/null 2>&1; then return 0; fi
            if (( SECONDS - start_time >= timeout )); then return 1; fi
            sleep "$interval"
        done
    }
fi
