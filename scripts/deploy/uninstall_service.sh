#!/bin/bash
# ==============================================================================
# File: uninstall_service.sh
# Description: 서비스 제거 스크립트 (Legacy / Docker 배포 방식 모두 지원)
#              배포 방식을 자동 감지하여 적절한 제거 절차를 수행합니다.
# Author: 윤명준 (MJ Yun)
# Since: 2026-02-11
# ==============================================================================

# --- [Script Init] ---
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"

# 부트스트랩 (유틸리티 로드 및 폴백)
if [ -f "$SCRIPT_DIR/bootstrap.sh" ]; then
    source "$SCRIPT_DIR/bootstrap.sh"
elif [ -f "$SCRIPT_DIR/../common/bootstrap.sh" ]; then
    source "$SCRIPT_DIR/../common/bootstrap.sh"
fi

# --- [Constants & Variables] ---
# @appName@은 Gradle 빌드 시 실제 프로젝트 이름으로 치환됨
APP_NAME="@appName@"
# 배포 방식에 따라 INSTALL_DIR 결정:
# - Legacy 모드: 스크립트가 bin/ 또는 deploy/ 하위에 있으므로 부모 디렉토리가 설치 루트
# - Docker 모드: 스크립트가 설치 루트에 직접 있으므로 SCRIPT_DIR 자체가 설치 루트
if [ "$(basename "$SCRIPT_DIR")" = "bin" ] || [ "$(basename "$SCRIPT_DIR")" = "deploy" ]; then
    INSTALL_DIR="$(dirname "$SCRIPT_DIR")"
else
    INSTALL_DIR="$SCRIPT_DIR"
fi

# 환경 변수 파일 (로그 경로 등 확인용)
# Legacy: bin/.env / Docker: .env (INSTALL_DIR 바로 아래)
if [ -f "$INSTALL_DIR/.env" ]; then
    PROP_FILE="$INSTALL_DIR/.env"
elif [ -f "$SCRIPT_DIR/.env" ]; then
    PROP_FILE="$SCRIPT_DIR/.env"
else
    PROP_FILE="$SCRIPT_DIR/.env"
fi

# 배포 권한 모드 설정: 기본값은 일반 사용자(Non-root) 배포 모드 (Default: User Mode)
IS_USER_MODE=1
DRY_RUN=0

# 시스템/루트(sudo) 배포 모드 환경변수 감지
if [ "${SUDO_MODE:-}" = "true" ] || [ "${ROOT_MODE:-}" = "true" ] || [ "${USE_SUDO:-}" = "true" ] || [ "${SYSTEM_MODE:-}" = "true" ]; then
    IS_USER_MODE=0
elif [ "${NON_ROOT:-}" = "true" ] || [ "${USER_MODE:-}" = "true" ]; then
    IS_USER_MODE=1
fi

for arg in "$@"; do
    case "$arg" in
        --help|-h)
            echo "사용법: $0 [옵션]"
            echo "  --sudo, --root, --system   시스템(root) 모드로 설치된 서비스 제거"
            echo "  --user, --non-root         일반 사용자(Non-root) 모드로 설치된 서비스 제거 (기본값)"
            echo "  --no-tui                   TUI 화면을 끄고 기존 텍스트 프롬프트 모드로 실행"
            echo "  --dry-run                  실제 삭제 없이 제거 대상 및 계획만 출력"
            echo "  --help, -h                 도움말 출력"
            exit 0
            ;;
        --no-tui)
            NO_TUI=1
            export NO_TUI
            ;;
        --dry-run)
            DRY_RUN=1
            ;;
        --sudo|--root|--system|--system-mode)
            IS_USER_MODE=0
            ;;
        --user|--non-root|--user-mode)
            IS_USER_MODE=1
            ;;
    esac
done

# 실행 유저 확인
REAL_USER=${SUDO_USER:-$USER}
USER_HOME=$(getent passwd "$REAL_USER" 2>/dev/null | cut -d: -f6)
[ -z "$USER_HOME" ] && USER_HOME="$HOME"

# 배포 방식 (자동 감지 또는 사용자 선택)
DEPLOY_MODE=""

# Docker-compose 명령어 (Docker 모드에서만 사용)
DOCKER_COMPOSE_CMD=""

# --- [Functions] ---

# @description 현재 배포 방식을 자동으로 감지
# docker-compose.yml 파일 또는 Systemd 서비스 파일의 내용을 기반으로 판단
detect_deploy_mode() {
    log_step "배포 방식 감지 중..."

    local USER_SERVICE_FILE="$USER_HOME/.config/systemd/user/$APP_NAME.service"
    local SERVICE_FILE="/etc/systemd/system/$APP_NAME.service"

    # 0. User Mode Systemd 서비스 파일 감지
    if [ "$IS_USER_MODE" -eq 1 ] || [ -f "$USER_SERVICE_FILE" ]; then
        IS_USER_MODE=1
        if [ -f "$USER_SERVICE_FILE" ]; then
            if grep -q "docker" "$USER_SERVICE_FILE" 2>/dev/null; then
                DEPLOY_MODE="docker"
                log_info "Docker 배포 방식 감지됨 (User Mode Systemd 서비스 파일 기반)"
                return
            else
                DEPLOY_MODE="legacy"
                log_info "Legacy 배포 방식 감지됨 (User Mode Systemd 서비스 파일 기반)"
                return
            fi
        fi
    fi

    # 1. Systemd 서비스 파일에서 감지 (System Mode)
    if [ -f "$SERVICE_FILE" ]; then
        if grep -q "docker" "$SERVICE_FILE" 2>/dev/null; then
            DEPLOY_MODE="docker"
            log_info "Docker 배포 방식 감지됨 (Systemd 서비스 파일 기반)"
            return
        else
            DEPLOY_MODE="legacy"
            log_info "Legacy 배포 방식 감지됨 (Systemd 서비스 파일 기반)"
            return
        fi
    fi

    # 2. SysVinit init.d 스크립트에서 감지
    local INIT_SCRIPT="/etc/init.d/$APP_NAME"
    if [ -f "$INIT_SCRIPT" ]; then
        if grep -q "docker" "$INIT_SCRIPT" 2>/dev/null; then
            DEPLOY_MODE="docker"
            log_info "Docker 배포 방식 감지됨 (init.d 스크립트 기반)"
            return
        else
            DEPLOY_MODE="legacy"
            log_info "Legacy 배포 방식 감지됨 (init.d 스크립트 기반)"
            return
        fi
    fi

    # 3. 설치 디렉토리 내 docker-compose.yml 존재 여부로 감지
    if [ -f "$INSTALL_DIR/docker-compose.yml" ]; then
        DEPLOY_MODE="docker"
        log_info "Docker 배포 방식 감지됨 (docker-compose.yml 파일 기반)"
        return
    fi

    # 4. 자동 감지 실패
    if tui_is_enabled; then
        return 1
    fi
    log_warning "배포 방식을 자동으로 감지할 수 없습니다."
    if ! tui_select DEPLOY_MODE "제거할 배포 방식을 선택하세요" 0 \
        "legacy|Legacy|Java(Jar/Tomcat) 직접 실행 방식" \
        "docker|Docker|Docker 컨테이너 실행 방식"; then
        tui_screen_exit
        log_info "삭제가 취소되었습니다."
        exit 0
    fi
}

# @description 로그 경로 사전 탐색 (.env 기반)
resolve_uninstall_log_path() {
    local ENV_TARGET="$PROP_FILE"
    if [ "$DEPLOY_MODE" = "legacy" ]; then
        if [ -f "$INSTALL_DIR/bin/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/bin/.env"
        elif [ -f "$INSTALL_DIR/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/.env"
        fi
    elif [ "$DEPLOY_MODE" = "docker" ]; then
        if [ -f "$INSTALL_DIR/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/.env"
        elif [ -f "$INSTALL_DIR/bin/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/bin/.env"
        fi
    fi

    DETECTED_LOG_PATH=""
    if [ -f "$ENV_TARGET" ]; then
        local LOG_PATH_Line
        LOG_PATH_Line=$(grep "^LOG_PATH=" "$ENV_TARGET" 2>/dev/null | head -n 1)
        if [ -n "$LOG_PATH_Line" ]; then
            DETECTED_LOG_PATH=$(echo "$LOG_PATH_Line" | cut -d'=' -f2 | tr -d '"' | tr -d "'")
        fi
    fi
    DETECTED_LOG_PATH="${DETECTED_LOG_PATH:-$INSTALL_DIR/log}"
}

# @description 풀스크린 TUI 서비스 제거 마법사 (방식 선택 ↔ 삭제 옵션 체크박스 ↔ 확인)
run_tui_uninstall_wizard() {
    local WIZ_TITLE="🗑️ 서비스 삭제  ·  ${APP_NAME}"
    local WIZ_SUB="설치 디렉토리: ${INSTALL_DIR}"
    local STEP_LABELS="방식 선택,삭제 옵션,최종 확인"
    local step=2
    local mode_detected=1
    if [ -z "$DEPLOY_MODE" ]; then
        mode_detected=0
        step=1
    fi

    UNINSTALL_WIZARD_DONE=0
    DELETE_LOGS_CHOICE=0
    DELETE_IMAGE_CHOICE=0

    local IMAGE_TAG="@dockerImage@"
    if [[ "$IMAGE_TAG" == "@""dockerImage@" ]]; then
        IMAGE_TAG="${APP_NAME}:latest"
    fi

    tui_screen_enter

    while true; do
        case "$step" in
            1)
                tui_frame_begin "$WIZ_TITLE" "$WIZ_SUB" 1 "$STEP_LABELS"
                if ! tui_select DEPLOY_MODE "제거할 배포 방식을 선택하세요" 0 \
                    "legacy|Legacy|Java(Jar/Tomcat) 직접 실행 방식" \
                    "docker|Docker|Docker 컨테이너 실행 방식"; then
                    tui_screen_exit
                    log_info "삭제가 취소되었습니다."
                    exit 0
                fi
                step=2
                ;;
            2)
                resolve_uninstall_log_path
                local opts=()
                [ -d "$DETECTED_LOG_PATH" ] && opts+=("logs|로그 디렉토리 함께 삭제 (${DETECTED_LOG_PATH})|off")
                [ "$DEPLOY_MODE" = "docker" ] && opts+=("image|Docker 이미지 함께 삭제 (${IMAGE_TAG})|off")

                if [ ${#opts[@]} -eq 0 ]; then
                    step=3
                    continue
                fi

                tui_frame_begin "$WIZ_TITLE" "$WIZ_SUB" 2 "$STEP_LABELS"
                local selected=""
                tui_multiselect selected "추가로 삭제할 항목을 선택하세요 (선택 안 함 시 보존)" "${opts[@]}"
                local rc=$?
                if [ "$rc" -eq 2 ]; then
                    if [ "$mode_detected" -eq 0 ]; then
                        step=1
                        continue
                    fi
                    tui_screen_exit
                    log_info "삭제가 취소되었습니다."
                    exit 0
                elif [ "$rc" -ne 0 ]; then
                    tui_screen_exit
                    log_info "삭제가 취소되었습니다."
                    exit 0
                fi

                DELETE_LOGS_CHOICE=0
                DELETE_IMAGE_CHOICE=0
                case " $selected " in *" logs "*) DELETE_LOGS_CHOICE=1 ;; esac
                case " $selected " in *" image "*) DELETE_IMAGE_CHOICE=1 ;; esac
                step=3
                ;;
            3)
                resolve_uninstall_log_path
                local log_summary="보존"
                [ "$DELETE_LOGS_CHOICE" -eq 1 ] && log_summary="${RED}삭제${NC} (${DETECTED_LOG_PATH})"
                local img_summary="해당 없음"
                if [ "$DEPLOY_MODE" = "docker" ]; then
                    img_summary="보존 (${IMAGE_TAG})"
                    [ "$DELETE_IMAGE_CHOICE" -eq 1 ] && img_summary="${RED}삭제${NC} (${IMAGE_TAG})"
                fi

                tui_frame_begin "$WIZ_TITLE" "$WIZ_SUB" 3 "$STEP_LABELS"
                tui_summary_box "⚠️ 삭제 대상 최종 확인 (되돌릴 수 없음)" \
                    "앱 이름|${APP_NAME}" \
                    "배포 방식|${DEPLOY_MODE}" \
                    "설치 경로|${RED}${INSTALL_DIR}${NC}" \
                    "로그 데이터|${log_summary}" \
                    "Docker 이미지|${img_summary}"

                local decision=""
                tui_select decision "정말로 서비스를 삭제하시겠습니까?" 1 \
                    "run|삭제 실행|서비스 중지·등록 해제 및 선택 항목 삭제" \
                    "edit|삭제 옵션 다시 선택|이전 단계로 돌아가기" \
                    "cancel|취소|변경 사항 없이 종료"
                local rc=$?
                if [ "$rc" -eq 2 ] || [ "$decision" = "edit" ]; then
                    if [ -d "$DETECTED_LOG_PATH" ] || [ "$DEPLOY_MODE" = "docker" ]; then
                        step=2
                    elif [ "$mode_detected" -eq 0 ]; then
                        step=1
                    else
                        tui_screen_exit
                        log_info "삭제가 취소되었습니다."
                        exit 0
                    fi
                    continue
                elif [ "$rc" -ne 0 ] || [ "$decision" = "cancel" ]; then
                    tui_screen_exit
                    log_info "삭제가 취소되었습니다."
                    exit 0
                fi

                tui_screen_exit
                UNINSTALL_WIZARD_DONE=1
                return 0
                ;;
        esac
    done
}

# @description 서비스 제거 메인 함수
uninstall_service() {
    UNINSTALL_WIZARD_DONE=0
    DELETE_LOGS_CHOICE=0
    DELETE_IMAGE_CHOICE=0

    if tui_is_enabled; then
        # 출력 없이 자동 감지 시도 후 풀스크린 마법사 진입
        detect_deploy_mode >/dev/null 2>&1 || true
        run_tui_uninstall_wizard
    else
        tui_header "🗑️ 서비스 삭제  ·  $APP_NAME" "설치 디렉토리: $INSTALL_DIR"
        log_warning "이 작업은 되돌릴 수 없습니다."
        detect_deploy_mode
        log_info "제거 대상 배포 방식: $DEPLOY_MODE"
        if [ "${DRY_RUN:-0}" -ne 1 ]; then
            confirm_uninstall
        fi
    fi

    # DRY-RUN 모드: 계획 리포트 출력 (풀스크린 유지, 기본값=종료로 실제 삭제 전환 선택 가능)
    if [ "${DRY_RUN:-0}" -eq 1 ]; then
        resolve_uninstall_log_path
        local tail_script
        tail_script="$(get_tail_bin_dir "$IS_USER_MODE" "$USER_HOME")/tail-log-${APP_NAME}.sh"
        local svc_file="/etc/systemd/system/${APP_NAME}.service"
        [ "$IS_USER_MODE" -eq 1 ] && svc_file="${USER_HOME}/.config/systemd/user/${APP_NAME}.service"

        if tui_is_enabled; then
            tui_screen_enter
            tui_frame_begin "🧪 [DRY-RUN] 서비스 삭제  ·  ${APP_NAME}" "설치 디렉토리: ${INSTALL_DIR}" 3 "방식 선택,삭제 옵션,실행 계획"
        fi

        tui_summary_box "🧪 DRY-RUN 삭제 계획 (실제 변경 없음)" \
            "앱 이름|${APP_NAME}" \
            "배포 방식|${DEPLOY_MODE}" \
            "설치 경로|${INSTALL_DIR}" \
            "서비스 파일|${svc_file}" \
            "감지 로그 경로|${DETECTED_LOG_PATH}" \
            "로그 스크립트|${tail_script}"

        echo -e "  ${BOLD}예정 작업 (시뮬레이션):${NC}"
        [ "$DEPLOY_MODE" = "docker" ] && echo "   1) docker compose down 컨테이너 정리"
        echo "   2) 서비스 중지, 비활성화 및 서비스 유닛 삭제"
        echo "   3) Cron / logrotate 설정 제거"
        echo "   4) 로그 디렉토리 삭제 여부 확인 (${DETECTED_LOG_PATH})"
        [ "$DEPLOY_MODE" = "docker" ] && echo "   5) Docker 이미지 삭제 여부 확인"
        echo "   6) 유틸리티 스크립트(${tail_script}) 및 설치 경로(${INSTALL_DIR}) 삭제"
        echo ""
        log_success "DRY-RUN 완료: 어떠한 파일이나 서비스도 삭제되지 않았습니다."

        if tui_is_enabled; then
            local dry_action=""
            if tui_select dry_action "드라이런 검증이 완료되었습니다. 어떻게 진행할까요?" 0 \
                "exit|여기서 종료 (변경 없음)|어떠한 파일이나 서비스도 삭제하지 않고 종료" \
                "run|이 계획대로 실제 삭제하기|위 대상 서비스 및 파일 삭제 진행"; then
                tui_screen_exit
                if [ "$dry_action" = "run" ]; then
                    DRY_RUN=0
                    log_info "드라이런 계획대로 실제 삭제를 시작합니다."
                else
                    log_info "DRY-RUN 완료: 변경 사항 없이 종료되었습니다."
                    return 0
                fi
            else
                tui_screen_exit
                log_info "DRY-RUN 완료: 변경 사항 없이 종료되었습니다."
                return 0
            fi
        else
            return 0
        fi
    fi

    # 1. 서비스 중지 및 비활성화
    stop_and_disable_service

    # 2. Cron 작업 삭제
    remove_cron

    # 3. 로그 삭제 확인
    remove_logs

    # [Docker 전용] Docker 이미지 삭제
    if [ "$DEPLOY_MODE" = "docker" ]; then
        remove_docker_image
    fi

    # 4. 유틸리티 스크립트 삭제
    remove_utility_scripts

    # 5. 설치 디렉토리 삭제
    remove_install_dir

    log_header "삭제 완료"
    echo -e "   ${GREEN}모든 구성 요소가 제거되었습니다. 이용해 주셔서 감사합니다.${NC}"
}

# @description 사용자에게 삭제 확인 요청
confirm_uninstall() {
    if tui_is_enabled; then
        tui_screen_enter
        tui_frame_begin "🗑️ 서비스 삭제  ·  ${APP_NAME}" "설치 디렉토리: ${INSTALL_DIR}" 2 "방식 선택,삭제 확인,제거"
        tui_summary_box "⚠️ 삭제 대상 확인" \
            "앱 이름|${APP_NAME}" \
            "배포 방식|${DEPLOY_MODE}" \
            "설치 경로|${INSTALL_DIR}"
    fi
    if ! tui_confirm "정말로 삭제하시겠습니까?" "N"; then
        tui_screen_exit
        log_info "삭제가 취소되었습니다."
        exit 0
    fi
    tui_screen_exit
}

# @description 서비스 중지 및 비활성화 (Legacy + Docker 통합)
# Docker 모드에서는 서비스 중지 전 docker-compose down을 먼저 실행
stop_and_disable_service() {
    log_step "서비스 중지 및 비활성화..."

    # Docker 모드: docker-compose down으로 컨테이너 먼저 정리
    if [ "$DEPLOY_MODE" = "docker" ]; then
        local COMPOSE_FILE="$INSTALL_DIR/docker-compose.yml"
        if [ -f "$COMPOSE_FILE" ]; then
            log_info "컨테이너 정리 중 (docker-compose down)..."
            detect_docker_compose_cmd
            $DOCKER_COMPOSE_CMD -f "$COMPOSE_FILE" down 2>/dev/null || true
        fi
    fi

    # 1. User Mode Systemd 서비스 제거
    if [ "$IS_USER_MODE" -eq 1 ] && command -v systemctl >/dev/null 2>&1; then
        local USER_SERVICE_FILE="$USER_HOME/.config/systemd/user/$APP_NAME.service"
        if systemctl --user is-active --quiet $APP_NAME 2>/dev/null; then
            log_info "서비스 중지 중 (User Mode)..."
            systemctl --user stop $APP_NAME
        fi
        if systemctl --user is-enabled --quiet $APP_NAME 2>/dev/null; then
            log_info "서비스 비활성화 중 (User Mode)..."
            systemctl --user disable $APP_NAME
        fi

        if [ -f "$USER_SERVICE_FILE" ]; then
            log_info "서비스 파일 삭제: $USER_SERVICE_FILE"
            rm -f "$USER_SERVICE_FILE"
            systemctl --user daemon-reload
        fi
        log_success "서비스가 사용자 데몬에서 제거되었습니다."
        return 0
    fi

    # 2. System Mode 서비스 제거
    local SERVICE_FILE="/etc/systemd/system/$APP_NAME.service"
    local INIT_SCRIPT="/etc/init.d/$APP_NAME"

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet $APP_NAME 2>/dev/null; then
            log_info "서비스 중지 중..."
            systemctl stop $APP_NAME
        fi
        if systemctl is-enabled --quiet $APP_NAME 2>/dev/null; then
            log_info "서비스 비활성화 중..."
            systemctl disable $APP_NAME
        fi

        if [ -f "$SERVICE_FILE" ]; then
            log_info "서비스 파일 삭제: $SERVICE_FILE"
            rm "$SERVICE_FILE"
            systemctl daemon-reload
        fi
    elif [ -f "$INIT_SCRIPT" ]; then
        service $APP_NAME stop 2>/dev/null || true
        rm "$INIT_SCRIPT"
        if command -v chkconfig >/dev/null 2>&1; then
            chkconfig --del $APP_NAME
        elif command -v update-rc.d >/dev/null 2>&1; then
            update-rc.d -f $APP_NAME remove
        fi
    fi

    log_success "서비스가 시스템에서 제거되었습니다."
}

# @description Cron 작업 제거
remove_cron() {
    if [ "$IS_USER_MODE" -eq 1 ]; then
        if command -v crontab >/dev/null 2>&1; then
            local TMP_CRON=$(mktemp)
            (crontab -l 2>/dev/null | grep -v "$APP_NAME" || true) > "$TMP_CRON"
            crontab "$TMP_CRON" 2>/dev/null || true
            rm -f "$TMP_CRON"
            log_success "사용자 Cron 작업이 제거되었습니다."
        fi
        return 0
    fi

    local LOGROTATE_FILE="/etc/logrotate.d/$APP_NAME"
    if [ -f "$LOGROTATE_FILE" ]; then
        log_info "로그 로테이션 설정 삭제: $LOGROTATE_FILE"
        rm -f "$LOGROTATE_FILE"
        log_success "로그 로테이션 설정이 제거되었습니다."
    fi

    local CRON_FILE="/etc/cron.d/$APP_NAME"
    if [ -f "$CRON_FILE" ]; then
        log_info "Cron 작업 삭제: $CRON_FILE"
        rm -f "$CRON_FILE"
        log_success "Cron 작업이 제거되었습니다."
    fi

    # 시스템 모드 런타임 디렉토리(/run/$APP_NAME) 정리
    if [ -d "/run/$APP_NAME" ]; then
        rm -rf "/run/$APP_NAME" 2>/dev/null || true
    fi
}

# @description 로그 파일 및 디렉토리 제거 확인
remove_logs() {
    log_step "로그 데이터 처리"

    # 배포 방식에 따라 .env 파일 우선순위 결정
    local ENV_TARGET="$PROP_FILE"
    if [ "$DEPLOY_MODE" = "legacy" ]; then
        if [ -f "$INSTALL_DIR/bin/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/bin/.env"
        elif [ -f "$INSTALL_DIR/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/.env"
        fi
    elif [ "$DEPLOY_MODE" = "docker" ]; then
        if [ -f "$INSTALL_DIR/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/.env"
        elif [ -f "$INSTALL_DIR/bin/.env" ]; then
            ENV_TARGET="$INSTALL_DIR/bin/.env"
        fi
    fi

    # 로그 경로 파악 (.env 읽기)
    local LOG_PATH=""
    if [ -f "$ENV_TARGET" ]; then
        local LOG_PATH_Line
        LOG_PATH_Line=$(grep "^LOG_PATH=" "$ENV_TARGET" 2>/dev/null | head -n 1)
        if [ -n "$LOG_PATH_Line" ]; then
            LOG_PATH=$(echo "$LOG_PATH_Line" | cut -d'=' -f2 | tr -d '"' | tr -d "'")
        fi
    fi
    # 기본값
    LOG_PATH="${LOG_PATH:-$INSTALL_DIR/log}"

    if [ -d "$LOG_PATH" ]; then
        log_info "감지된 로그 경로: $LOG_PATH"
        local DO_DEL_LOG=0
        if [ "${UNINSTALL_WIZARD_DONE:-0}" -eq 1 ]; then
            DO_DEL_LOG="${DELETE_LOGS_CHOICE:-0}"
        elif tui_confirm "로그 파일도 함께 삭제하시겠습니까?" "N"; then
            DO_DEL_LOG=1
        fi
        if [ "$DO_DEL_LOG" -eq 1 ]; then
            if is_safe_path "$LOG_PATH"; then
                # 로그 경로가 앱 전용 디렉토리이면 전체 삭제
                log_info "로그 디렉토리 삭제 중..."
                if rm -rf "$LOG_PATH" && [ ! -d "$LOG_PATH" ]; then
                    log_success "로그 디렉토리가 삭제되었습니다: $LOG_PATH"
                else
                    log_error "로그 디렉토리를 완전히 삭제하지 못했습니다: $LOG_PATH"
                    log_warning "상위 디렉토리($(dirname "$LOG_PATH"))의 쓰기 권한 부족 또는 사용 중인 파일이 있는지 확인하세요."
                fi
            else
                # 시스템 공유 디렉토리인 경우 APP_NAME으로 시작하는 파일만 선택 삭제
                log_warning "'$LOG_PATH' 는 시스템 공유 디렉토리입니다."
                log_info "디렉토리 전체 삭제 대신 '$APP_NAME' 관련 파일만 삭제합니다."
                local DELETED_COUNT=0
                # Using -delete is much faster than rm in a loop (no process fork for each file)
                while IFS= read -r -d '' f; do
                    log_info "삭제: $f"
                    DELETED_COUNT=$((DELETED_COUNT + 1))
                done < <(find "$LOG_PATH" -maxdepth 1 -name "${APP_NAME}*" -delete -print0 2>/dev/null)

                if [ "$DELETED_COUNT" -gt 0 ]; then
                    log_success "$DELETED_COUNT 개의 로그 파일이 삭제되었습니다."
                else
                    log_info "삭제할 '$APP_NAME' 관련 로그 파일이 없습니다."
                fi
            fi
        else
            log_info "로그 파일은 보존되었습니다."
        fi
    else
        log_info "로그 디렉토리가 존재하지 않습니다."
    fi
}

# @description Docker 이미지 제거 (Docker 모드 전용)
remove_docker_image() {
    log_step "Docker 이미지 정리"

    # tar 아카이브 파일 삭제 (있는 경우)
    local TAR_FILE="$INSTALL_DIR/$APP_NAME.tar"
    if [ -f "$TAR_FILE" ]; then
        log_info "Docker 이미지 아카이브 발견: $TAR_FILE"
        rm "$TAR_FILE"
        log_success "이미지 아카이브 삭제됨."
    fi

    # Docker 이미지 이름 결정
    local IMAGE_TAG="@dockerImage@"
    if [[ "$IMAGE_TAG" == "@""dockerImage@" ]]; then
        IMAGE_TAG="${APP_NAME}:latest"
    fi

    # Docker 이미지 삭제 여부 확인
    local DO_DEL_IMG=0
    if [ "${UNINSTALL_WIZARD_DONE:-0}" -eq 1 ]; then
        DO_DEL_IMG="${DELETE_IMAGE_CHOICE:-0}"
    elif tui_confirm "Docker 이미지($IMAGE_TAG)를 삭제하시겠습니까?" "N"; then
        DO_DEL_IMG=1
    fi
    if [ "$DO_DEL_IMG" -eq 1 ]; then
        if docker image inspect "$IMAGE_TAG" >/dev/null 2>&1; then
            docker rmi "$IMAGE_TAG"
            log_success "Docker 이미지 삭제 완료 ($IMAGE_TAG)"
        else
            log_warning "이미지 '$IMAGE_TAG'를 찾을 수 없어 삭제를 건너뜁니다."
        fi

        # 롤백용 임시 태그(${APP_NAME}:rollback-*)가 남아있으면 함께 정리
        local ROLLBACK_TAGS
        ROLLBACK_TAGS=$(docker images --format "{{.Repository}}:{{.Tag}}" 2>/dev/null | grep "^${APP_NAME}:rollback-" || true)
        if [ -n "$ROLLBACK_TAGS" ]; then
            while IFS= read -r rtag; do
                [ -n "$rtag" ] && docker rmi "$rtag" >/dev/null 2>&1 || true
            done <<< "$ROLLBACK_TAGS"
            log_info "롤백용 임시 Docker 이미지 태그도 함께 정리했습니다."
        fi
    fi
}

# @description 유틸리티 스크립트 제거 (tail-log 등)
remove_utility_scripts() {
    log_step "유틸리티 스크립트 정리"
    local TAIL_SCRIPT
    TAIL_SCRIPT="$(get_tail_bin_dir "$IS_USER_MODE" "$USER_HOME")/tail-log-${APP_NAME}.sh"
    if [ -f "$TAIL_SCRIPT" ]; then
        log_info "로그 확인 스크립트 삭제: $TAIL_SCRIPT"
        rm -f "$TAIL_SCRIPT"
    fi

    # 구 경로(~/bin) 잔여 스크립트도 함께 정리
    local LEGACY_TAIL_SCRIPT="$USER_HOME/bin/tail-log-${APP_NAME}.sh"
    if [ "$LEGACY_TAIL_SCRIPT" != "$TAIL_SCRIPT" ] && [ -f "$LEGACY_TAIL_SCRIPT" ]; then
        log_info "구 경로 로그 확인 스크립트 삭제: $LEGACY_TAIL_SCRIPT"
        rm -f "$LEGACY_TAIL_SCRIPT"
    fi
}

# @description 설치 디렉토리 제거
remove_install_dir() {
    log_step "설치 파일 삭제"
    log_info "설치 디렉토리 제거: $INSTALL_DIR"

    if ! is_safe_path "$INSTALL_DIR"; then
        log_error "잘못된 또는 위험한 설치 경로 감지 ($INSTALL_DIR). 삭제를 중단합니다."
        exit 1
    fi

    # 현재 작업 디렉토리가 삭제 대상 내부일 경우 상위 디렉토리로 이동 후 삭제 수행
    local PARENT_DIR
    PARENT_DIR="$(dirname "$INSTALL_DIR")"
    if [ -d "$PARENT_DIR" ]; then
        cd "$PARENT_DIR" 2>/dev/null || cd /
    else
        cd /
    fi

    if rm -rf "$INSTALL_DIR" && [ ! -d "$INSTALL_DIR" ]; then
        log_success "설치 디렉토리가 삭제되었습니다: $INSTALL_DIR"
    else
        log_error "설치 디렉토리를 완전히 삭제하지 못했습니다: $INSTALL_DIR"
        log_warning "상위 디렉토리($PARENT_DIR)에 쓰기 권한이 없거나(sudo 필요), 사용 중인 프로세스/파일이 남아있을 수 있습니다."
        exit 1
    fi
}


# --- [Execution] ---

# 실행 권한 확인
if [ "$IS_USER_MODE" -ne 1 ]; then
    # 시스템 배포 모드(--sudo/--root)는 root 권한 필수
    if [ "$EUID" -ne 0 ]; then
        log_error "이 스크립트는 시스템 배포 모드(--sudo / --root)로 지정되어 root 권한(sudo)으로 실행해야 합니다."
        echo -e "   ${YELLOW}sudo 명령어로 실행해주세요:${NC}"
        echo -e "   👉 ${GREEN}sudo ./uninstall_service.sh --sudo${NC}"
        echo -e "   ${CYAN}💡 일반 사용자 모드로 설치된 서비스를 삭제하려면 옵션 없이 단독 실행하세요:${NC}"
        echo -e "   👉 ${GREEN}./uninstall_service.sh${NC}"
        exit 1
    fi
else
    # 일반 사용자 모드(기본값)인 경우: 시스템 환경(/opt 또는 /etc/systemd/system)에만 존재하는 서비스인지 확인
    if [ "$EUID" -ne 0 ] && [ ! -f "$USER_HOME/.config/systemd/user/$APP_NAME.service" ] && [[ "$INSTALL_DIR" != "$USER_HOME"* ]]; then
        if [ -f "/etc/systemd/system/$APP_NAME.service" ] || [[ "$INSTALL_DIR" == "/opt/"* ]]; then
            log_error "시스템 환경(/opt 또는 /etc/systemd/system)에 설치된 서비스가 감지되었습니다."
            echo -e "   ${YELLOW}해당 시스템 서비스를 삭제하려면 sudo 권한과 '--sudo' 옵션을 사용해주세요:${NC}"
            echo -e "   👉 ${GREEN}sudo ./uninstall_service.sh --sudo${NC}"
            exit 1
        fi
    fi
fi

uninstall_service
