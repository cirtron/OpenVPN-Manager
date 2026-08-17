# OpenVPN Server Manager

**English** · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

A single-file, menu-driven Bash script that installs an OpenVPN server and manages its users. No arguments to memorise — run it and pick a number.

---

## Overview

`openvpn-manager.sh` handles the whole lifecycle: installing OpenVPN, building the PKI, configuring NAT and firewall rules, issuing client certificates, revoking them, and uninstalling everything again. Each client is delivered as a single `.ovpn` file with the certificates and keys inlined, so there is nothing else to copy.

## Features

- **Menu driven** — no flags, no config files to hand-edit.
- **Multi-distro** — Debian, Ubuntu, Raspbian, Linux Mint, Pop!\_OS, RHEL, CentOS, Rocky, AlmaLinux, Oracle Linux, Fedora, Arch, Manjaro, EndeavourOS.
- **Modern crypto** — EC (`prime256v1`) PKI, SHA-512 digests, `tls-crypt`, AES-256-GCM.
- **No DH wait** — uses `dh none` with ECDHE, so there is no multi-minute Diffie-Hellman generation step.
- **Version-aware config** — emits `data-ciphers` on OpenVPN 2.5+ and `ncp-ciphers` on 2.4.
- **Real revocation** — `crl-verify` is enabled from the start, so a revoked client cannot reconnect.
- **Single-file clients** — `.ovpn` files with `<ca>`, `<cert>`, `<key>` and `<tls-crypt>` inlined.
- **Firewall aware** — installs a systemd unit for the iptables rules, and also configures firewalld or ufw when either is active.
- **Diagnosable** — every PKI command is logged; failures print the exact command and log tail.

## Requirements

- A Linux server with **root** access.
- A working `/dev/net/tun` device (enable it in your VPS control panel if missing).
- Outbound internet access, to fetch packages and easy-rsa.
- `systemd` (used for the service and the firewall rules unit).

## Quick Start

```bash
# Copy to the server
scp openvpn-manager.sh user@server:~

# Run it
ssh user@server
sudo bash openvpn-manager.sh
```

> **Note:** If you edited the script on Windows, convert the line endings first:
> `dos2unix openvpn-manager.sh` (or `sed -i 's/\r$//' openvpn-manager.sh`).

Choose **1** to install. You will be asked for:

| Prompt | Default | Notes |
| --- | --- | --- |
| Public IP or hostname | auto-detected | Detected via the local interface, falling back to an external lookup if the address is private (NAT/CGNAT). |
| Network interface | auto-detected | Taken from the default route. |
| Port | `1194` | Any port from 1 to 65535. |
| Protocol | `udp` | `udp` or `tcp`. |
| DNS | Cloudflare | Cloudflare, Quad9, Google, or custom. |

## Menu Reference

| # | Action | Description |
| --- | --- | --- |
| 1 | Install OpenVPN server | Installs packages, builds the PKI, writes the config, enables forwarding and firewall rules, starts the service. |
| 2 | Add a user | Issues a client certificate and writes a ready-to-use `.ovpn` file. |
| 3 | Revoke a user | Revokes the certificate, regenerates the CRL, and restarts the service so it takes effect immediately. |
| 4 | List users | Shows active clients and, separately, revoked ones. |
| 5 | Regenerate a `.ovpn` | Rebuilds the config file for an existing client. |
| 6 | Full status report | The long-form status, including a per-client certificate table. |
| 7 | Service & maintenance | Submenu: start/stop/restart, edit config, logs, live connections, cert report. |
| 8 | Uninstall | Removes the server, PKI, and all certificates. |
| r | Refresh | Redraw the screen with current figures. Pressing Enter alone does the same. |
| 0 | Exit | Quit (`q` also works). |

### The menu screen

The live status is rendered directly above the menu, so the figures are in
front of you without navigating anywhere:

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

Certificate day counts are colour-coded — green at 90 days or more, yellow
below 90, red below 30 — so an expiring server certificate is visible every
time you open the menu. The client list is capped at four rows with an
"... and N more" summary; option 6 shows the complete list.

Before installation the dashboard is replaced by a short notice, so the
screen stays useful on a fresh host.

### Full status report (option 6)

| Section | Shows |
| --- | --- |
| Server | Endpoint, interface, VPN subnet, OpenVPN version, service state and how long it has been up |
| System | Host uptime, load average with core count, sampled CPU usage, memory, swap, disk usage of `/` |
| Traffic | RX/TX byte counters for `tun0` and the public interface, human-readable |
| PKI | Days remaining on the CA and server certificates (green ≥ 90, yellow < 90, red < 30), plus active and revoked client counts |
| Connections | Common name, real address, VPN IP, bytes received/sent, connected since |

CPU is sampled over a short interval rather than read once, because a single
`/proc/stat` read only yields the average since boot.

### Service & maintenance (option 7)

| # | Action | Notes |
| --- | --- | --- |
| 1–3 | Start / stop / restart | Reports the resulting state; dumps the journal on failure. |
| 4 | Edit server config | Backs up first, opens `$EDITOR` (or nano/vim/vi), then restarts. **If the server fails to start, it offers to roll back to the backup.** |
| 5 | Show effective config | `server.conf` with comments stripped, plus recent backups. |
| 6 | View logs | Last 100 lines, live follow, errors only, raw status file, or the PKI build log. |
| 7 | Live connections | Auto-refreshing table every 5s. Ctrl+C returns to the menu instead of killing the script. |
| 8 | Certificate expiry report | Every certificate — CA, server, each client — with days remaining and CRL next-update. |

There is no offline validator for an OpenVPN config, so option 4 verifies by
restarting and checking the result. That is why it takes a backup first.

## File Locations

| Path | Purpose |
| --- | --- |
| `/etc/openvpn/server.conf` | Server configuration |
| `/etc/openvpn/easy-rsa/` | easy-rsa installation and PKI |
| `/etc/openvpn/manager.params` | Saved install settings (endpoint, port, NIC, DNS) |
| `/etc/openvpn/client-template.txt` | Base template for generated clients |
| `/etc/systemd/system/openvpn-iptables.service` | NAT and forwarding rules |
| `/var/log/openvpn/status.log` | Connected-client status |
| `/var/log/openvpn-manager-easyrsa.log` | PKI build log (for troubleshooting) |
| `~/<name>.ovpn` | Generated client configs (mode `600`) |

The VPN subnet is `10.8.0.0/24`. Certificates last 1080 days; the CA lasts 3650 days.

## Connecting a Client

Transfer the `.ovpn` file over a secure channel — it contains the client's private key.

```bash
scp user@server:~/alice.ovpn .
```

Then import it:

- **Windows / macOS / Android / iOS** — OpenVPN Connect, or Tunnelblick on macOS.
- **Linux** — `sudo openvpn --config alice.ovpn`, or import it into NetworkManager.

## Security Notes

- `.ovpn` files contain private keys. Use `scp`/`sftp`; never email them or put them in chat.
- Option **2** can password-protect the client key. This adds a passphrase prompt on every connection, but means a stolen `.ovpn` file alone is not enough to connect.
- Revocation (option **3**) is effective immediately because `crl-verify` is active and the service is restarted. Deleting an `.ovpn` file alone does **not** revoke access.
- Keep `/etc/openvpn/easy-rsa/pki/private/` backed up and offline. Losing the CA key means reissuing every client.

## Troubleshooting

**The service will not start**

```bash
systemctl status openvpn@server
journalctl -u openvpn@server -n 50
```

**PKI generation failed**

The full log, including the exact failing command, is at `/var/log/openvpn-manager-easyrsa.log`. To reproduce by hand:

```bash
cd /etc/openvpn/easy-rsa
./easyrsa --batch init-pki
EASYRSA_REQ_CN="OpenVPN-CA" ./easyrsa --batch build-ca nopass
```

**Connected, but no internet access**

IP forwarding or NAT is not applied. Check:

```bash
sysctl net.ipv4.ip_forward          # should be 1
systemctl status openvpn-iptables   # should be active
iptables -t nat -L POSTROUTING -n   # should show MASQUERADE for 10.8.0.0/24
```

If you use **ufw**, you must also set `DEFAULT_FORWARD_POLICY="ACCEPT"` in `/etc/default/ufw`, then run `ufw reload`. The script warns about this but does not change the file for you.

**Cannot reach the server at all**

Confirm the port is open at your cloud provider's firewall / security group as well as on the host.

## Uninstalling

Choose option **8** and type `REMOVE` to confirm. This deletes the server config, the PKI, and every client certificate. It optionally removes the `openvpn` package too. Already-distributed `.ovpn` files in home directories are left untouched — but they will no longer work.

## License

MIT. Provided as-is, without warranty. Review the script before running it on a production system.
