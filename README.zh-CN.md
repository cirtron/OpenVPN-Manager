# OpenVPN 服务器管理工具

[English](README.md) · [繁體中文](README.zh-TW.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md)

单文件、菜单式的 Bash 脚本，用于安装 OpenVPN 服务器并管理用户。无需记忆任何参数 —— 运行后选择数字即可。

---

## 简介

`openvpn-manager.sh` 覆盖完整生命周期：安装 OpenVPN、构建 PKI、配置 NAT 与防火墙规则、签发客户端证书、吊销证书，以及彻底卸载。每个客户端都会生成单一 `.ovpn` 文件，证书与密钥均已内嵌，无需再复制其他文件。

## 功能特性

- **菜单操作** —— 无需参数，也不必手动编辑配置文件。
- **多发行版支持** —— Debian、Ubuntu、Raspbian、Linux Mint、Pop!\_OS、RHEL、CentOS、Rocky、AlmaLinux、Oracle Linux、Fedora、Arch、Manjaro、EndeavourOS。
- **现代加密** —— EC（`prime256v1`）PKI、SHA-512 摘要、`tls-crypt`、AES-256-GCM。
- **免等 DH** —— 采用 `dh none` 配合 ECDHE，省去动辄数分钟的 Diffie-Hellman 生成过程。
- **版本自适应** —— OpenVPN 2.5 及以上写入 `data-ciphers`，2.4 则使用 `ncp-ciphers`。
- **真正的吊销** —— 从一开始就启用 `crl-verify`，被吊销的客户端无法重新连接。
- **单文件客户端配置** —— `.ovpn` 已内嵌 `<ca>`、`<cert>`、`<key>` 与 `<tls-crypt>`。
- **防火墙集成** —— 以 systemd 单元管理 iptables 规则，并在 firewalld 或 ufw 启用时一并配置。
- **易于排错** —— 所有 PKI 命令均有日志；失败时会显示确切命令与日志末尾内容。

## 系统要求

- 具备 **root** 权限的 Linux 服务器。
- 可用的 `/dev/net/tun` 设备（若缺失，请在 VPS 控制台启用）。
- 可访问外网，用于下载软件包与 easy-rsa。
- `systemd`（用于服务与防火墙规则单元）。

## 快速开始

```bash
# 复制到服务器
scp openvpn-manager.sh user@server:~

# 运行
ssh user@server
sudo bash openvpn-manager.sh
```

> **注意：** 若曾在 Windows 上编辑过此脚本，请先转换换行符：
> `dos2unix openvpn-manager.sh`（或 `sed -i 's/\r$//' openvpn-manager.sh`）。

选择 **1** 进行安装，过程中会询问：

| 提问 | 默认值 | 说明 |
| --- | --- | --- |
| 公网 IP 或主机名 | 自动检测 | 先读取本机接口地址；若为私有地址（NAT／CGNAT）则改用外部查询。 |
| 网络接口 | 自动检测 | 取自默认路由。 |
| 端口 | `1194` | 1 至 65535 之间的任意端口。 |
| 协议 | `udp` | `udp` 或 `tcp`。 |
| DNS | Cloudflare | Cloudflare、Quad9、Google 或自定义。 |

## 菜单说明

| # | 功能 | 说明 |
| --- | --- | --- |
| 1 | 安装 OpenVPN 服务器 | 安装软件包、构建 PKI、写入配置、启用转发与防火墙规则、启动服务。 |
| 2 | 添加用户 | 签发客户端证书并生成可直接使用的 `.ovpn` 文件。 |
| 3 | 吊销用户 | 吊销证书、重新生成 CRL 并重启服务，立即生效。 |
| 4 | 列出用户 | 显示有效客户端，并单独列出已吊销的客户端。 |
| 5 | 重新生成 `.ovpn` | 为已有客户端重建配置文件。 |
| 6 | 完整状态报表 | 长版状态，含每一张客户端证书的到期表。 |
| 7 | 服务与维护 | 子菜单：启动／停止／重启、编辑配置、查看日志、实时连接、证书报表。 |
| 8 | 卸载 | 移除服务器、PKI 与所有证书。 |
| r | 刷新 | 以最新数据重绘画面。直接按 Enter 亦同。 |
| 0 | 退出 | 结束程序（按 `q` 亦可）。 |

### 主菜单画面

实时状态直接显示在菜单上方，无需切换到其他页面即可看到全部数据：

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

证书剩余天数会按紧急程度着色——90 天以上绿色、低于 90 天黄色、低于 30 天红色——因此服务器证书临近到期时，每次打开菜单都会看到警示。连接列表最多显示 4 条，其余以「... and N more」概括；完整列表请看选项 6。

尚未安装时，仪表板会替换为简短提示，让全新主机上的画面依然清晰。

### 完整状态报表（选项 6）

| 区块 | 内容 |
| --- | --- |
| Server | 连接地址、网络接口、VPN 网段、OpenVPN 版本、服务状态与已运行时长 |
| System | 主机开机时长、平均负载与核心数、CPU 使用率、内存、Swap、根目录磁盘用量 |
| Traffic | `tun0` 与外网接口的 RX／TX 累计流量，自动换算单位 |
| PKI | CA 与服务器证书剩余天数（绿 ≥ 90、黄 < 90、红 < 30），以及有效／已吊销客户端数量 |
| Connections | 名称、来源地址、VPN IP、收发字节、连接起始时间 |

CPU 使用率采用「间隔采样」计算，而非单次读取——单次读取 `/proc/stat` 只能得到开机至今的平均值，无法反映当前负载。

### 服务与维护（选项 7）

| # | 功能 | 说明 |
| --- | --- | --- |
| 1–3 | 启动／停止／重启 | 报告结果状态；失败时自动输出 journal 日志。 |
| 4 | 编辑服务器配置 | 先备份，打开 `$EDITOR`（或 nano／vim／vi），保存后重启。**若服务启动失败，会询问是否还原备份。** |
| 5 | 查看生效配置 | 显示去除注释后的 `server.conf`，并列出近期备份。 |
| 6 | 查看日志 | 最后 100 行、实时跟踪、仅错误、原始状态文件，或 PKI 构建日志。 |
| 7 | 实时连接 | 每 5 秒自动刷新的连接表。按 Ctrl+C 只会返回菜单，不会终止整个脚本。 |
| 8 | 证书到期报表 | 列出所有证书（CA、服务器、每个客户端）的剩余天数与 CRL 下次更新时间。 |

OpenVPN 没有离线配置检查工具，因此选项 4 通过「重启后检查结果」来验证——这也正是它必须先备份的原因。

## 文件位置

| 路径 | 用途 |
| --- | --- |
| `/etc/openvpn/server.conf` | 服务器配置文件 |
| `/etc/openvpn/easy-rsa/` | easy-rsa 安装目录与 PKI |
| `/etc/openvpn/manager.params` | 已保存的安装参数（地址、端口、网卡、DNS） |
| `/etc/openvpn/client-template.txt` | 生成客户端配置的基础模板 |
| `/etc/systemd/system/openvpn-iptables.service` | NAT 与转发规则 |
| `/var/log/openvpn/status.log` | 客户端连接状态 |
| `/var/log/openvpn-manager-easyrsa.log` | PKI 构建日志（排错用） |
| `~/<名称>.ovpn` | 生成的客户端配置（权限 `600`） |

VPN 网段为 `10.8.0.0/24`。客户端证书有效期 1080 天，CA 有效期 3650 天。

## 客户端连接

请通过安全通道传输 `.ovpn` 文件 —— 其中包含客户端私钥。

```bash
scp user@server:~/alice.ovpn .
```

然后导入：

- **Windows／macOS／Android／iOS** —— OpenVPN Connect，macOS 亦可使用 Tunnelblick。
- **Linux** —— `sudo openvpn --config alice.ovpn`，或导入 NetworkManager。

## 安全提示

- `.ovpn` 文件内含私钥。请使用 `scp`／`sftp` 传输，切勿通过邮件或聊天工具发送。
- 选项 **2** 可为客户端密钥设置密码。每次连接都需输入口令，但即使 `.ovpn` 文件泄露，仅凭该文件也无法连接。
- 选项 **3** 的吊销立即生效，因为 `crl-verify` 已启用且服务会重启。**仅删除 `.ovpn` 文件并不等于吊销权限。**
- 请离线备份 `/etc/openvpn/easy-rsa/pki/private/`。丢失 CA 密钥意味着必须重新签发所有客户端证书。

## 故障排查

**服务无法启动**

```bash
systemctl status openvpn@server
journalctl -u openvpn@server -n 50
```

**PKI 构建失败**

完整日志（含失败的确切命令）位于 `/var/log/openvpn-manager-easyrsa.log`。手动复现方式：

```bash
cd /etc/openvpn/easy-rsa
./easyrsa --batch init-pki
EASYRSA_REQ_CN="OpenVPN-CA" ./easyrsa --batch build-ca nopass
```

**已连接但无法上网**

说明 IP 转发或 NAT 未生效。请检查：

```bash
sysctl net.ipv4.ip_forward          # 应为 1
systemctl status openvpn-iptables   # 应为 active
iptables -t nat -L POSTROUTING -n   # 应可见 10.8.0.0/24 的 MASQUERADE
```

若使用 **ufw**，还必须在 `/etc/default/ufw` 中设置 `DEFAULT_FORWARD_POLICY="ACCEPT"`，然后执行 `ufw reload`。脚本会给出警告，但不会代为修改该文件。

**完全无法连接服务器**

请确认云服务商的防火墙／安全组与主机端均已放行该端口。

## 卸载

选择选项 **8**，并输入 `REMOVE` 确认。此操作会删除服务器配置、PKI 与所有客户端证书，并可选择一并移除 `openvpn` 软件包。已分发出去的 `.ovpn` 文件不会被删除，但将无法再使用。

## 许可证

MIT。本工具按现状提供，不附带任何担保。在生产环境运行前请先审阅脚本内容。
