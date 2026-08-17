# OpenVPN 伺服器管理工具

[English](README.md) · **繁體中文** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

單一檔案、選單式的 Bash 腳本，用於安裝 OpenVPN 伺服器並管理使用者。不需要記任何參數 —— 執行後選數字即可。

---

## 簡介

`openvpn-manager.sh` 涵蓋完整生命週期：安裝 OpenVPN、建立 PKI、設定 NAT 與防火牆規則、簽發用戶端憑證、撤銷憑證，以及完整移除。每位用戶端都會產生單一 `.ovpn` 檔案，憑證與金鑰皆已內嵌，不需另外複製其他檔案。

## 功能特色

- **選單操作** —— 不需參數，也不必手動編輯設定檔。
- **多發行版支援** —— Debian、Ubuntu、Raspbian、Linux Mint、Pop!\_OS、RHEL、CentOS、Rocky、AlmaLinux、Oracle Linux、Fedora、Arch、Manjaro、EndeavourOS。
- **現代加密** —— EC（`prime256v1`）PKI、SHA-512 摘要、`tls-crypt`、AES-256-GCM。
- **免等 DH** —— 採用 `dh none` 搭配 ECDHE，省去動輒數分鐘的 Diffie-Hellman 產生時間。
- **版本自適應** —— OpenVPN 2.5 以上寫入 `data-ciphers`，2.4 則使用 `ncp-ciphers`。
- **真正的撤銷** —— 一開始就啟用 `crl-verify`，被撤銷的用戶端無法重新連線。
- **單檔用戶端設定** —— `.ovpn` 已內嵌 `<ca>`、`<cert>`、`<key>` 與 `<tls-crypt>`。
- **防火牆整合** —— 以 systemd 單元管理 iptables 規則，並在 firewalld 或 ufw 啟用時一併設定。
- **易於排錯** —— 所有 PKI 指令皆有記錄；失敗時會顯示確切指令與日誌尾段。

## 系統需求

- 具備 **root** 權限的 Linux 伺服器。
- 可用的 `/dev/net/tun` 裝置（若無，請於 VPS 控制台啟用）。
- 可連外網路，用於下載套件與 easy-rsa。
- `systemd`（用於服務與防火牆規則單元）。

## 快速開始

```bash
# 複製到伺服器
scp openvpn-manager.sh user@server:~

# 執行
ssh user@server
sudo bash openvpn-manager.sh
```

> **注意：** 若曾在 Windows 上編輯過此腳本，請先轉換換行字元：
> `dos2unix openvpn-manager.sh`（或 `sed -i 's/\r$//' openvpn-manager.sh`）。

選擇 **1** 進行安裝，過程中會詢問：

| 提問 | 預設值 | 說明 |
| --- | --- | --- |
| 對外 IP 或主機名稱 | 自動偵測 | 先讀取本機介面位址；若為私有位址（NAT／CGNAT）則改用外部查詢。 |
| 網路介面 | 自動偵測 | 取自預設路由。 |
| 通訊埠 | `1194` | 1 至 65535 之間任一埠號。 |
| 通訊協定 | `udp` | `udp` 或 `tcp`。 |
| DNS | Cloudflare | Cloudflare、Quad9、Google 或自訂。 |

## 選單說明

| # | 功能 | 說明 |
| --- | --- | --- |
| 1 | 安裝 OpenVPN 伺服器 | 安裝套件、建立 PKI、寫入設定、啟用轉發與防火牆規則、啟動服務。 |
| 2 | 新增使用者 | 簽發用戶端憑證並產生可直接使用的 `.ovpn` 檔案。 |
| 3 | 撤銷使用者 | 撤銷憑證、重新產生 CRL 並重啟服務，立即生效。 |
| 4 | 列出使用者 | 顯示有效用戶端，並另外列出已撤銷者。 |
| 5 | 重新產生 `.ovpn` | 為既有用戶端重建設定檔。 |
| 6 | 完整狀態報表 | 長版狀態，含每一張用戶端憑證的到期表。 |
| 7 | 服務與維護 | 子選單：啟動／停止／重啟、編輯設定、檢視日誌、即時連線、憑證報表。 |
| 8 | 解除安裝 | 移除伺服器、PKI 與所有憑證。 |
| r | 重新整理 | 以最新數據重繪畫面。直接按 Enter 亦同。 |
| 0 | 離開 | 結束程式（按 `q` 亦可）。 |

### 主選單畫面

即時狀態直接顯示在選單上方，不必切換到其他頁面就能看到所有數據：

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

憑證剩餘天數會依緊急程度上色——90 天以上綠色、低於 90 天黃色、低於 30 天紅色——因此伺服器憑證快到期時，每次開啟選單都會看到警示。連線清單最多顯示 4 筆，其餘以「... and N more」帶過；完整清單請看選項 6。

尚未安裝時，儀表板會替換為簡短提示，讓全新主機上的畫面依然清楚。

### 完整狀態報表（選項 6）

| 區塊 | 內容 |
| --- | --- |
| Server | 連線位址、網路介面、VPN 網段、OpenVPN 版本、服務狀態與已運行時間 |
| System | 主機開機時間、平均負載與核心數、CPU 使用率、記憶體、Swap、根目錄磁碟用量 |
| Traffic | `tun0` 與對外介面的 RX／TX 累計流量，自動換算單位 |
| PKI | CA 與伺服器憑證剩餘天數（綠 ≥ 90、黃 < 90、紅 < 30），以及有效／已撤銷用戶端數量 |
| Connections | 名稱、來源位址、VPN IP、收送位元組、連線起始時間 |

CPU 使用率採「間隔取樣」計算，而非單次讀取——單次讀取 `/proc/stat` 只能得到開機至今的平均值，無法反映當下負載。

### 服務與維護（選項 7）

| # | 功能 | 說明 |
| --- | --- | --- |
| 1–3 | 啟動／停止／重啟 | 回報結果狀態；失敗時自動輸出 journal 日誌。 |
| 4 | 編輯伺服器設定 | 先備份，開啟 `$EDITOR`（或 nano／vim／vi），存檔後重啟。**若服務啟動失敗，會詢問是否還原備份。** |
| 5 | 檢視生效設定 | 顯示去除註解後的 `server.conf`，並列出近期備份。 |
| 6 | 檢視日誌 | 最後 100 行、即時追蹤、僅錯誤、原始狀態檔，或 PKI 建置日誌。 |
| 7 | 即時連線 | 每 5 秒自動更新的連線表。按 Ctrl+C 只會回到選單，不會中止整支腳本。 |
| 8 | 憑證到期報表 | 列出所有憑證（CA、伺服器、每位用戶端）的剩餘天數與 CRL 下次更新時間。 |

OpenVPN 沒有離線設定檢查工具，因此選項 4 是以「重啟後檢查結果」來驗證——這也正是它必須先備份的原因。

## 檔案位置

| 路徑 | 用途 |
| --- | --- |
| `/etc/openvpn/server.conf` | 伺服器設定檔 |
| `/etc/openvpn/easy-rsa/` | easy-rsa 安裝目錄與 PKI |
| `/etc/openvpn/manager.params` | 已儲存的安裝參數（位址、埠號、介面、DNS） |
| `/etc/openvpn/client-template.txt` | 產生用戶端設定的基礎範本 |
| `/etc/systemd/system/openvpn-iptables.service` | NAT 與轉發規則 |
| `/var/log/openvpn/status.log` | 用戶端連線狀態 |
| `/var/log/openvpn-manager-easyrsa.log` | PKI 建置日誌（排錯用） |
| `~/<名稱>.ovpn` | 產生的用戶端設定（權限 `600`） |

VPN 網段為 `10.8.0.0/24`。用戶端憑證有效期 1080 天，CA 有效期 3650 天。

## 用戶端連線

請透過安全管道傳輸 `.ovpn` 檔案 —— 其中包含用戶端私鑰。

```bash
scp user@server:~/alice.ovpn .
```

接著匯入：

- **Windows／macOS／Android／iOS** —— OpenVPN Connect，macOS 亦可使用 Tunnelblick。
- **Linux** —— `sudo openvpn --config alice.ovpn`，或匯入 NetworkManager。

## 安全性須知

- `.ovpn` 檔案內含私鑰。請使用 `scp`／`sftp` 傳送，切勿以電子郵件或通訊軟體傳遞。
- 選項 **2** 可為用戶端金鑰設定密碼。每次連線都需輸入密語，但即使 `.ovpn` 檔案外洩，單憑該檔案也無法連線。
- 選項 **3** 的撤銷立即生效，因為 `crl-verify` 已啟用且服務會重新啟動。**僅刪除 `.ovpn` 檔案並不等於撤銷權限。**
- 請離線備份 `/etc/openvpn/easy-rsa/pki/private/`。遺失 CA 金鑰將必須重新簽發所有用戶端憑證。

## 疑難排解

**服務無法啟動**

```bash
systemctl status openvpn@server
journalctl -u openvpn@server -n 50
```

**PKI 建立失敗**

完整日誌（含失敗的確切指令）位於 `/var/log/openvpn-manager-easyrsa.log`。手動重現方式：

```bash
cd /etc/openvpn/easy-rsa
./easyrsa --batch init-pki
EASYRSA_REQ_CN="OpenVPN-CA" ./easyrsa --batch build-ca nopass
```

**已連線但無法上網**

表示 IP 轉發或 NAT 未生效。請檢查：

```bash
sysctl net.ipv4.ip_forward          # 應為 1
systemctl status openvpn-iptables   # 應為 active
iptables -t nat -L POSTROUTING -n   # 應可見 10.8.0.0/24 的 MASQUERADE
```

若使用 **ufw**，還必須在 `/etc/default/ufw` 中設定 `DEFAULT_FORWARD_POLICY="ACCEPT"`，然後執行 `ufw reload`。腳本會提出警告，但不會代為修改該檔案。

**完全無法連上伺服器**

請確認雲端服務商的防火牆／安全群組與主機端皆已開放該通訊埠。

## 解除安裝

選擇選項 **8**，並輸入 `REMOVE` 確認。此操作會刪除伺服器設定、PKI 與所有用戶端憑證，並可選擇一併移除 `openvpn` 套件。已發送出去的 `.ovpn` 檔案不會被刪除，但將無法再使用。

## 授權

MIT。本工具依現狀提供，不附任何擔保。在正式環境執行前請先檢閱腳本內容。
