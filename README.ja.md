# OpenVPN サーバー管理ツール

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md)

OpenVPN サーバーのインストールとユーザー管理を行う、単一ファイルのメニュー式 Bash スクリプトです。引数を覚える必要はありません。実行して番号を選ぶだけです。

---

## 概要

`openvpn-manager.sh` はライフサイクル全体をカバーします。OpenVPN のインストール、PKI の構築、NAT とファイアウォール規則の設定、クライアント証明書の発行と失効、そして完全なアンインストールまで対応します。各クライアントには証明書と鍵を埋め込んだ単一の `.ovpn` ファイルが生成されるため、他にコピーするファイルはありません。

## 主な機能

- **メニュー操作** — 引数不要、設定ファイルの手動編集も不要。
- **マルチディストリビューション対応** — Debian、Ubuntu、Raspbian、Linux Mint、Pop!\_OS、RHEL、CentOS、Rocky、AlmaLinux、Oracle Linux、Fedora、Arch、Manjaro、EndeavourOS。
- **最新の暗号方式** — EC（`prime256v1`）PKI、SHA-512 ダイジェスト、`tls-crypt`、AES-256-GCM。
- **DH 生成の待ち時間なし** — `dh none` と ECDHE を使用するため、数分かかる Diffie-Hellman 生成が不要です。
- **バージョン自動判別** — OpenVPN 2.5 以降では `data-ciphers`、2.4 では `ncp-ciphers` を出力します。
- **確実な失効処理** — 最初から `crl-verify` を有効にしているため、失効したクライアントは再接続できません。
- **単一ファイルのクライアント設定** — `<ca>`、`<cert>`、`<key>`、`<tls-crypt>` を埋め込んだ `.ovpn`。
- **ファイアウォール連携** — iptables 規則を systemd ユニットで管理し、firewalld や ufw が有効な場合はそちらも設定します。
- **障害解析が容易** — すべての PKI コマンドを記録し、失敗時には該当コマンドとログ末尾を表示します。

## 動作要件

- **root** 権限のある Linux サーバー。
- 利用可能な `/dev/net/tun` デバイス（無い場合は VPS の管理画面で有効化してください）。
- パッケージと easy-rsa を取得するためのインターネット接続。
- `systemd`（サービスおよびファイアウォール規則ユニットに使用）。

## クイックスタート

```bash
# サーバーへコピー
scp openvpn-manager.sh user@server:~

# 実行
ssh user@server
sudo bash openvpn-manager.sh
```

> **注意:** Windows 上でスクリプトを編集した場合は、先に改行コードを変換してください。
> `dos2unix openvpn-manager.sh`（または `sed -i 's/\r$//' openvpn-manager.sh`）

**1** を選ぶとインストールが始まり、次の項目を尋ねられます。

| 質問 | 既定値 | 補足 |
| --- | --- | --- |
| 公開 IP またはホスト名 | 自動検出 | ローカルインターフェースから取得し、プライベートアドレス（NAT／CGNAT）の場合は外部サービスで確認します。 |
| ネットワークインターフェース | 自動検出 | デフォルトルートから取得します。 |
| ポート | `1194` | 1〜65535 の任意のポート。 |
| プロトコル | `udp` | `udp` または `tcp`。 |
| DNS | Cloudflare | Cloudflare、Quad9、Google、またはカスタム。 |

## メニュー一覧

| # | 機能 | 説明 |
| --- | --- | --- |
| 1 | OpenVPN サーバーのインストール | パッケージ導入、PKI 構築、設定書き込み、転送とファイアウォール規則の有効化、サービス起動。 |
| 2 | ユーザーの追加 | クライアント証明書を発行し、すぐ使える `.ovpn` を生成します。 |
| 3 | ユーザーの失効 | 証明書を失効させ、CRL を再生成し、サービスを再起動して即座に反映します。 |
| 4 | ユーザー一覧 | 有効なクライアントと、失効済みのクライアントを別々に表示します。 |
| 5 | `.ovpn` の再生成 | 既存クライアントの設定ファイルを作り直します。 |
| 6 | サーバー状態 | サービスの状態、接続先、現在接続中のクライアントを表示します。 |
| 7 | サービスの再起動 | `systemctl restart openvpn@server`。 |
| 8 | アンインストール | サーバー、PKI、すべての証明書を削除します。 |
| 0 | 終了 | プログラムを終了します。 |

## ファイルの配置

| パス | 用途 |
| --- | --- |
| `/etc/openvpn/server.conf` | サーバー設定ファイル |
| `/etc/openvpn/easy-rsa/` | easy-rsa 本体と PKI |
| `/etc/openvpn/manager.params` | 保存されたインストール設定（接続先、ポート、NIC、DNS） |
| `/etc/openvpn/client-template.txt` | クライアント生成用のテンプレート |
| `/etc/systemd/system/openvpn-iptables.service` | NAT および転送規則 |
| `/var/log/openvpn/status.log` | クライアント接続状況 |
| `/var/log/openvpn-manager-easyrsa.log` | PKI 構築ログ（障害解析用） |
| `~/<名前>.ovpn` | 生成されたクライアント設定（パーミッション `600`） |

VPN のサブネットは `10.8.0.0/24` です。クライアント証明書の有効期間は 1080 日、CA は 3650 日です。

## クライアントの接続

`.ovpn` ファイルには秘密鍵が含まれるため、安全な経路で転送してください。

```bash
scp user@server:~/alice.ovpn .
```

その後インポートします。

- **Windows／macOS／Android／iOS** — OpenVPN Connect（macOS では Tunnelblick も可）。
- **Linux** — `sudo openvpn --config alice.ovpn`、または NetworkManager にインポート。

## セキュリティ上の注意

- `.ovpn` には秘密鍵が含まれます。`scp`／`sftp` を使い、メールやチャットで送らないでください。
- オプション **2** ではクライアント鍵にパスワードを設定できます。接続のたびにパスフレーズの入力が必要になりますが、`.ovpn` ファイルが流出しても、それだけでは接続できません。
- オプション **3** の失効は、`crl-verify` が有効でサービスが再起動されるため即座に反映されます。**`.ovpn` ファイルを削除しただけでは失効になりません。**
- `/etc/openvpn/easy-rsa/pki/private/` はオフラインでバックアップしてください。CA 鍵を失うと、すべてのクライアント証明書を再発行することになります。

## トラブルシューティング

**サービスが起動しない**

```bash
systemctl status openvpn@server
journalctl -u openvpn@server -n 50
```

**PKI の構築に失敗する**

失敗したコマンドを含む完全なログは `/var/log/openvpn-manager-easyrsa.log` にあります。手動での再現手順:

```bash
cd /etc/openvpn/easy-rsa
./easyrsa --batch init-pki
EASYRSA_REQ_CN="OpenVPN-CA" ./easyrsa --batch build-ca nopass
```

**接続できるがインターネットに出られない**

IP 転送または NAT が適用されていません。次を確認してください。

```bash
sysctl net.ipv4.ip_forward          # 1 であること
systemctl status openvpn-iptables   # active であること
iptables -t nat -L POSTROUTING -n   # 10.8.0.0/24 の MASQUERADE があること
```

**ufw** を使用している場合は、`/etc/default/ufw` の `DEFAULT_FORWARD_POLICY` を `"ACCEPT"` に設定し、`ufw reload` を実行する必要があります。スクリプトは警告を出しますが、このファイルは変更しません。

**サーバーにまったく接続できない**

ホスト側だけでなく、クラウド事業者のファイアウォール／セキュリティグループでも該当ポートが開いているか確認してください。

## アンインストール

オプション **8** を選び、確認のために `REMOVE` と入力します。サーバー設定、PKI、すべてのクライアント証明書が削除され、`openvpn` パッケージも任意で削除できます。すでに配布済みの `.ovpn` ファイルは削除されませんが、以後は使用できなくなります。

## ライセンス

MIT。本ツールは現状のまま提供され、いかなる保証もありません。本番環境で実行する前に、スクリプトの内容を確認してください。
