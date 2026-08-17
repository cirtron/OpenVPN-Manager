# OpenVPN 서버 관리 도구

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · **한국어**

OpenVPN 서버를 설치하고 사용자를 관리하는 단일 파일 메뉴형 Bash 스크립트입니다. 인자를 외울 필요 없이 실행한 뒤 번호만 고르면 됩니다.

---

## 개요

`openvpn-manager.sh`는 전체 수명 주기를 처리합니다. OpenVPN 설치, PKI 구축, NAT 및 방화벽 규칙 설정, 클라이언트 인증서 발급과 폐기, 그리고 완전한 제거까지 지원합니다. 각 클라이언트에는 인증서와 키가 내장된 단일 `.ovpn` 파일이 생성되므로 따로 복사할 파일이 없습니다.

## 주요 기능

- **메뉴 방식** — 인자도, 설정 파일 수동 편집도 필요 없습니다.
- **다양한 배포판 지원** — Debian, Ubuntu, Raspbian, Linux Mint, Pop!\_OS, RHEL, CentOS, Rocky, AlmaLinux, Oracle Linux, Fedora, Arch, Manjaro, EndeavourOS.
- **최신 암호화** — EC(`prime256v1`) PKI, SHA-512 다이제스트, `tls-crypt`, AES-256-GCM.
- **DH 대기 없음** — `dh none`과 ECDHE를 사용하므로 수 분이 걸리는 Diffie-Hellman 생성 과정이 없습니다.
- **버전 자동 대응** — OpenVPN 2.5 이상에서는 `data-ciphers`를, 2.4에서는 `ncp-ciphers`를 작성합니다.
- **실질적인 폐기** — 처음부터 `crl-verify`를 활성화하므로 폐기된 클라이언트는 재접속할 수 없습니다.
- **단일 파일 클라이언트 설정** — `<ca>`, `<cert>`, `<key>`, `<tls-crypt>`가 내장된 `.ovpn`.
- **방화벽 연동** — iptables 규칙을 systemd 유닛으로 관리하며, firewalld나 ufw가 활성화된 경우 함께 설정합니다.
- **문제 진단 용이** — 모든 PKI 명령을 기록하고, 실패 시 정확한 명령과 로그 마지막 부분을 출력합니다.

## 요구 사항

- **root** 권한이 있는 Linux 서버.
- 사용 가능한 `/dev/net/tun` 장치(없다면 VPS 관리 콘솔에서 활성화하세요).
- 패키지와 easy-rsa를 내려받기 위한 인터넷 연결.
- `systemd`(서비스 및 방화벽 규칙 유닛에 사용).

## 빠른 시작

```bash
# 서버로 복사
scp openvpn-manager.sh user@server:~

# 실행
ssh user@server
sudo bash openvpn-manager.sh
```

> **참고:** Windows에서 스크립트를 편집했다면 먼저 줄바꿈 문자를 변환하세요.
> `dos2unix openvpn-manager.sh` (또는 `sed -i 's/\r$//' openvpn-manager.sh`)

**1**을 선택하면 설치가 시작되며 다음 항목을 묻습니다.

| 질문 | 기본값 | 설명 |
| --- | --- | --- |
| 공인 IP 또는 호스트명 | 자동 감지 | 로컬 인터페이스에서 가져오며, 사설 주소(NAT／CGNAT)인 경우 외부 조회로 대체합니다. |
| 네트워크 인터페이스 | 자동 감지 | 기본 경로에서 가져옵니다. |
| 포트 | `1194` | 1~65535 사이의 임의 포트. |
| 프로토콜 | `udp` | `udp` 또는 `tcp`. |
| DNS | Cloudflare | Cloudflare, Quad9, Google 또는 직접 입력. |

## 메뉴 설명

| # | 기능 | 설명 |
| --- | --- | --- |
| 1 | OpenVPN 서버 설치 | 패키지 설치, PKI 구축, 설정 작성, 포워딩 및 방화벽 규칙 활성화, 서비스 시작. |
| 2 | 사용자 추가 | 클라이언트 인증서를 발급하고 바로 사용 가능한 `.ovpn` 파일을 생성합니다. |
| 3 | 사용자 폐기 | 인증서를 폐기하고 CRL을 재생성한 뒤 서비스를 재시작하여 즉시 반영합니다. |
| 4 | 사용자 목록 | 유효한 클라이언트와 폐기된 클라이언트를 구분해 표시합니다. |
| 5 | `.ovpn` 재생성 | 기존 클라이언트의 설정 파일을 다시 만듭니다. |
| 6 | 전체 상태 보고서 | 클라이언트 인증서별 만료 표를 포함한 상세 버전. |
| 7 | 서비스 및 유지보수 | 하위 메뉴: 시작／중지／재시작, 설정 편집, 로그 보기, 실시간 연결, 인증서 보고서. |
| 8 | 제거 | 서버, PKI, 모든 인증서를 삭제합니다. |
| r | 새로 고침 | 최신 수치로 화면을 다시 그립니다. Enter만 눌러도 동일합니다. |
| 0 | 종료 | 프로그램을 종료합니다(`q`도 가능). |

### 메뉴 화면

실시간 상태가 메뉴 바로 위에 표시되므로 다른 곳으로 이동하지 않고도 수치를 확인할 수 있습니다.

```
============================================================================
                           OpenVPN Server Manager
============================================================================
 Host: vpn-prod-01                  OS: debian 12            2026-08-17 19:37:20
----------------------------------------------------------------------------
  Endpoint  vpn.example.com:1194/udp   Service   active (up 3d 0m)
  Interface eth0  (10.8.0.0/24)        Host up   11h 3m
  Load      0.40, 0.99, 1.15 (4c)      CPU       8.1%
  Memory    1.61 / 3.76 GiB (46.0%)    Disk /    12G/40G (33%)
  tun0      RX 1.20 GiB / TX 3.50 GiB  eth0      RX 88.00 GiB / TX 45.00 GiB
  CA cert   3600 days                  Srv cert  20 days
  Clients   2 active / 1 revoked       Online    6
----------------------------------------------------------------------------
 Connected
   user1            203.0.113.1:51820     10.8.0.1      1.0 MiB / 5.0 MiB
   user2            203.0.113.2:51820     10.8.0.2      1.0 MiB / 5.0 MiB
   ... and 4 more
----------------------------------------------------------------------------
  1) Install server      5) Regenerate .ovpn
  2) Add user            6) Full status report
  3) Revoke user         7) Service & maintenance >
  4) List users          8) Uninstall
  r) Refresh             0) Exit
----------------------------------------------------------------------------
```

인증서 잔여 일수는 긴급도에 따라 색상으로 구분됩니다(90일 이상 녹색, 90일 미만 노랑, 30일 미만 빨강). 따라서 서버 인증서 만료가 가까워지면 메뉴를 열 때마다 확인할 수 있습니다. 연결 목록은 최대 4행까지 표시되고 나머지는 "... and N more"로 요약되며, 전체 목록은 옵션 6에서 볼 수 있습니다.

설치 전에는 대시보드 대신 짧은 안내가 표시되어 새 호스트에서도 화면이 의미를 갖습니다.

### 전체 상태 보고서 (옵션 6)

| 구역 | 내용 |
| --- | --- |
| Server | 접속 주소, 네트워크 인터페이스, VPN 서브넷, OpenVPN 버전, 서비스 상태와 가동 시간 |
| System | 호스트 가동 시간, 로드 애버리지와 코어 수, CPU 사용률, 메모리, 스왑, `/` 디스크 사용량 |
| Traffic | `tun0`과 외부 인터페이스의 RX／TX 누적 바이트, 단위 자동 변환 |
| PKI | CA와 서버 인증서 잔여 일수(녹색 ≥ 90, 노랑 < 90, 빨강 < 30), 유효／폐기 클라이언트 수 |
| Connections | 이름, 접속 주소, VPN IP, 송수신 바이트, 연결 시작 시각 |

CPU 사용률은 일정 간격으로 샘플링해 계산합니다. `/proc/stat`을 한 번만 읽으면 부팅 이후 평균값만 얻을 수 있어 현재 부하를 반영하지 못하기 때문입니다.

### 서비스 및 유지보수 (옵션 7)

| # | 기능 | 설명 |
| --- | --- | --- |
| 1–3 | 시작／중지／재시작 | 결과 상태를 보고하며, 실패 시 journal 로그를 출력합니다. |
| 4 | 서버 설정 편집 | 먼저 백업한 뒤 `$EDITOR`(또는 nano／vim／vi)로 열고, 저장 후 재시작합니다. **서비스가 시작되지 않으면 백업 복원 여부를 묻습니다.** |
| 5 | 적용 중인 설정 보기 | 주석을 제거한 `server.conf`와 최근 백업 목록을 표시합니다. |
| 6 | 로그 보기 | 최근 100줄, 실시간 추적, 오류만, 원본 상태 파일, PKI 빌드 로그. |
| 7 | 실시간 연결 | 5초마다 자동 갱신되는 연결 표. Ctrl+C를 눌러도 스크립트가 종료되지 않고 메뉴로 돌아갑니다. |
| 8 | 인증서 만료 보고서 | 모든 인증서(CA, 서버, 각 클라이언트)의 잔여 일수와 CRL 다음 갱신일. |

OpenVPN에는 설정 파일을 오프라인으로 검증하는 기능이 없으므로, 옵션 4는 "재시작 후 결과 확인" 방식으로 검증합니다. 사전에 백업을 만드는 이유가 바로 이것입니다.

## 파일 위치

| 경로 | 용도 |
| --- | --- |
| `/etc/openvpn/server.conf` | 서버 설정 파일 |
| `/etc/openvpn/easy-rsa/` | easy-rsa 설치 경로 및 PKI |
| `/etc/openvpn/manager.params` | 저장된 설치 설정(주소, 포트, NIC, DNS) |
| `/etc/openvpn/client-template.txt` | 클라이언트 생성용 기본 템플릿 |
| `/etc/systemd/system/openvpn-iptables.service` | NAT 및 포워딩 규칙 |
| `/var/log/openvpn/status.log` | 클라이언트 연결 상태 |
| `/var/log/openvpn-manager-easyrsa.log` | PKI 구축 로그(문제 해결용) |
| `~/<이름>.ovpn` | 생성된 클라이언트 설정(권한 `600`) |

VPN 서브넷은 `10.8.0.0/24`입니다. 클라이언트 인증서 유효 기간은 1080일, CA는 3650일입니다.

## 클라이언트 연결

`.ovpn` 파일에는 개인 키가 들어 있으므로 안전한 경로로 전송하세요.

```bash
scp user@server:~/alice.ovpn .
```

그런 다음 가져오기를 수행합니다.

- **Windows／macOS／Android／iOS** — OpenVPN Connect(macOS에서는 Tunnelblick도 가능).
- **Linux** — `sudo openvpn --config alice.ovpn` 또는 NetworkManager로 가져오기.

## 보안 유의 사항

- `.ovpn` 파일에는 개인 키가 포함됩니다. `scp`／`sftp`를 사용하고, 이메일이나 메신저로 보내지 마세요.
- 옵션 **2**에서 클라이언트 키에 비밀번호를 설정할 수 있습니다. 접속할 때마다 암호를 입력해야 하지만, `.ovpn` 파일이 유출되어도 그것만으로는 접속할 수 없습니다.
- 옵션 **3**의 폐기는 `crl-verify`가 활성화되어 있고 서비스가 재시작되므로 즉시 적용됩니다. **`.ovpn` 파일을 삭제하는 것만으로는 접근 권한이 폐기되지 않습니다.**
- `/etc/openvpn/easy-rsa/pki/private/`를 오프라인으로 백업해 두세요. CA 키를 잃어버리면 모든 클라이언트 인증서를 다시 발급해야 합니다.

## 문제 해결

**서비스가 시작되지 않음**

```bash
systemctl status openvpn@server
journalctl -u openvpn@server -n 50
```

**PKI 생성 실패**

실패한 명령을 포함한 전체 로그는 `/var/log/openvpn-manager-easyrsa.log`에 있습니다. 수동으로 재현하려면:

```bash
cd /etc/openvpn/easy-rsa
./easyrsa --batch init-pki
EASYRSA_REQ_CN="OpenVPN-CA" ./easyrsa --batch build-ca nopass
```

**연결은 되지만 인터넷이 안 됨**

IP 포워딩 또는 NAT가 적용되지 않은 상태입니다. 다음을 확인하세요.

```bash
sysctl net.ipv4.ip_forward          # 1이어야 함
systemctl status openvpn-iptables   # active여야 함
iptables -t nat -L POSTROUTING -n   # 10.8.0.0/24에 대한 MASQUERADE가 보여야 함
```

**ufw**를 사용한다면 `/etc/default/ufw`에서 `DEFAULT_FORWARD_POLICY`를 `"ACCEPT"`로 설정한 뒤 `ufw reload`를 실행해야 합니다. 스크립트가 경고를 출력하지만 이 파일을 대신 수정하지는 않습니다.

**서버에 아예 접속되지 않음**

호스트뿐 아니라 클라우드 제공업체의 방화벽／보안 그룹에서도 해당 포트가 열려 있는지 확인하세요.

## 제거

옵션 **8**을 선택하고 확인을 위해 `REMOVE`를 입력합니다. 서버 설정, PKI, 모든 클라이언트 인증서가 삭제되며 `openvpn` 패키지도 선택적으로 제거할 수 있습니다. 이미 배포된 `.ovpn` 파일은 삭제되지 않지만 더 이상 동작하지 않습니다.

## 라이선스

MIT. 본 도구는 있는 그대로 제공되며 어떠한 보증도 하지 않습니다. 운영 환경에서 실행하기 전에 스크립트 내용을 검토하세요.
