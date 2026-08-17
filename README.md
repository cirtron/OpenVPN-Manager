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
| 6 | Server status | Service state, endpoint, and currently connected clients. |
| 7 | Restart the service | `systemctl restart openvpn@server`. |
| 8 | Uninstall | Removes the server, PKI, and all certificates. |
| 0 | Exit | Quit. |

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
