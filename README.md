# Linux Agent Monitor (기본 과제)

Ubuntu 22.04 환경에서 **서버 기본 보안(SSH/UFW)**, **역할 기반 계정/권한(ACL)**, **애플리케이션 실행 환경**, **시스템 상태 관제 스크립트(`monitor.sh`) 및 `cron` 자동화**를 간결하게 구성한 프로젝트입니다.

> 보너스 과제(`report.sh`, 시간 기반 로그 압축/삭제)는 제외하고 **기본 과제**만 포함합니다.

## 프로젝트 구조

```text
linux-agent-monitor/
├── README.md              # 프로젝트 개요 및 빠른 시작 가이드
├── REPORT.md              # 요구사항 수행 내역서 (명령어 기록 + 필수 증거 8종)
└── scripts/
    ├── setup.sh           # 서버 초기 보안/계정/권한/환경변수/cron 자동 구성 스크립트
    └── monitor.sh         # [핵심] 시스템 상태 수집, 임계치 경고, 로그 로테이션 Bash 스크립트
```

## 핵심 구현 내용

1. **기본 보안 및 네트워크**
   - SSH 포트를 `20022`로 변경하고 `PermitRootLogin no`로 Root 원격 접속 차단
   - UFW 방화벽 활성화 후 `20022/tcp`(SSH), `15034/tcp`(APP) 인바운드만 허용
2. **계정 / 그룹 / 최소 권한(ACL)**
   - 계정: `agent-admin`(운영/cron), `agent-dev`(개발/`monitor.sh` 소유), `agent-test`(QA)
   - 그룹: `agent-common`(`admin, dev, test`), `agent-core`(`admin, dev`)
   - `upload_files`는 `agent-common` 그룹 R/W 허용, `api_keys`와 `/var/log/agent-app`은 `agent-core` 그룹만 접근 허용
3. **애플리케이션 실행 환경**
   - `AGENT_HOME`, `AGENT_PORT`, `AGENT_UPLOAD_DIR`, `AGENT_KEY_PATH`, `AGENT_LOG_DIR` 환경 변수 및 키 파일(`secret.key` / `t_secret.key`) 구성
   - 일반 계정(`agent-admin`)으로 실행하여 Boot Sequence 5단계 `[OK]` 및 `Agent READY` 확인
4. **관제 자동화 (`scripts/monitor.sh`) & `cron`**
   - 소유/권한: `agent-dev:agent-core`, `750 (rwxr-x---)`
   - 앱 프로세스 및 `15034` 포트 LISTEN 확인 (실패 시 `exit 1`)
   - UFW 방화벽 활성 상태 점검 (비활성 시 `[WARNING]` 출력 후 계속 진행)
   - CPU / MEM / DISK 사용률 수집 및 임계값(`20% / 10% / 80%`) 초과 시 `[WARNING]` 출력
   - `/var/log/agent-app/monitor.log`에 `>>`(이어쓰기) 방식으로 표준 포맷 기록 + `10MB / 10개 파일` 용량 로테이션 (`>`는 덮어쓰기로 기존 로그 유실 위험이 있으므로 누적 기록에는 `>>` 사용)
   - `agent-admin` 계정의 `crontab`으로 매분(`* * * * *`) 자동 실행

## 빠른 시작 (Ubuntu 22.04)

```bash
# 1. 저장소 클론 후 초기 환경 구성 (아키텍처에 맞는 제공 바이너리 경로 전달)
sudo bash scripts/setup.sh /path/to/agent-app-linux-x86

# 2. 일반 계정(agent-admin)으로 앱 실행
sudo -u agent-admin -i
/home/agent-admin/agent-app/agent-app-linux-x86

# 3. 다른 터미널에서 monitor.sh 수동 실행 및 로그 확인
sudo -u agent-admin /home/agent-admin/agent-app/bin/monitor.sh
tail -f /var/log/agent-app/monitor.log
```

자세한 수행 과정과 실제 검증 결과는 [REPORT.md](./REPORT.md)를 참고하세요.
