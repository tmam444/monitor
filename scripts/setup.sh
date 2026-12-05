#!/usr/bin/env bash
# ==============================================================================
# setup.sh - Ubuntu 22.04 기본 보안, 계정/그룹/ACL, 앱 환경 및 cron 구성 스크립트
# 실행 방법: sudo bash scripts/setup.sh [agent-app 바이너리 경로(선택)]
# ==============================================================================

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] root 권한(sudo)으로 실행해 주세요: sudo bash $0"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BIN_SRC="${1:-}"
AGENT_HOME="/home/agent-admin/agent-app"
AGENT_PORT="15034"
AGENT_LOG_DIR="/var/log/agent-app"

echo "=== [1/6] 필수 패키지 확인 및 설치 ==="
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server ufw acl cron iproute2 procps

echo "=== [2/6] SSH 보안 설정 (포트 20022, Root 로그인 차단) ==="
SSHD_CONF="/etc/ssh/sshd_config"
sed -i 's/^#\?Port .*/Port 20022/' "$SSHD_CONF"
sed -i 's/^#\?PermitRootLogin .*/PermitRootLogin no/' "$SSHD_CONF"
grep -q "^Port 20022" "$SSHD_CONF" || echo "Port 20022" >> "$SSHD_CONF"
grep -q "^PermitRootLogin no" "$SSHD_CONF" || echo "PermitRootLogin no" >> "$SSHD_CONF"
sshd -t
systemctl enable --now ssh
systemctl restart ssh

echo "=== [3/6] 방화벽(UFW) 설정 (20022/tcp, 15034/tcp만 허용) ==="
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 20022/tcp
ufw allow 15034/tcp
ufw --force enable

echo "=== [4/6] 그룹 및 계정 생성 (최소 권한 원칙) ==="
groupadd -f agent-common
groupadd -f agent-core

id -u agent-admin &>/dev/null || useradd -m -s /bin/bash agent-admin
id -u agent-dev   &>/dev/null || useradd -m -s /bin/bash agent-dev
id -u agent-test  &>/dev/null || useradd -m -s /bin/bash agent-test

usermod -aG agent-common,agent-core agent-admin
usermod -aG agent-common,agent-core agent-dev
usermod -aG agent-common agent-test

echo "=== [5/6] 디렉토리, ACL 권한, 키 파일 및 환경 변수 구성 ==="
mkdir -p "$AGENT_HOME/bin" "$AGENT_HOME/upload_files" "$AGENT_HOME/api_keys" "$AGENT_LOG_DIR"

# 상위 경로 탐색(x) 권한을 agent-common 그룹에 부여 (upload_files 협업용)
setfacl -m g:agent-common:x /home/agent-admin
chown agent-admin:agent-common "$AGENT_HOME"
chmod 750 "$AGENT_HOME"

# upload_files: agent-common 그룹 전체 R/W 허용
chown agent-admin:agent-common "$AGENT_HOME/upload_files"
chmod 2770 "$AGENT_HOME/upload_files"
setfacl -b "$AGENT_HOME/upload_files"
setfacl -m g:agent-common:rwx,d:g:agent-common:rwx "$AGENT_HOME/upload_files"

# api_keys, /var/log/agent-app: agent-core 그룹만 R/W 허용 (agent-test 차단)
for sec_dir in "$AGENT_HOME/api_keys" "$AGENT_LOG_DIR"; do
    chown agent-admin:agent-core "$sec_dir"
    chmod 2770 "$sec_dir"
    setfacl -b "$sec_dir"
    setfacl -m g:agent-core:rwx,d:g:agent-core:rwx "$sec_dir"
done

# bin 디렉토리 및 monitor.sh 배치 (소유자: agent-dev, 그룹: agent-core, 권한: 750)
chown agent-dev:agent-core "$AGENT_HOME/bin"
chmod 750 "$AGENT_HOME/bin"
install -o agent-dev -g agent-core -m 750 "$SCRIPT_DIR/monitor.sh" "$AGENT_HOME/bin/monitor.sh"

# API 키 파일 생성 (바이너리는 secret.key, 문서 예시는 t_secret.key를 참조하므로 둘 다 생성)
printf "agent_api_key_test\n" > "$AGENT_HOME/api_keys/secret.key"
printf "agent_api_key_test\n" > "$AGENT_HOME/api_keys/t_secret.key"
chown agent-admin:agent-core "$AGENT_HOME/api_keys/secret.key" "$AGENT_HOME/api_keys/t_secret.key"
chmod 640 "$AGENT_HOME/api_keys/secret.key" "$AGENT_HOME/api_keys/t_secret.key"

# 제공 앱 바이너리가 인자로 전달된 경우 복사
if [[ -n "$APP_BIN_SRC" && -f "$APP_BIN_SRC" ]]; then
    APP_NAME="$(basename "$APP_BIN_SRC")"
    install -o agent-admin -g agent-core -m 750 "$APP_BIN_SRC" "$AGENT_HOME/$APP_NAME"
    echo "[INFO] 앱 바이너리 설치 완료: $AGENT_HOME/$APP_NAME"
fi

# 환경 변수 등록 (/etc/profile.d/agent-env.sh 및 agent-admin .bashrc)
cat <<EOF > /etc/profile.d/agent-env.sh
export AGENT_HOME="$AGENT_HOME"
export AGENT_PORT="$AGENT_PORT"
export AGENT_UPLOAD_DIR="\$AGENT_HOME/upload_files"
export AGENT_KEY_PATH="\$AGENT_HOME/api_keys"
export AGENT_LOG_DIR="$AGENT_LOG_DIR"
EOF
chmod 644 /etc/profile.d/agent-env.sh

if ! grep -q "AGENT_HOME=" /home/agent-admin/.bashrc; then
    cat /etc/profile.d/agent-env.sh >> /home/agent-admin/.bashrc
    chown agent-admin:agent-admin /home/agent-admin/.bashrc
else
    sed -i 's|^export AGENT_KEY_PATH=.*|export AGENT_KEY_PATH="$AGENT_HOME/api_keys"|' /home/agent-admin/.bashrc
fi

echo "=== [6/6] cron 서비스 활성화 및 agent-admin 매분 실행 등록 ==="
systemctl enable --now cron
CRON_JOB="* * * * * $AGENT_HOME/bin/monitor.sh >/dev/null 2>&1"
(crontab -u agent-admin -l 2>/dev/null | grep -v "monitor.sh" || true; echo "$CRON_JOB") | crontab -u agent-admin -

echo ""
echo "[DONE] 기본 서버 환경 및 관제 자동화 구성이 완료되었습니다."
