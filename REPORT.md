# 요구사항 수행 내역서 (기본 과제)

- **과제명**: 컴퓨터가 알아서 자기 상태를 점검하게 만들기 (기본 과제만 수행, 보너스 과제 제외)
- **검증 환경**: Ubuntu 22.04.5 LTS (`x86_64`)
- **자동화 스크립트**: [scripts/monitor.sh](./scripts/monitor.sh) (Bash), 초기 구성: [scripts/setup.sh](./scripts/setup.sh)

---

## 1. 수행 내역 요약 (설정 / 명령어 기록)

| 영역 | 적용 설정 및 주요 명령어 |
| --- | --- |
| **SSH 보안** | `/etc/ssh/sshd_config`에 `Port 20022`, `PermitRootLogin no` 적용 후 `systemctl restart ssh` |
| **방화벽(UFW)** | `ufw default deny incoming`, `ufw allow 20022/tcp`, `ufw allow 15034/tcp`, `ufw --force enable` |
| **계정 / 그룹** | 그룹: `agent-common`, `agent-core` / 계정: `agent-admin`(admin), `agent-dev`(dev), `agent-test`(test) |
| **디렉토리 / ACL** | `upload_files` (`agent-common` R/W), `api_keys`·`/var/log/agent-app` (`agent-core` ONLY R/W) |
| **환경 변수** | `/etc/profile.d/agent-env.sh` 및 `~agent-admin/.bashrc`에 `AGENT_HOME`, `AGENT_PORT`, `AGENT_UPLOAD_DIR`, `AGENT_KEY_PATH`, `AGENT_LOG_DIR` 등록 |
| **스크립트 권한** | `$AGENT_HOME/bin/monitor.sh` (`chown agent-dev:agent-core`, `chmod 750`) |
| **자동 실행(cron)** | `crontab -u agent-admin`: `* * * * * /home/agent-admin/agent-app/bin/monitor.sh >/dev/null 2>&1` |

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
