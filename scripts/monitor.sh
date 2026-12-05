#!/usr/bin/env bash
# ==============================================================================
# monitor.sh - 시스템 상태 수집 및 로깅 자동화 스크립트 (기본 과제)
# 위치: $AGENT_HOME/bin/monitor.sh (소유자: agent-dev, 그룹: agent-core, 권한: 750)
# 실행: agent-admin 계정의 crontab으로 매분 실행
# ==============================================================================

set -u

# 환경 변수 기본값 (cron 등 비대화형 쉘에서도 동일하게 동작하도록 지정)
AGENT_HOME="${AGENT_HOME:-/home/agent-admin/agent-app}"
AGENT_PORT="${AGENT_PORT:-15034}"
AGENT_LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
LOG_FILE="${AGENT_LOG_DIR}/monitor.log"

# 임계값 및 로그 보존 정책
CPU_THRESHOLD=20
MEM_THRESHOLD=10
DISK_THRESHOLD=80
MAX_LOG_BYTES=10485760   # 10MB (10 * 1024 * 1024)
MAX_BACKUP_COUNT=9       # monitor.log + .1 ~ .9 = 최대 10개 파일 유지

# ------------------------------------------------------------------------------
# 1. Health Check (프로세스 / 포트 확인 -> 비정상 시 즉시 종료 exit 1)
# ------------------------------------------------------------------------------
find_agent_pid() {
    local pid
    pid=$(pgrep -o -x "agent-app-linux" 2>/dev/null || true)
    if [[ -z "$pid" ]]; then
        pid=$(pgrep -o -f "^([^[:space:]]*python[^[:space:]]*[[:space:]]+)?([^[:space:]]*/)?(agent_app\.py|agent-app)([[:space:]]|$)" 2>/dev/null || true)
    fi
    echo "$pid"
}

is_port_listening() {
    ss -tln 2>/dev/null | grep -qE "(:|\\.)${AGENT_PORT}[[:space:]]"
}

# ------------------------------------------------------------------------------
# 2. 상태 점검 (방화벽 UFW 활성화 확인 -> 비활성 시 경고만 출력)
# ------------------------------------------------------------------------------
is_firewall_active() {
    if [[ $EUID -eq 0 ]]; then
        ufw status 2>/dev/null | grep -qi "Status: active"
    elif sudo -n ufw status >/dev/null 2>&1; then
        sudo -n ufw status 2>/dev/null | grep -qi "Status: active"
    elif [[ -r /etc/ufw/ufw.conf ]]; then
        grep -qi "^ENABLED=yes" /etc/ufw/ufw.conf
    else
        return 1
    fi
}

# ------------------------------------------------------------------------------
# 3. 자원 수집 (/proc/stat 기반 CPU, free 기반 MEM, df 기반 DISK)
# ------------------------------------------------------------------------------
get_cpu_usage() {
    local line1 line2
    line1=$(awk '/^cpu / {print $2, $3, $4, $5, $6, $7, $8}' /proc/stat)
    sleep 0.5
    line2=$(awk '/^cpu / {print $2, $3, $4, $5, $6, $7, $8}' /proc/stat)

    awk -v l1="$line1" -v l2="$line2" 'BEGIN {
        split(l1, a, " "); split(l2, b, " ");
        idle1 = a[4] + a[5]; idle2 = b[4] + b[5];
        tot1 = 0; tot2 = 0;
        for (i = 1; i <= 7; i++) { tot1 += a[i]; tot2 += b[i]; }
        dt = tot2 - tot1; di = idle2 - idle1;
        if (dt <= 0) printf "0.0";
        else printf "%.1f", (dt - di) / dt * 100;
    }'
}

get_mem_usage() {
    free -m | awk '/^Mem:/ {printf "%.1f", ($3 / $2) * 100}'
}

get_disk_usage() {
    df -P / | awk 'NR==2 {gsub(/%/, "", $5); print $5}'
}

# ------------------------------------------------------------------------------
# 4. 로그 용량 관리 (10MB 초과 시 최대 10개 파일 로테이션)
# ------------------------------------------------------------------------------
rotate_logs_if_needed() {
    [[ -f "$LOG_FILE" ]] || return 0
    local size
    size=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    if (( size >= MAX_LOG_BYTES )); then
        local i
        rm -f "${LOG_FILE}.${MAX_BACKUP_COUNT}"
        for (( i = MAX_BACKUP_COUNT - 1; i >= 1; i-- )); do
            if [[ -f "${LOG_FILE}.${i}" ]]; then
                mv "${LOG_FILE}.${i}" "${LOG_FILE}.$((i + 1))"
            fi
        done
        mv "$LOG_FILE" "${LOG_FILE}.1"
        : > "$LOG_FILE"
    fi
}

# ==============================================================================
# 메인 실행 흐름
# ==============================================================================
echo "====== SYSTEM MONITOR RESULT ======"
echo ""
echo "[HEALTH CHECK]"

APP_PID=$(find_agent_pid || true)
if [[ -z "$APP_PID" ]]; then
    echo "Checking agent process... [FAIL]"
    echo "[ERROR] Agent process is not running. Exiting."
    exit 1
fi
echo "Checking agent process... [OK] (PID: ${APP_PID})"

if ! is_port_listening; then
    echo "Checking port ${AGENT_PORT}... [FAIL]"
    echo "[ERROR] Port ${AGENT_PORT} is not in LISTEN state. Exiting."
    exit 1
fi
echo "Checking port ${AGENT_PORT}... [OK]"

echo ""
echo "[FIREWALL CHECK]"
if is_firewall_active; then
    echo "Checking UFW firewall... [OK] (active)"
else
    echo "[WARNING] UFW firewall is inactive!"
fi

CPU_USAGE=$(get_cpu_usage)
MEM_USAGE=$(get_mem_usage)
DISK_USED=$(get_disk_usage)

echo ""
echo "[RESOURCE MONITORING]"
echo "CPU Usage : ${CPU_USAGE}%"
echo "MEM Usage : ${MEM_USAGE}%"
echo "DISK Used : ${DISK_USED}%"

# 임계값 경고 출력 (스크립트 종료하지 않음)
if awk -v v="$CPU_USAGE" -v t="$CPU_THRESHOLD" 'BEGIN {exit !(v > t)}'; then
    echo "[WARNING] CPU threshold exceeded (${CPU_USAGE}% > ${CPU_THRESHOLD}%)"
fi
if awk -v v="$MEM_USAGE" -v t="$MEM_THRESHOLD" 'BEGIN {exit !(v > t)}'; then
    echo "[WARNING] MEM threshold exceeded (${MEM_USAGE}% > ${MEM_THRESHOLD}%)"
fi
if (( DISK_USED > DISK_THRESHOLD )); then
    echo "[WARNING] DISK_USED threshold exceeded (${DISK_USED}% > ${DISK_THRESHOLD}%)"
fi

# 로그 파일 기록
mkdir -p "$AGENT_LOG_DIR"
rotate_logs_if_needed

TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
LOG_LINE="[${TIMESTAMP}] PID:${APP_PID} CPU:${CPU_USAGE}% MEM:${MEM_USAGE}% DISK_USED:${DISK_USED}%"
echo "$LOG_LINE" >> "$LOG_FILE"

echo ""
echo "[INFO] Log appended: ${LOG_FILE}"
