# 요구사항 수행 내역서 (기본 과제)

- **과제명**: 컴퓨터가 알아서 자기 상태를 점검하게 만들기 (기본 과제만 수행, 보너스 과제 제외)
- **검증 환경**: Ubuntu 22.04.5 LTS (`x86_64`)
- **자동화 스크립트**: [scripts/monitor.sh](./scripts/monitor.sh) (Bash), 초기 구성: [scripts/setup.sh](./scripts/setup.sh)

---

## 1. 수행 내역 요약 (설정 / 명령어 기록)

| 영역 | 적용 설정 및 주요 명령어 | 설계 이유 (최소 권한 / 보안) |
| --- | --- | --- |
| **SSH 보안** | `/etc/ssh/sshd_config`에 `Port 20022`, `PermitRootLogin no` 적용 후 `systemctl restart ssh` | 기본 포트(22) 스캔 회피 및 Root 직접 로그인 차단으로 무차별 대입 공격면 축소 |
| **방화벽(UFW)** | `ufw default deny incoming`, `ufw default allow outgoing`, `ufw allow 20022/tcp`, `ufw allow 15034/tcp`, `ufw --force enable` | 인바운드 기본 차단(`deny`) 후 필수 서비스 포트만 허용하는 화이트리스트 정책 적용 |
| **계정 / 그룹** | 그룹: `agent-common`, `agent-core` / 계정: `agent-admin`, `agent-dev`, `agent-test` | 역할별 책임 분리(운영·개발·QA) 및 최소 권한 원칙 적용 |
| **디렉토리 / ACL** | `upload_files` (`agent-common` R/W), `api_keys`·`/var/log/agent-app` (`agent-core` ONLY R/W) | `agent-test` 계정의 키 탈취 및 운영 로그 위·변조/삭제 위험 차단 |
| **환경 변수** | `/etc/profile.d/agent-env.sh`, `~agent-admin/.bashrc`에 `AGENT_*` 5종 등록 | 실행 계정·cron 환경과 무관하게 일관된 경로/포트 고정 |
| **스크립트 권한** | `$AGENT_HOME/bin/monitor.sh` (`chown agent-dev:agent-core`, `chmod 750`) | 개발자(`agent-dev`)만 수정 가능, `agent-core` 소속 운영자(`agent-admin`)가 실행 가능 |
| **자동 실행(cron)** | `crontab -u agent-admin`: `* * * * * /home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1` | 매분 자동 관제 및 로그 누적 |

### 계정별 역할 및 권한 범위
- **`agent-admin` (운영/cron 실행자, `agent-common` + `agent-core`)**: 앱 실행, `upload_files`·`api_keys`·`/var/log/agent-app` 접근, `monitor.sh` 실행(`rx`) 및 `crontab` 소유.
- **`agent-dev` (개발자, `agent-common` + `agent-core`)**: `monitor.sh` 소유/수정(`rwx`), `upload_files`·`api_keys`·로그 조회 가능.
- **`agent-test` (QA/테스트, `agent-common` ONLY)**: 공용 `upload_files`만 R/W 가능하며, `api_keys`·`/var/log/agent-app`·`bin/monitor.sh` 접근은 차단됨.

> **참고 (제공 바이너리 확인 사항)**
> 과제 문서에는 `AGENT_KEY_PATH`가 `$AGENT_HOME/api_keys/t_secret.key`로 안내되어 있으나, 실제 제공된 `agent-app-linux-x86` 바이너리는 `AGENT_KEY_PATH`로 디렉토리(`/home/agent-admin/agent-app/api_keys`)를 기대하고 그 안의 `secret.key` 파일을 읽도록 구현되어 있습니다. 이에 `setup.sh`에서 `AGENT_KEY_PATH="$AGENT_HOME/api_keys"`로 설정하고 `secret.key`와 `t_secret.key`를 모두 생성했습니다.

---

## 2. 필수 증거 자료 체크리스트 (실측 확인)

### [1] SSH 포트 변경(20022) 및 Root 원격 접속 차단 확인

```text
$ grep -E "^(Port|PermitRootLogin)" /etc/ssh/sshd_config
Port 20022
PermitRootLogin no

$ ss -tulnp | grep sshd
tcp   LISTEN 0      128                 0.0.0.0:20022      0.0.0.0:*    users:(("sshd",pid=4075,fd=3))
tcp   LISTEN 0      128                    [::]:20022         [::]:*    users:(("sshd",pid=4075,fd=4))
```

- 전체 리스닝 포트 확인 시 `ss -tuln`(비루트 실행 가능)으로 `0.0.0.0:20022`, `[::]:20022`, `0.0.0.0:15034` 등 모든 열린 TCP/UDP 소켓을 한눈에 점검합니다.
- **브루트포스(로그인 시도 억제) 추가 대응 전략**: 포트 변경(`20022`)과 `PermitRootLogin no` 외에도, 실제 운영 시에는 `ufw limit 20022/tcp` 속도 제한, `fail2ban`을 통한 반복 실패 IP 자동 차단, `PasswordAuthentication no`(SSH 키 기반 인증 전용) 적용을 권장합니다.

### [2] 방화벽(UFW) 활성화 및 `20022/tcp`, `15034/tcp`만 허용 확인

```text
$ ufw status numbered
Status: active

     To                         Action      From
     --                         ------      ----
[ 1] 20022/tcp                  ALLOW IN    Anywhere
[ 2] 15034/tcp                  ALLOW IN    Anywhere
[ 3] 20022/tcp (v6)             ALLOW IN    Anywhere (v6)
[ 4] 15034/tcp (v6)             ALLOW IN    Anywhere (v6)
```

- 기본 정책으로 `default deny incoming` / `default allow outgoing`을 적용해 불필요한 외부 인바운드 접근을 전면 차단하고, SSH(`20022/tcp`)와 앱(`15034/tcp`)만 예외적으로 허용했습니다.

### [3] 계정 / 그룹(`agent-admin`/`dev`/`test`, `agent-common`/`core`) 생성 확인

```text
$ id agent-admin
uid=1000(agent-admin) gid=1002(agent-admin) groups=1002(agent-admin),1000(agent-common),1001(agent-core)

$ id agent-dev
uid=1001(agent-dev) gid=1003(agent-dev) groups=1003(agent-dev),1000(agent-common),1001(agent-core)

$ id agent-test
uid=1002(agent-test) gid=1004(agent-test) groups=1004(agent-test),1000(agent-common)
```

### [4] 디렉토리 구조 및 권한(ACL 포함) 확인

```text
$ ls -la /home/agent-admin/agent-app /home/agent-admin/agent-app/bin /var/log/agent-app
/home/agent-admin/agent-app:
drwxr-x---  1 agent-admin agent-common      84 Dec  5 13:13 .
drwxr-x---+ 1 agent-admin agent-admin       72 Dec  5 13:13 ..
-rwxr-x---  1 agent-admin agent-core   6498144 Dec  5 13:13 agent-app-linux-x86
drwxrws---+ 1 agent-admin agent-core        24 Dec  5 13:13 api_keys
drwxr-x---  1 agent-dev   agent-core        20 Dec  5 13:13 bin
drwxrws---+ 1 agent-admin agent-common       0 Dec  5 13:13 upload_files

/home/agent-admin/agent-app/bin:
-rwxr-x--- 1 agent-dev   agent-core   5641 Dec  5 13:13 monitor.sh

$ getfacl -p /home/agent-admin/agent-app/upload_files /home/agent-admin/agent-app/api_keys /var/log/agent-app
# file: /home/agent-admin/agent-app/upload_files
# owner: agent-admin
# group: agent-common
# flags: -s-
user::rwx
group::rwx
group:agent-common:rwx
mask::rwx
other::---
default:user::rwx
default:group::rwx
default:group:agent-common:rwx
default:mask::rwx
default:other::---

# file: /home/agent-admin/agent-app/api_keys
# owner: agent-admin
# group: agent-core
# flags: -s-
user::rwx
group::rwx
group:agent-core:rwx
mask::rwx
other::---
default:user::rwx
default:group::rwx
default:group:agent-core:rwx
default:mask::rwx
default:other::---

# file: /var/log/agent-app
# owner: agent-admin
# group: agent-core
# flags: -s-
user::rwx
group::rwx
group:agent-core:rwx
mask::rwx
other::---
default:user::rwx
default:group::rwx
default:group:agent-core:rwx
default:mask::rwx
default:other::---
```

권한 분리 검증 (`agent-test` 계정 기준):

```text
$ su -s /bin/bash agent-test -c "touch /home/agent-admin/agent-app/upload_files/test_qa.txt && echo agent-test_upload_OK && rm /home/agent-admin/agent-app/upload_files/test_qa.txt"
agent-test_upload_OK

$ su -s /bin/bash agent-test -c "ls /home/agent-admin/agent-app/api_keys"
ls: cannot open directory '/home/agent-admin/agent-app/api_keys': Permission denied

$ su -s /bin/bash agent-test -c "ls /var/log/agent-app"
ls: cannot open directory '/var/log/agent-app': Permission denied
```

- **민감 디렉토리 최소권한 이유**: `api_keys`와 `/var/log/agent-app`을 `agent-core` 전용으로 제한하여, 일반/QA 계정(`agent-test`) 침해 또는 실수로 인한 인증 키 유출 및 감사 로그 변조·삭제를 원천 차단합니다.

### [5] 앱 Boot Sequence 5단계 `[OK]` 및 `"Agent READY"` / 포트 `0.0.0.0:15034` LISTEN 확인

```text
>>> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
   ... Running as service user 'agent-admin' (uid=1000)
[2/5] Verifying Environment Variables     [OK]
   ... All required Envs correct
[3/5] Checking Required Files             [OK]
   ... Verified 'secret.key' with correct key string.
[4/5] Checking Port Availability          [OK]
   ... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
   ... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY
2026-12-05 13:14:42,572 [INFO] [SafetyGuard] Process priority lowered (nice=10).
2026-12-05 13:14:42,572 [INFO] Agent listening at port 15034

$ ss -tulnp | grep 15034
tcp   LISTEN 0      1                   0.0.0.0:15034      0.0.0.0:*    users:(("agent-app-linux",pid=6542,fd=4))
```

- **Boot 단계별 실패 시 복구 절차**:
  - `[1/5]` 실패(root 실행): `su -l agent-admin`으로 일반 계정 전환 후 재실행
  - `[2/5]` 실패(환경변수 누락/오류): `source /etc/profile.d/agent-env.sh` 적용 후 `env | grep AGENT_` 확인
  - `[3/5]` 실패(키 파일 누락/불일치): `$AGENT_HOME/api_keys/secret.key` 내용(`agent_api_key_test`) 및 권한(`640`) 복구
  - `[4/5]` 실패(포트 충돌): `ss -tulnp | grep 15034`로 기존 점유 프로세스 확인·종료 후 재실행
  - `[5/5]` 실패(로그 권한 오류): `/var/log/agent-app` 소유·ACL(`agent-core:rwx`) 확인 후 재실행

### [6] `monitor.sh` 실행 결과 (프로세스 / 포트 / 방화벽 / 리소스 / 경고 / 비정상 종료)

1) 정상 상태 실행 (`agent-admin` 계정):

```text
$ su -s /bin/bash agent-admin -c "/home/agent-admin/agent-app/bin/monitor.sh"
====== SYSTEM MONITOR RESULT ======

[HEALTH CHECK]
Checking agent process... [OK] (PID: 6540)
Checking port 15034... [OK]

[FIREWALL CHECK]
Checking UFW firewall... [OK] (active)

[RESOURCE MONITORING]
CPU Usage : 2.7%
MEM Usage : 2.6%
DISK Used : 1%

[INFO] Log appended: /var/log/agent-app/monitor.log
```

2) 예외 동작 검증:
- **앱 중지 시 (`exit 1`)**: `Checking agent process... [FAIL]` / `[ERROR] Agent process is not running. Exiting.` (`EXIT_CODE=1`)
- **UFW 비활성 시 (종료하지 않고 경고만 출력)**: `[WARNING] UFW firewall is inactive!` 출력 후 리소스 수집/로그 기록 정상 완료 (`EXIT_CODE=0`)
- **10MB 초과 로그 로테이션**: `monitor.log`가 10MB(`10485760` bytes) 이상이 되면 `monitor.log.1` ~ `monitor.log.9`로 로테이션(최대 10개 파일 유지) 확인

### [7] `/var/log/agent-app/monitor.log` 누적 기록 확인

```text
$ cat /var/log/agent-app/monitor.log
[2026-12-05 13:14:46] PID:6540 CPU:2.7% MEM:2.6% DISK_USED:1%
[2026-12-05 13:15:02] PID:6540 CPU:0.0% MEM:3.0% DISK_USED:1%
[2026-12-05 13:16:01] PID:6540 CPU:1.7% MEM:3.3% DISK_USED:1%
[2026-12-05 13:17:02] PID:6540 CPU:4.0% MEM:3.4% DISK_USED:1%
```

- **로그 필드 포맷·단위 정책**: `[YYYY-MM-DD HH:MM:SS]`(실행 시각), `PID:<정수>`(앱 PID), `CPU:<소수점 1자리>%`, `MEM:<소수점 1자리>%`, `DISK_USED:<정수>%`(`/`) 파티션 사용률.
- **리다이렉션 `>` vs `>>` 차이**: `>`는 대상 파일을 매번 덮어쓰기(초기화)하므로 기존 로그가 유실되고, `>>`는 파일 끝에 이어쓰기(append)를 수행해 시계열 로그를 누적 보존합니다. `monitor.sh`는 로그 기록에 `>>`를 사용하고, 로테이션 직후 빈 파일 생성 시에만 `: > "$LOG_FILE"`을 사용합니다.

### [8] `crontab` 매분 실행 등록 및 자동 실행 확인

```text
$ crontab -u agent-admin -l
* * * * * /home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1

$ grep -i "monitor.sh" /var/log/syslog | tail -n 4
Dec  5 13:14:01 agent-mission-test CRON[5074]: (agent-admin) CMD (/home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1)
Dec  5 13:15:01 agent-mission-test CRON[6571]: (agent-admin) CMD (/home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1)
Dec  5 13:16:01 agent-mission-test CRON[6601]: (agent-admin) CMD (/home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1)
Dec  5 13:17:01 agent-mission-test CRON[6629]: (agent-admin) CMD (/home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1)
```

---

## 3. 설계 결정 및 운영 정책 정리

### 3.1 명령어 선택 이유 (정확도 / 경량성 / 비대화형 안전성)
- **프로세스 조회 (`pgrep -o -x`)**: `ps | grep` 파이프 방식은 `grep` 또는 `bash -c` 래퍼가 함께 매칭되는 오탐 위험이 있어, 정확한 프로세스명(`comm`)만 조회하는 `pgrep -o -x`를 사용해 가볍고 정확하게 PID를 식별했습니다.
- **포트 조회 (`ss -tln`)**: 구형 `netstat`보다 커널 넷링크 소켓을 직접 조회해 빠르며, `-p` 옵션 없이 `-tln`만 사용하여 비루트(`agent-admin`) 권한에서도 오류 없이 리스닝 포트를 확인합니다.
- **CPU 수집 (`/proc/stat` + `awk`)**: `top`은 터미널(`TERM`) 및 로케일 설정에 따라 `cron` 환경에서 출력 파싱이 깨질 수 있어, 커널 통계 파일 `/proc/stat`을 0.5초 간격으로 읽어 순수 `awk` 연산으로 계산했습니다.
- **메모리·디스크 (`free -m`, `df -P /`)**: POSIX 고정 포맷(`-P`)을 사용해 마운트 경로 길이와 무관하게 안정적으로 퍼센트를 추출합니다.

### 3.2 `logrotate` 대신 스크립트 기반 로테이션을 선택한 이유
- 시스템 `logrotate`(`/etc/logrotate.d/`)는 보통 `root` 권한으로 일/시간 단위 크론에 의해 실행되므로, 일반 계정(`agent-admin`)이 1분 주기로 실행하는 환경에서는 실행 시점 사이에 로그가 10MB를 초과할 수 있습니다.
- 따라서 `monitor.sh` 내부에서 매 실행마다 `stat -c%s`로 파일 크기를 즉시 검사해 로테이션(`10MB × 최대 10개 파일`)하도록 구현했습니다. (단점: `logrotate`의 내장 `compress`/시스템 통합 관리 기능은 없으므로, 장기 운영 시 `/etc/logrotate.d/agent-app`에 `size 10M`, `rotate 10`, `copytruncate` 규칙을 병행할 수 있습니다.)

### 3.3 경고(`WARNING`)와 치명적 오류(`exit 1`) 분리 이유 및 임계값 근거
- **동작 분리 이유**: 프로세스/포트 부재는 서비스 장애 상태이므로 `exit 1`로 즉시 종료해 장애를 알리고, 방화벽 비활성·임계값 초과는 서비스가 동작 중인 경고 상황이므로 관제 연속성과 시계열 로그 수집을 유지하기 위해 종료하지 않고 `[WARNING]`만 출력합니다.
- **임계값 근거 (`CPU > 20%`, `MEM > 10%`, `DISK_USED > 80%`)**: 제공된 테스트 앱이 저사양·유휴 서버 환경에서 점진적 부하를 발생시키므로 부하 징후를 조기에 포착하기 위해 `CPU 20%`, `MEM 10%`로 민감하게 설정했고, 루트 디스크 고갈 방지 기준으로는 통상 운영 기준인 `80%`를 적용했습니다.

### 3.4 장애 대응 및 운영자 승계 절차
- **프로세스/포트 비정상 종료(`exit 1`) 통보**: `cron` 실행 시 오류를 놓치지 않도록 `crontab`에 `MAILTO`를 설정하거나 `/var/log/agent-app/cron.err`로 stderr를 기록해 외부 알람(Slack/이메일/모니터링 에이전트)과 연동합니다.
- **프로세스는 있으나 포트 미개방 시 점검 순서**: ① `ss -tln`으로 실제 바인딩 주소·포트 확인 → ② 앱 콘솔 로그 및 환경변수(`AGENT_PORT`)·포트 충돌 여부 점검 → ③ `ufw status` 방화벽 규칙 확인 후 앱 재기동.
- **cron 실행 실패 탐지 및 복구**: `/var/log/syslog`에서 `CRON.*monitor.sh` 미기록 또는 `Permission denied` 패턴을 확인하고, `systemctl status cron` 재기동, `monitor.sh` 권한(`750`, `agent-dev:agent-core`) 및 `/var/log/agent-app` ACL을 복구합니다.
- **로그 급증 시 대응 우선순위**: ① **단기(즉시)**: 구버전 백업(`monitor.log.5~9`) 압축·삭제 또는 `truncate -s 0`으로 디스크 포화 해소 → ② **중기(자동)**: 스크립트 `10MB × 10개` 로테이션 유지 → ③ **장기(모니터링)**: 반복 경고 원인 분석 및 수집 주기/임계값 재조정.
- **운영자 전환 시 권한 승계**: 신규 운영 계정을 `usermod -aG agent-common,agent-core <new_user>`로 그룹에 편입해 스크립트·로그 권한을 승계하고, 기존 계정 그룹 제거 후 `crontab`을 이관합니다.

### 3.5 웹서버 전환 시 체크리스트
- `scripts/monitor.sh`에서 프로세스명(`find_agent_pid`: 예 `nginx`, `gunicorn`) 및 포트(`AGENT_PORT`: `80`/`443`/`8080`) 변경
- `ufw allow` 규칙을 웹 서비스 포트(`80/tcp`, `443/tcp`)에 맞게 갱신
- 단순 TCP LISTEN 외에 `curl -fsS http://127.0.0.1:${AGENT_PORT}/health` HTTP 200 응답 검증 추가
- 웹서버 로그 경로(`/var/log/nginx/`) 및 트래픽 특성에 맞춘 CPU/MEM/DISK 임계값 재조정
