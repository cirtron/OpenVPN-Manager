#!/usr/bin/env bash
#
# openvpn-manager.sh — menu-driven OpenVPN server installer and user manager.
#
# Supports: Debian/Ubuntu, RHEL/CentOS/Rocky/AlmaLinux, Fedora, Arch.
# Must be run as root.
#

umask 077

OPENVPN_DIR="/etc/openvpn"
SERVER_CONF="${OPENVPN_DIR}/server.conf"
EASYRSA_DIR="${OPENVPN_DIR}/easy-rsa"
PKI_DIR="${EASYRSA_DIR}/pki"
CLIENT_TEMPLATE="${OPENVPN_DIR}/client-template.txt"
PARAMS_FILE="${OPENVPN_DIR}/manager.params"
IPT_SERVICE="/etc/systemd/system/openvpn-iptables.service"
EASYRSA_VERSION="3.1.7"
EASYRSA_LOG="/var/log/openvpn-manager-easyrsa.log"
STATUS_FILE="/var/log/openvpn/status.log"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[0;33m'; BOLD=$'\033[1m'; NC=$'\033[0m'

msg()  { printf '%s\n' "$*"; }
info() { printf '%s[*]%s %s\n' "$GREEN" "$NC" "$*"; }
warn() { printf '%s[!]%s %s\n' "$YELLOW" "$NC" "$*"; }
err()  { printf '%s[x]%s %s\n' "$RED" "$NC" "$*" >&2; }
die()  { err "$*"; exit 1; }

pause() { printf '\n'; read -r -p "Press Enter to continue... " _; }

# ---------------------------------------------------------------------------
# Environment checks
# ---------------------------------------------------------------------------

check_root() {
	if [[ "$EUID" -ne 0 ]]; then
		die "This script must be run as root (try: sudo bash $0)"
	fi
}

check_tun() {
	if [[ ! -e /dev/net/tun ]]; then
		die "TUN device not available. Enable it on the host/VPS before continuing."
	fi
}

detect_os() {
	if [[ -e /etc/os-release ]]; then
		# shellcheck disable=SC1091
		source /etc/os-release
		OS_ID="$ID"
		OS_VERSION="${VERSION_ID:-}"
	else
		die "Cannot detect the distribution (/etc/os-release missing)."
	fi

	case "$OS_ID" in
		debian|ubuntu|raspbian|linuxmint|pop) OS_FAMILY="debian"; NOGROUP="nogroup" ;;
		centos|rhel|rocky|almalinux|ol)       OS_FAMILY="rhel";   NOGROUP="nobody"  ;;
		fedora)                               OS_FAMILY="fedora"; NOGROUP="nobody"  ;;
		arch|manjaro|endeavouros)             OS_FAMILY="arch";   NOGROUP="nobody"  ;;
		*) die "Unsupported distribution: $OS_ID" ;;
	esac
}

is_installed() { [[ -f "$SERVER_CONF" && -f "${PKI_DIR}/ca.crt" ]]; }

require_installed() {
	if ! is_installed; then
		err "OpenVPN is not installed yet. Run option 1 first."
		return 1
	fi
	return 0
}

# ---------------------------------------------------------------------------
# Network helpers
# ---------------------------------------------------------------------------

detect_public_ip() {
	local ip=""
	ip="$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -n1)"
	# If the primary address is private we are probably behind NAT — ask the internet.
	if [[ -z "$ip" ]] || [[ "$ip" =~ ^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.|100\.6[4-9]\.|100\.[7-9][0-9]\.|100\.1[0-2][0-9]\.) ]]; then
		local pub
		pub="$(curl -fsS --max-time 5 https://api.ipify.org 2>/dev/null || \
		       curl -fsS --max-time 5 https://ifconfig.me 2>/dev/null || true)"
		[[ -n "$pub" ]] && ip="$pub"
	fi
	printf '%s' "$ip"
}

detect_nic() {
	ip -4 route ls default 2>/dev/null | awk '/default/{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | head -n1
}

# ---------------------------------------------------------------------------
# Package installation
# ---------------------------------------------------------------------------

install_packages() {
	info "Installing packages..."
	case "$OS_FAMILY" in
		debian)
			export DEBIAN_FRONTEND=noninteractive
			apt-get update -qq
			apt-get install -y openvpn iptables openssl ca-certificates curl tar || return 1
			;;
		rhel)
			if ! rpm -q epel-release >/dev/null 2>&1; then
				yum install -y epel-release || return 1
			fi
			yum install -y openvpn iptables openssl curl tar || return 1
			;;
		fedora)
			dnf install -y openvpn iptables openssl curl tar || return 1
			;;
		arch)
			pacman -Sy --needed --noconfirm openvpn iptables openssl curl tar || return 1
			;;
	esac
	return 0
}

install_easyrsa() {
	if [[ -x "${EASYRSA_DIR}/easyrsa" ]]; then
		info "easy-rsa already present, reusing it."
		return 0
	fi

	info "Downloading easy-rsa ${EASYRSA_VERSION}..."
	local tmp url
	tmp="$(mktemp -d)"
	url="https://github.com/OpenVPN/easy-rsa/releases/download/v${EASYRSA_VERSION}/EasyRSA-${EASYRSA_VERSION}.tgz"

	if ! curl -fsSL --max-time 60 -o "${tmp}/easyrsa.tgz" "$url"; then
		rm -rf "$tmp"
		err "Download failed. Falling back to the distribution's easy-rsa package."
		case "$OS_FAMILY" in
			debian) apt-get install -y easy-rsa ;;
			rhel)   yum install -y easy-rsa ;;
			fedora) dnf install -y easy-rsa ;;
			arch)   pacman -Sy --needed --noconfirm easy-rsa ;;
		esac
		local src
		src="$(find /usr/share/easy-rsa -maxdepth 2 -name easyrsa -type f 2>/dev/null | head -n1)"
		[[ -n "$src" ]] || die "easy-rsa could not be installed."
		mkdir -p "$EASYRSA_DIR"
		cp -r "$(dirname "$src")"/. "$EASYRSA_DIR/"
		chmod +x "${EASYRSA_DIR}/easyrsa"
		return 0
	fi

	mkdir -p "$EASYRSA_DIR"
	tar xzf "${tmp}/easyrsa.tgz" -C "$tmp"
	cp -r "${tmp}/EasyRSA-${EASYRSA_VERSION}"/. "${EASYRSA_DIR}/"
	chmod +x "${EASYRSA_DIR}/easyrsa"
	rm -rf "$tmp"
	return 0
}

# ---------------------------------------------------------------------------
# PKI
# ---------------------------------------------------------------------------

# Run an easyrsa subcommand, logging everything. easy-rsa reports failures
# across both stdout and stderr, so both are captured and the tail is echoed
# on failure -- silent "PKI generation failed" is useless to debug.
run_easyrsa() {
	printf '\n$ ./easyrsa %s\n' "$*" >> "$EASYRSA_LOG"
	if ! ./easyrsa "$@" >>"$EASYRSA_LOG" 2>&1; then
		err "Command failed: easyrsa $*"
		err "--- last 25 lines of ${EASYRSA_LOG} ---"
		tail -n 25 "$EASYRSA_LOG" >&2
		err "--- end of log ---"
		return 1
	fi
	return 0
}

build_pki() {
	info "Building the PKI (this takes a moment)..."
	cd "$EASYRSA_DIR" || { err "Cannot enter ${EASYRSA_DIR}"; return 1; }

	: > "$EASYRSA_LOG"
	chmod 600 "$EASYRSA_LOG"

	# Preflight: record the toolchain versions the PKI build depends on.
	{
		printf '=== preflight %s ===\n' "$(date)"
		printf -- '--- uname ---\n';           uname -a
		printf -- '--- openssl ---\n';         openssl version 2>&1 || echo "openssl MISSING"
		printf -- '--- openvpn ---\n';         openvpn --version 2>&1 | head -n1 || echo "openvpn MISSING"
		printf -- '--- easyrsa version ---\n'; ./easyrsa --version 2>&1 | head -n5
		printf -- '--- easyrsa dir ---\n';     ls -la "$EASYRSA_DIR"
	} >> "$EASYRSA_LOG" 2>&1

	if ! command -v openssl >/dev/null 2>&1; then
		err "openssl is not installed or not on PATH; easy-rsa cannot build a PKI."
		return 1
	fi
	if [[ ! -x "${EASYRSA_DIR}/easyrsa" ]]; then
		err "${EASYRSA_DIR}/easyrsa is missing or not executable."
		return 1
	fi

	cat > "${EASYRSA_DIR}/vars" <<-EOF
	set_var EASYRSA_ALGO         ec
	set_var EASYRSA_CURVE        prime256v1
	set_var EASYRSA_DIGEST       "sha512"
	set_var EASYRSA_CA_EXPIRE    3650
	set_var EASYRSA_CERT_EXPIRE  1080
	set_var EASYRSA_CRL_DAYS     3650
	EOF

	# EASYRSA_REQ_CN must NOT go in vars: build-server-full and build-client-full
	# derive the CN from their name argument and abort with "does not support
	# setting an external commonName" if it is set globally. Scope it to build-ca,
	# which is the only subcommand that accepts it. The prefix assignment is
	# exported to the easyrsa child and does not persist past the call.
	#
	# --batch is passed per-command rather than pinned in vars, so the
	# password-protected client path in add_user() can still prompt interactively.
	run_easyrsa --batch init-pki                                       || return 1
	EASYRSA_REQ_CN="OpenVPN-CA" run_easyrsa --batch build-ca nopass    || return 1
	run_easyrsa --batch build-server-full server nopass                || return 1
	run_easyrsa --batch gen-crl                                        || return 1

	# --genkey secret (2.5+) vs --genkey --secret (2.4); try new form first.
	if ! openvpn --genkey secret "${OPENVPN_DIR}/tls-crypt.key" >>"$EASYRSA_LOG" 2>&1; then
		if ! openvpn --genkey --secret "${OPENVPN_DIR}/tls-crypt.key" >>"$EASYRSA_LOG" 2>&1; then
			err "Could not generate the tls-crypt key. Last lines of ${EASYRSA_LOG}:"
			tail -n 15 "$EASYRSA_LOG" >&2
			return 1
		fi
	fi

	cp "${PKI_DIR}/ca.crt" "${PKI_DIR}/private/ca.key" \
	   "${PKI_DIR}/issued/server.crt" "${PKI_DIR}/private/server.key" \
	   "${PKI_DIR}/crl.pem" "$OPENVPN_DIR/"

	# OpenVPN drops privileges to nobody, so the CRL must stay world-readable.
	chmod 644 "${OPENVPN_DIR}/crl.pem"
	chmod 600 "${OPENVPN_DIR}/server.key" "${OPENVPN_DIR}/ca.key" "${OPENVPN_DIR}/tls-crypt.key"
	return 0
}

# ---------------------------------------------------------------------------
# Server configuration
# ---------------------------------------------------------------------------

openvpn_supports_data_ciphers() {
	local v
	v="$(openvpn --version 2>/dev/null | awk 'NR==1{print $2}')"
	[[ -z "$v" ]] && return 1
	local major="${v%%.*}" rest="${v#*.}" minor="${rest%%.*}"
	[[ "$major" -gt 2 ]] && return 0
	[[ "$major" -eq 2 && "$minor" -ge 5 ]] && return 0
	return 1
}

write_server_conf() {
	local cipher_lines
	if openvpn_supports_data_ciphers; then
		cipher_lines=$'data-ciphers AES-256-GCM:AES-128-GCM\ndata-ciphers-fallback AES-256-GCM'
	else
		cipher_lines=$'cipher AES-256-GCM\nncp-ciphers AES-256-GCM:AES-128-GCM'
	fi

	mkdir -p "${OPENVPN_DIR}/ccd" /var/log/openvpn

	cat > "$SERVER_CONF" <<-EOF
	port ${PORT}
	proto ${PROTOCOL}
	dev tun

	ca ca.crt
	cert server.crt
	key server.key
	dh none
	tls-crypt tls-crypt.key
	crl-verify crl.pem

	topology subnet
	server 10.8.0.0 255.255.255.0
	ifconfig-pool-persist ipp.txt
	client-config-dir ${OPENVPN_DIR}/ccd

	push "redirect-gateway def1 bypass-dhcp"
	push "dhcp-option DNS ${DNS1}"
	push "dhcp-option DNS ${DNS2}"

	keepalive 10 120
	persist-key
	persist-tun
	user nobody
	group ${NOGROUP}

	tls-server
	tls-version-min 1.2
	auth SHA256
	${cipher_lines}

	status ${STATUS_FILE} 10
	status-version 2
	verb 3
	EOF

	[[ "$PROTOCOL" == "udp" ]] && printf 'explicit-exit-notify 1\n' >> "$SERVER_CONF"

	cat > "$PARAMS_FILE" <<-EOF
	PORT=${PORT}
	PROTOCOL=${PROTOCOL}
	ENDPOINT=${ENDPOINT}
	NIC=${NIC}
	DNS1=${DNS1}
	DNS2=${DNS2}
	EOF
	chmod 600 "$PARAMS_FILE"
}

write_client_template() {
	cat > "$CLIENT_TEMPLATE" <<-EOF
	client
	dev tun
	proto ${PROTOCOL}
	remote ${ENDPOINT} ${PORT}
	resolv-retry infinite
	nobind
	persist-key
	persist-tun
	remote-cert-tls server
	verify-x509-name server name
	auth SHA256
	auth-nocache
	cipher AES-256-GCM
	tls-client
	tls-version-min 1.2
	ignore-unknown-option block-outside-dns
	setenv opt block-outside-dns
	verb 3
	EOF
}

enable_forwarding() {
	info "Enabling IPv4 forwarding..."
	printf 'net.ipv4.ip_forward = 1\n' > /etc/sysctl.d/99-openvpn.conf
	sysctl --system >/dev/null 2>&1 || sysctl -w net.ipv4.ip_forward=1 >/dev/null
}

setup_firewall() {
	info "Configuring NAT and firewall rules on ${NIC}..."

	cat > "$IPT_SERVICE" <<-EOF
	[Unit]
	Description=OpenVPN iptables rules
	Before=openvpn@server.service
	After=network-online.target
	Wants=network-online.target

	[Service]
	Type=oneshot
	RemainAfterExit=yes
	ExecStart=/sbin/iptables -t nat -A POSTROUTING -s 10.8.0.0/24 -o ${NIC} -j MASQUERADE
	ExecStart=/sbin/iptables -I INPUT 1 -i ${NIC} -p ${PROTOCOL} --dport ${PORT} -j ACCEPT
	ExecStart=/sbin/iptables -I FORWARD 1 -i tun0 -o ${NIC} -j ACCEPT
	ExecStart=/sbin/iptables -I FORWARD 1 -i ${NIC} -o tun0 -m state --state RELATED,ESTABLISHED -j ACCEPT
	ExecStop=/sbin/iptables -t nat -D POSTROUTING -s 10.8.0.0/24 -o ${NIC} -j MASQUERADE
	ExecStop=/sbin/iptables -D INPUT -i ${NIC} -p ${PROTOCOL} --dport ${PORT} -j ACCEPT
	ExecStop=/sbin/iptables -D FORWARD -i tun0 -o ${NIC} -j ACCEPT
	ExecStop=/sbin/iptables -D FORWARD -i ${NIC} -o tun0 -m state --state RELATED,ESTABLISHED -j ACCEPT

	[Install]
	WantedBy=multi-user.target
	EOF

	systemctl daemon-reload
	systemctl enable --now openvpn-iptables.service >/dev/null 2>&1

	# firewalld, when active, owns the ruleset — add matching rules there too.
	if systemctl is-active --quiet firewalld 2>/dev/null; then
		firewall-cmd --permanent --add-port="${PORT}/${PROTOCOL}" >/dev/null
		firewall-cmd --permanent --add-masquerade >/dev/null
		firewall-cmd --permanent --zone=trusted --add-interface=tun0 >/dev/null 2>&1
		firewall-cmd --reload >/dev/null
	fi

	# ufw, likewise.
	if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
		ufw allow "${PORT}/${PROTOCOL}" >/dev/null
		warn "ufw is active — ensure DEFAULT_FORWARD_POLICY=\"ACCEPT\" in /etc/default/ufw."
	fi
}

start_server() {
	info "Starting the OpenVPN service..."
	systemctl daemon-reload
	if systemctl list-unit-files 2>/dev/null | grep -q '^openvpn-server@'; then
		# Modern layout expects the config under /etc/openvpn/server/.
		mkdir -p "${OPENVPN_DIR}/server"
		ln -sf "$SERVER_CONF" "${OPENVPN_DIR}/server/server.conf"
	fi
	systemctl enable openvpn@server >/dev/null 2>&1
	if ! systemctl restart openvpn@server; then
		err "openvpn@server failed to start. Check: journalctl -u openvpn@server -n 50"
		return 1
	fi
	return 0
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

do_install() {
	if is_installed; then
		warn "OpenVPN already appears to be installed."
		read -r -p "Reinstall from scratch? This destroys the current PKI and all users [y/N]: " ans
		[[ "${ans,,}" == "y" ]] || return 0
		do_uninstall_files
	fi

	msg ""
	msg "${BOLD}=== OpenVPN server installation ===${NC}"

	local default_ip default_nic
	default_ip="$(detect_public_ip)"
	default_nic="$(detect_nic)"

	read -r -p "Public IP or hostname clients will connect to [${default_ip}]: " ENDPOINT
	ENDPOINT="${ENDPOINT:-$default_ip}"
	[[ -n "$ENDPOINT" ]] || { err "An endpoint is required."; return 1; }

	read -r -p "Public network interface [${default_nic}]: " NIC
	NIC="${NIC:-$default_nic}"
	[[ -n "$NIC" ]] || { err "A network interface is required."; return 1; }

	read -r -p "Port [1194]: " PORT
	PORT="${PORT:-1194}"
	if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
		err "Invalid port."; return 1
	fi

	read -r -p "Protocol udp/tcp [udp]: " PROTOCOL
	PROTOCOL="${PROTOCOL:-udp}"; PROTOCOL="${PROTOCOL,,}"
	[[ "$PROTOCOL" == "udp" || "$PROTOCOL" == "tcp" ]] || { err "Invalid protocol."; return 1; }

	msg ""
	msg "DNS to push to clients:"
	msg "  1) Cloudflare (1.1.1.1)"
	msg "  2) Quad9      (9.9.9.9)"
	msg "  3) Google     (8.8.8.8)"
	msg "  4) Custom"
	read -r -p "Choice [1]: " dns_choice
	case "${dns_choice:-1}" in
		1) DNS1="1.1.1.1"; DNS2="1.0.0.1" ;;
		2) DNS1="9.9.9.9"; DNS2="149.112.112.112" ;;
		3) DNS1="8.8.8.8"; DNS2="8.8.4.4" ;;
		4) read -r -p "Primary DNS: " DNS1; read -r -p "Secondary DNS: " DNS2 ;;
		*) DNS1="1.1.1.1"; DNS2="1.0.0.1" ;;
	esac

	msg ""
	install_packages   || { err "Package installation failed."; return 1; }
	install_easyrsa    || { err "easy-rsa setup failed."; return 1; }
	build_pki          || { err "PKI generation failed."; return 1; }
	write_server_conf
	write_client_template
	enable_forwarding
	setup_firewall
	start_server       || return 1

	info "OpenVPN is installed and running on ${ENDPOINT}:${PORT}/${PROTOCOL}."
	msg ""
	read -r -p "Create a first client now? [Y/n]: " ans
	[[ "${ans,,}" == "n" ]] || add_user
}

# ---------------------------------------------------------------------------
# Users
# ---------------------------------------------------------------------------

load_params() {
	# shellcheck disable=SC1090
	[[ -f "$PARAMS_FILE" ]] && source "$PARAMS_FILE"
}

list_valid_clients() {
	[[ -f "${PKI_DIR}/index.txt" ]] || return 0
	awk '/^V/ {
		for (i = 1; i <= NF; i++) {
			if ($i ~ /^\/CN=/) { sub(/^\/CN=/, "", $i); print $i }
		}
	}' "${PKI_DIR}/index.txt" | grep -vx "server"
}

client_output_dir() {
	local home_dir="/root"
	if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
		local d
		d="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
		[[ -d "$d" ]] && home_dir="$d"
	fi
	printf '%s' "$home_dir"
}

generate_ovpn() {
	local name="$1"
	local out_dir out_file
	out_dir="$(client_output_dir)"
	out_file="${out_dir}/${name}.ovpn"

	{
		cat "$CLIENT_TEMPLATE"
		printf '\n<ca>\n'
		cat "${PKI_DIR}/ca.crt"
		printf '</ca>\n\n<cert>\n'
		# Strip the human-readable header, keep only the PEM block.
		awk '/BEGIN CERTIFICATE/,/END CERTIFICATE/' "${PKI_DIR}/issued/${name}.crt"
		printf '</cert>\n\n<key>\n'
		cat "${PKI_DIR}/private/${name}.key"
		printf '</key>\n\n<tls-crypt>\n'
		awk '/BEGIN OpenVPN Static key/,/END OpenVPN Static key/' "${OPENVPN_DIR}/tls-crypt.key"
		printf '</tls-crypt>\n'
	} > "$out_file"

	chmod 600 "$out_file"
	if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
		chown "$SUDO_USER":"$SUDO_USER" "$out_file" 2>/dev/null || true
	fi

	printf '%s' "$out_file"
}

add_user() {
	require_installed || return 1
	load_params

	local name
	while :; do
		read -r -p "Client name (letters, digits, _ and - only): " name
		if [[ ! "$name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
			err "Invalid name."
			continue
		fi
		if [[ "$name" == "server" ]]; then
			err "'server' is reserved."
			continue
		fi
		if list_valid_clients | grep -qx "$name"; then
			err "A client named '${name}' already exists."
			continue
		fi
		break
	done

	msg ""
	msg "  1) No password (config file works on its own)"
	msg "  2) Password-protected private key"
	read -r -p "Choice [1]: " pw_choice

	cd "$EASYRSA_DIR" || return 1
	case "${pw_choice:-1}" in
		2)
			info "You will be prompted for the key passphrase."
			./easyrsa build-client-full "$name" || { err "Certificate creation failed."; return 1; }
			;;
		*)
			./easyrsa --batch build-client-full "$name" nopass >/dev/null || { err "Certificate creation failed."; return 1; }
			;;
	esac

	local file
	file="$(generate_ovpn "$name")"
	info "Client '${name}' created."
	msg "    Config: ${BOLD}${file}${NC}"
	msg "    Transfer it over a secure channel (scp/sftp) — it contains the private key."
}

revoke_user() {
	require_installed || return 1

	local clients count
	clients="$(list_valid_clients)"
	count="$(printf '%s' "$clients" | grep -c . || true)"
	if [[ "$count" -eq 0 ]]; then
		warn "No active clients to revoke."
		return 0
	fi

	msg ""
	msg "Existing clients:"
	printf '%s\n' "$clients" | nl -w3 -s') '
	msg ""

	local num name
	read -r -p "Number of the client to revoke (0 to cancel): " num
	[[ "$num" == "0" || -z "$num" ]] && return 0
	if ! [[ "$num" =~ ^[0-9]+$ ]] || (( num < 1 || num > count )); then
		err "Invalid selection."
		return 1
	fi
	name="$(printf '%s\n' "$clients" | sed -n "${num}p")"

	read -r -p "Really revoke '${name}'? This cannot be undone [y/N]: " ans
	[[ "${ans,,}" == "y" ]] || { msg "Cancelled."; return 0; }

	cd "$EASYRSA_DIR" || return 1
	./easyrsa --batch revoke "$name" >/dev/null || { err "Revocation failed."; return 1; }
	./easyrsa --batch gen-crl  >/dev/null || { err "CRL regeneration failed."; return 1; }

	install -m 644 "${PKI_DIR}/crl.pem" "${OPENVPN_DIR}/crl.pem"
	rm -f "$(client_output_dir)/${name}.ovpn" "${OPENVPN_DIR}/ccd/${name}"

	systemctl restart openvpn@server >/dev/null 2>&1
	info "Client '${name}' revoked. The updated CRL is active."
}

show_users() {
	require_installed || return 1
	local clients
	clients="$(list_valid_clients)"
	msg ""
	if [[ -z "$clients" ]]; then
		msg "No active clients."
	else
		msg "${BOLD}Active clients:${NC}"
		printf '%s\n' "$clients" | nl -w3 -s') '
	fi

	if [[ -f "${PKI_DIR}/index.txt" ]]; then
		local revoked
		revoked="$(awk '/^R/ {for (i=1;i<=NF;i++) if ($i ~ /^\/CN=/) {sub(/^\/CN=/,"",$i); print $i}}' "${PKI_DIR}/index.txt")"
		if [[ -n "$revoked" ]]; then
			msg ""
			msg "${BOLD}Revoked:${NC}"
			printf '%s\n' "$revoked" | sed 's/^/   - /'
		fi
	fi
}

# ---------------------------------------------------------------------------
# Metrics helpers
# ---------------------------------------------------------------------------

# Seconds -> "3d 4h 12m"
fmt_duration() {
	local s="${1:-0}" out=""
	local d=$(( s / 86400 )) h=$(( (s % 86400) / 3600 )) m=$(( (s % 3600) / 60 ))
	(( d > 0 )) && out+="${d}d "
	(( h > 0 )) && out+="${h}h "
	out+="${m}m"
	printf '%s' "$out"
}

human_bytes() {
	awk -v b="${1:-0}" 'BEGIN {
		split("B KiB MiB GiB TiB PiB", u, " ")
		i = 1
		while (b >= 1024 && i < 6) { b /= 1024; i++ }
		if (i == 1) printf "%d %s", b, u[i]; else printf "%.2f %s", b, u[i]
	}'
}

system_uptime() {
	if [[ -r /proc/uptime ]]; then
		fmt_duration "$(awk '{printf "%d", $1}' /proc/uptime)"
	else
		uptime -p 2>/dev/null || printf 'n/a'
	fi
}

# Sampled over a short interval; a single /proc/stat read only gives the
# average since boot, which is useless as a "current load" figure.
cpu_usage() {
	[[ -r /proc/stat ]] || { printf 'n/a'; return; }
	local i1 t1 i2 t2
	read -r i1 t1 < <(awk '/^cpu /{idle=$5+$6; tot=0; for (i=2;i<=NF;i++) tot+=$i; print idle, tot}' /proc/stat)
	sleep 0.3
	read -r i2 t2 < <(awk '/^cpu /{idle=$5+$6; tot=0; for (i=2;i<=NF;i++) tot+=$i; print idle, tot}' /proc/stat)
	awk -v i1="$i1" -v t1="$t1" -v i2="$i2" -v t2="$t2" 'BEGIN {
		dt = t2 - t1; di = i2 - i1
		if (dt <= 0) { printf "n/a" } else { printf "%.1f%%", (1 - di / dt) * 100 }
	}'
}

mem_summary() {
	[[ -r /proc/meminfo ]] || { printf 'n/a'; return; }
	# MemAvailable is absent on kernels older than 3.14 (and on some emulated
	# /proc); fall back to free+buffers+cached rather than reporting 100% used.
	awk '
		/^MemTotal:/     { t = $2 }
		/^MemAvailable:/ { a = $2 }
		/^MemFree:/      { f = $2 }
		/^Buffers:/      { b = $2 }
		/^Cached:/       { c = $2 }
		END {
			if (t == "" || t == 0) { printf "n/a"; exit }
			if (a == "") a = f + b + c
			used = t - a
			if (used < 0) used = 0
			printf "%.2f / %.2f GiB (%.1f%%)", used/1048576, t/1048576, used*100/t
		}' /proc/meminfo
}

swap_summary() {
	[[ -r /proc/meminfo ]] || { printf 'n/a'; return; }
	awk '/^SwapTotal:/{t=$2} /^SwapFree:/{f=$2} END {
		if (t == "" || t == 0) { printf "none"; exit }
		printf "%.2f / %.2f GiB", (t-f)/1048576, t/1048576
	}' /proc/meminfo
}

# df blocks indefinitely on a hung network mount (NFS/CIFS), which would freeze
# the whole dashboard. Cap it and degrade to n/a rather than hanging the menu.
disk_usage() {
	local out
	out="$(timeout 3 df -h / 2>/dev/null | awk 'NR==2{print $3"/"$2" ("$5")"}')"
	printf '%s' "${out:-n/a}"
}

iface_stat() {  # iface_stat <dev> <rx|tx>
	local f="/sys/class/net/${1}/statistics/${2}_bytes"
	[[ -r "$f" ]] && cat "$f" || printf ''
}

# Days until a certificate expires; prints "n/a" if it cannot be read.
cert_days_left() {
	local crt="$1" end epoch now
	[[ -r "$crt" ]] || { printf 'n/a'; return 1; }
	end="$(openssl x509 -enddate -noout -in "$crt" 2>/dev/null | cut -d= -f2-)"
	[[ -n "$end" ]] || { printf 'n/a'; return 1; }
	epoch="$(date -d "$end" +%s 2>/dev/null)" || { printf 'n/a'; return 1; }
	now="$(date +%s)"
	printf '%d' $(( (epoch - now) / 86400 ))
}

cert_expiry_date() {
	local crt="$1" end
	[[ -r "$crt" ]] || { printf '?'; return 1; }
	end="$(openssl x509 -enddate -noout -in "$crt" 2>/dev/null | cut -d= -f2-)"
	date -d "$end" '+%Y-%m-%d' 2>/dev/null || printf '?'
}

# Colour the day count: red under 30, yellow under 90.
_cert_row() {
	local label="$1" crt="$2" days colour
	days="$(cert_days_left "$crt")"
	if [[ "$days" == "n/a" ]]; then
		colour="$RED"
	elif (( days < 30 )); then
		colour="$RED"
	elif (( days < 90 )); then
		colour="$YELLOW"
	else
		colour="$GREEN"
	fi
	printf '  %-24s %s%-12s%s %s\n' "$label" "$colour" "$days" "$NC" "$(cert_expiry_date "$crt")"
}

service_uptime() {
	local t epoch now
	t="$(systemctl show openvpn@server -p ActiveEnterTimestamp --value 2>/dev/null)"
	[[ -n "$t" ]] || { printf 'n/a'; return; }
	epoch="$(date -d "$t" +%s 2>/dev/null)" || { printf 'n/a'; return; }
	now="$(date +%s)"
	fmt_duration $(( now - epoch ))
}

# Handles both status-version 1 (bare "Common Name,..." table) and
# version 2/3 (CLIENT_LIST-prefixed rows).
parse_status() {
	local f="${1:-$STATUS_FILE}"
	[[ -f "$f" ]] || { msg "  (no status file yet)"; return; }
	awk -F, '
		function human(b,   u, i) {
			split("B KiB MiB GiB TiB", u, " ")
			i = 1
			while (b >= 1024 && i < 5) { b /= 1024; i++ }
			return sprintf("%.1f %s", b, u[i])
		}
		/^OpenVPN CLIENT LIST/ { mode = 1; next }
		/^ROUTING TABLE/       { mode = 0 }
		/^GLOBAL STATS/        { mode = 0 }
		/^HEADER,/             { next }
		/^CLIENT_LIST,/ {
			n++
			printf "  %-18s %-21s %-15s %11s %11s  %s\n", $2, $3, $4, human($6), human($7), $8
			next
		}
		mode == 1 && /^Common Name,/ { mode = 2; next }
		mode == 2 && NF >= 5 {
			n++
			printf "  %-18s %-21s %-15s %11s %11s  %s\n", $1, $2, "-", human($3), human($4), $5
		}
		END { if (n == 0) print "  (no clients connected)" }
	' "$f"
}

connection_header() {
	printf '  %-18s %-21s %-15s %11s %11s  %s\n' \
		"COMMON NAME" "REAL ADDRESS" "VPN IP" "RECEIVED" "SENT" "SINCE"
}

# ---------------------------------------------------------------------------
# Status dashboard
# ---------------------------------------------------------------------------

show_status() {
	require_installed || return 1
	load_params

	local svc cores rx tx
	svc="$(systemctl is-active openvpn@server 2>/dev/null || echo unknown)"
	cores="$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo '?')"

	msg ""
	msg "${BOLD}── Server ──────────────────────────────────────────────────${NC}"
	printf '  %-14s %s\n' "Endpoint"   "${ENDPOINT:-?}:${PORT:-?}/${PROTOCOL:-?}"
	printf '  %-14s %s\n' "Interface"  "${NIC:-?}"
	printf '  %-14s %s\n' "VPN subnet" "10.8.0.0/24"
	printf '  %-14s %s\n' "OpenVPN"    "$(openvpn --version 2>/dev/null | awk 'NR==1{print $2}')"
	if [[ "$svc" == "active" ]]; then
		printf '  %-14s %s%s%s  (up %s)\n' "Service" "$GREEN" "$svc" "$NC" "$(service_uptime)"
	else
		printf '  %-14s %s%s%s\n' "Service" "$RED" "$svc" "$NC"
	fi

	msg ""
	msg "${BOLD}── System ──────────────────────────────────────────────────${NC}"
	printf '  %-14s %s\n' "Uptime" "$(system_uptime)"
	printf '  %-14s %s  (%s cores)\n' "Load avg" "$(awk '{print $1", "$2", "$3}' /proc/loadavg 2>/dev/null || echo 'n/a')" "$cores"
	printf '  %-14s %s\n' "CPU" "$(cpu_usage)"
	printf '  %-14s %s\n' "Memory" "$(mem_summary)"
	printf '  %-14s %s\n' "Swap" "$(swap_summary)"
	printf '  %-14s %s\n' "Disk /" "$(disk_usage)"

	msg ""
	msg "${BOLD}── Traffic ─────────────────────────────────────────────────${NC}"
	local dev
	for dev in tun0 "${NIC:-}"; do
		[[ -z "$dev" ]] && continue
		rx="$(iface_stat "$dev" rx)"
		tx="$(iface_stat "$dev" tx)"
		if [[ -n "$rx" && -n "$tx" ]]; then
			printf '  %-14s RX %-14s TX %s\n' "$dev" "$(human_bytes "$rx")" "$(human_bytes "$tx")"
		else
			printf '  %-14s %s\n' "$dev" "(interface down)"
		fi
	done

	msg ""
	msg "${BOLD}── PKI ─────────────────────────────────────────────────────${NC}"
	printf '  %-24s %-12s %s\n' "CERTIFICATE" "DAYS LEFT" "EXPIRES"
	_cert_row "CA" "${PKI_DIR}/ca.crt"
	_cert_row "server" "${PKI_DIR}/issued/server.crt"
	local active revoked
	active="$(list_valid_clients | grep -c . || true)"
	revoked="$(awk '/^R/{n++} END{print n+0}' "${PKI_DIR}/index.txt" 2>/dev/null || echo 0)"
	printf '  %-24s %s active, %s revoked\n' "Clients" "$active" "$revoked"

	msg ""
	msg "${BOLD}── Connections ─────────────────────────────────────────────${NC}"
	connection_header
	parse_status
	msg ""
}

regenerate_config() {
	require_installed || return 1
	local clients count num name file
	clients="$(list_valid_clients)"
	count="$(printf '%s' "$clients" | grep -c . || true)"
	if [[ "$count" -eq 0 ]]; then
		warn "No clients exist."
		return 0
	fi
	msg ""
	printf '%s\n' "$clients" | nl -w3 -s') '
	read -r -p "Number of the client (0 to cancel): " num
	[[ "$num" == "0" || -z "$num" ]] && return 0
	if ! [[ "$num" =~ ^[0-9]+$ ]] || (( num < 1 || num > count )); then
		err "Invalid selection."; return 1
	fi
	name="$(printf '%s\n' "$clients" | sed -n "${num}p")"
	if [[ ! -f "${PKI_DIR}/private/${name}.key" ]]; then
		err "Private key for '${name}' is not on this server — it cannot be regenerated."
		return 1
	fi
	file="$(generate_ovpn "$name")"
	info "Rewrote ${file}"
}

# ---------------------------------------------------------------------------
# Service and maintenance
# ---------------------------------------------------------------------------

# Ctrl+C should end the sub-command, not the whole script.
run_interruptible() {
	trap ' ' INT
	"$@"
	trap - INT
	return 0
}

svc_action() {  # svc_action <start|stop|restart>
	require_installed || return 1
	info "Running: systemctl $1 openvpn@server"
	if systemctl "$1" openvpn@server; then
		sleep 1
		msg "  State: $(systemctl is-active openvpn@server 2>/dev/null || echo unknown)"
		info "Done."
	else
		err "systemctl $1 failed."
		journalctl -u openvpn@server -n 15 --no-pager >&2
		return 1
	fi
}

# Edit server.conf behind a backup. There is no offline validator for an
# OpenVPN config, so the check is: restart and see. On failure, offer to roll
# back rather than leaving the server down.
edit_server_config() {
	require_installed || return 1

	local editor="" e backup
	if [[ -n "${EDITOR:-}" ]]; then
		editor="$EDITOR"
	else
		for e in nano vim vi; do
			command -v "$e" >/dev/null 2>&1 && { editor="$e"; break; }
		done
	fi
	[[ -n "$editor" ]] || { err "No editor found. Set \$EDITOR, or install nano/vi."; return 1; }

	backup="${SERVER_CONF}.bak.$(date +%Y%m%d-%H%M%S)"
	cp "$SERVER_CONF" "$backup" || { err "Could not create a backup; not editing."; return 1; }
	info "Backup: ${backup}"

	"$editor" "$SERVER_CONF"

	if cmp -s "$SERVER_CONF" "$backup"; then
		info "No changes made."
		rm -f "$backup"
		return 0
	fi

	info "Applying changes (restarting service)..."
	if systemctl restart openvpn@server 2>/dev/null; then
		sleep 1
		if systemctl is-active --quiet openvpn@server; then
			info "Service restarted successfully with the new config."
			return 0
		fi
	fi

	err "The service failed to start with the edited config."
	journalctl -u openvpn@server -n 20 --no-pager >&2
	msg ""
	read -r -p "Restore the backup and restart? [Y/n]: " ans
	if [[ "${ans,,}" != "n" ]]; then
		cp "$backup" "$SERVER_CONF"
		if systemctl restart openvpn@server; then
			info "Restored from ${backup} and restarted."
		else
			err "Restore failed. Fix ${SERVER_CONF} by hand."
		fi
	else
		warn "Left the edited config in place. The server is NOT running."
	fi
}

show_effective_config() {
	require_installed || return 1
	msg ""
	msg "${BOLD}${SERVER_CONF}${NC} (comments and blank lines stripped)"
	msg "------------------------------------------------------------"
	grep -vE '^\s*(#|;|$)' "$SERVER_CONF" | sed 's/^/  /'
	msg ""
	local backups
	backups="$(ls -1t "${SERVER_CONF}".bak.* 2>/dev/null | head -5)"
	if [[ -n "$backups" ]]; then
		msg "${BOLD}Recent backups${NC}"
		printf '%s\n' "$backups" | sed 's/^/  /'
	fi
}

view_logs() {
	msg ""
	msg "  1) Service log — last 100 lines"
	msg "  2) Service log — live (Ctrl+C to stop)"
	msg "  3) Service log — errors only"
	msg "  4) OpenVPN status file (raw)"
	msg "  5) PKI / easy-rsa build log"
	msg "  0) Back"
	msg ""
	local c
	read -r -p "Select: " c
	case "$c" in
		1) journalctl -u openvpn@server -n 100 --no-pager ;;
		2) msg "Following the log — press Ctrl+C to stop."
		   run_interruptible journalctl -u openvpn@server -f ;;
		3) journalctl -u openvpn@server -p err -n 50 --no-pager ;;
		4) if [[ -f "$STATUS_FILE" ]]; then
		       cat "$STATUS_FILE"
		   else
		       warn "No status file yet — is the service running?"
		   fi ;;
		5) if [[ -f "$EASYRSA_LOG" ]]; then
		       cat "$EASYRSA_LOG"
		   else
		       warn "No PKI log found at ${EASYRSA_LOG}."
		   fi ;;
		0|"") return 0 ;;
		*) err "Invalid option." ;;
	esac
}

# Auto-refreshing connection table. The status file is rewritten by OpenVPN on
# the interval given by the `status` directive (10s as configured).
live_connections() {
	require_installed || return 1
	local f="$STATUS_FILE"
	if [[ ! -f "$f" ]]; then
		warn "No status file yet — is the service running?"
		return 1
	fi

	local stop=0
	trap 'stop=1' INT
	while (( stop == 0 )); do
		clear 2>/dev/null || printf '\033[2J\033[H'
		msg "${BOLD}Active connections${NC}   refresh 5s · Ctrl+C to stop   $(date '+%Y-%m-%d %H:%M:%S')"
		msg ""
		connection_header
		parse_status "$f"
		msg ""
		printf '  tun0  RX %s / TX %s\n' \
			"$(human_bytes "$(iface_stat tun0 rx)")" "$(human_bytes "$(iface_stat tun0 tx)")"
		sleep 5
	done
	trap - INT
	msg ""
}

cert_report() {
	require_installed || return 1
	msg ""
	msg "${BOLD}Certificate expiry${NC}"
	printf '  %-24s %-12s %s\n' "NAME" "DAYS LEFT" "EXPIRES"
	msg "  ----------------------------------------------------"
	_cert_row "CA" "${PKI_DIR}/ca.crt"
	_cert_row "server" "${PKI_DIR}/issued/server.crt"

	local c
	while IFS= read -r c; do
		[[ -n "$c" ]] && _cert_row "$c" "${PKI_DIR}/issued/${c}.crt"
	done < <(list_valid_clients)

	msg ""
	if [[ -r "${OPENVPN_DIR}/crl.pem" ]]; then
		local nu
		nu="$(openssl crl -nextupdate -noout -in "${OPENVPN_DIR}/crl.pem" 2>/dev/null | cut -d= -f2-)"
		if [[ -n "$nu" ]]; then
			local ep now
			ep="$(date -d "$nu" +%s 2>/dev/null)"
			now="$(date +%s)"
			if [[ -n "$ep" ]]; then
				printf '  %-24s %s days\n' "CRL next update in" "$(( (ep - now) / 86400 ))"
			fi
		fi
	fi
	msg ""
	msg "  Renew an expiring client by revoking it (option 3) and adding it again."
}

service_menu() {
	while :; do
		msg ""
		msg "${BOLD}--- Service & maintenance ---------------------${NC}"
		msg "  Service : $(systemctl is-active openvpn@server 2>/dev/null || echo unknown)"
		msg "-----------------------------------------------"
		msg "  1) Start service"
		msg "  2) Stop service"
		msg "  3) Restart service"
		msg "  4) Edit server config"
		msg "  5) Show effective server config"
		msg "  6) View logs"
		msg "  7) Live connections"
		msg "  8) Certificate expiry report"
		msg "  0) Back to main menu"
		msg "-----------------------------------------------"
		local c
		read -r -p "Select: " c
		case "$c" in
			1) svc_action start; pause ;;
			2) svc_action stop; pause ;;
			3) svc_action restart; pause ;;
			4) edit_server_config; pause ;;
			5) show_effective_config; pause ;;
			6) view_logs; pause ;;
			7) live_connections ;;
			8) cert_report; pause ;;
			0|"") return 0 ;;
			*) err "Invalid option."; sleep 1 ;;
		esac
	done
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

do_uninstall_files() {
	systemctl disable --now openvpn@server >/dev/null 2>&1
	systemctl disable --now openvpn-iptables.service >/dev/null 2>&1
	rm -f "$IPT_SERVICE"
	systemctl daemon-reload
	rm -rf "$EASYRSA_DIR" "${OPENVPN_DIR}/ccd" "${OPENVPN_DIR}/server"
	rm -f "$SERVER_CONF" "$CLIENT_TEMPLATE" "$PARAMS_FILE" \
	      "${OPENVPN_DIR}"/{ca.crt,ca.key,server.crt,server.key,crl.pem,tls-crypt.key,ipp.txt}
	rm -f /etc/sysctl.d/99-openvpn.conf
}

do_uninstall() {
	require_installed || return 1
	warn "This removes the OpenVPN server, its PKI, and every client certificate."
	read -r -p "Type REMOVE to confirm: " ans
	[[ "$ans" == "REMOVE" ]] || { msg "Cancelled."; return 0; }

	load_params
	do_uninstall_files

	read -r -p "Also uninstall the openvpn package? [y/N]: " ans2
	if [[ "${ans2,,}" == "y" ]]; then
		case "$OS_FAMILY" in
			debian) DEBIAN_FRONTEND=noninteractive apt-get remove --purge -y openvpn >/dev/null ;;
			rhel)   yum remove -y openvpn >/dev/null ;;
			fedora) dnf remove -y openvpn >/dev/null ;;
			arch)   pacman -R --noconfirm openvpn >/dev/null ;;
		esac
	fi

	if systemctl is-active --quiet firewalld 2>/dev/null && [[ -n "${PORT:-}" ]]; then
		firewall-cmd --permanent --remove-port="${PORT}/${PROTOCOL}" >/dev/null 2>&1
		firewall-cmd --reload >/dev/null 2>&1
	fi

	sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1
	info "OpenVPN removed. Client .ovpn files in home directories were left in place."
}

# ---------------------------------------------------------------------------
# Menu
# ---------------------------------------------------------------------------

RULE="----------------------------------------------------------------------------"

# printf pads by byte count, so any ANSI colour inside a value throws the
# column alignment off. Pad the plain text first, then wrap it in colour.
_cell() {  # _cell <text> <width> [colour]
	local t="$1" w="$2" c="${3:-}" pad
	pad=$(( w - ${#t} ))
	(( pad < 0 )) && pad=0
	printf '%s%s%s%*s' "$c" "$t" "${c:+$NC}" "$pad" ""
}

_drow() {  # _drow <label> <cell1> <label2> <cell2>
	printf '  %-9s %s %-9s %s\n' "$1" "$2" "$3" "$4"
}

count_online() {
	local f="$STATUS_FILE"
	[[ -f "$f" ]] || { printf '0'; return; }
	awk -F, '
		/^HEADER,/ { next }
		/^CLIENT_LIST,/ { n++; next }
		/^OpenVPN CLIENT LIST/ { mode = 1; next }
		/^ROUTING TABLE/ { mode = 0 }
		mode == 1 && /^Common Name,/ { mode = 2; next }
		mode == 2 && NF >= 5 { n++ }
		END { print n+0 }
	' "$f"
}

# Condensed client table for the menu screen; the full one lives in option 6.
parse_status_brief() {
	local f="${1:-$STATUS_FILE}" limit="${2:-4}"
	[[ -f "$f" ]] || { msg "   (no status file yet)"; return; }
	awk -F, -v lim="$limit" '
		function human(b,   u, i) {
			split("B KiB MiB GiB TiB", u, " ")
			i = 1
			while (b >= 1024 && i < 5) { b /= 1024; i++ }
			return sprintf("%.1f %s", b, u[i])
		}
		function row(cn, ra, vip, rx, tx) {
			printf "   %-16s %-21s %-11s %9s / %s\n", cn, ra, vip, rx, tx
		}
		/^HEADER,/ { next }
		/^CLIENT_LIST,/ { n++; if (n <= lim) row($2, $3, $4, human($6), human($7)); next }
		/^OpenVPN CLIENT LIST/ { mode = 1; next }
		/^ROUTING TABLE/ { mode = 0 }
		mode == 1 && /^Common Name,/ { mode = 2; next }
		mode == 2 && NF >= 5 { n++; if (n <= lim) row($1, $2, "-", human($3), human($4)) }
		END {
			if (n == 0) print "   (none connected)"
			else if (n > lim) printf "   ... and %d more\n", n - lim
		}
	' "$f"
}

# The dashboard rendered inline above the menu. Laid out in two columns, and
# the client list is capped, to keep the whole screen near 25 lines so the
# menu stays visible without scrolling on a normal terminal.
render_dashboard() {
	load_params

	local svc svc_col svc_txt ca_d srv_d ca_col srv_col active revoked
	svc="$(systemctl is-active openvpn@server 2>/dev/null || echo unknown)"
	if [[ "$svc" == "active" ]]; then
		svc_col="$GREEN"; svc_txt="active (up $(service_uptime))"
	else
		svc_col="$RED";   svc_txt="$svc"
	fi

	ca_d="$(cert_days_left "${PKI_DIR}/ca.crt")"
	srv_d="$(cert_days_left "${PKI_DIR}/issued/server.crt")"
	ca_col="$GREEN";  [[ "$ca_d"  == "n/a" ]] && ca_col="$RED";  [[ "$ca_d"  =~ ^[0-9]+$ ]] && (( ca_d  < 90 )) && ca_col="$YELLOW"
	[[ "$ca_d"  =~ ^[0-9]+$ ]] && (( ca_d  < 30 )) && ca_col="$RED"
	srv_col="$GREEN"; [[ "$srv_d" == "n/a" ]] && srv_col="$RED"; [[ "$srv_d" =~ ^[0-9]+$ ]] && (( srv_d < 90 )) && srv_col="$YELLOW"
	[[ "$srv_d" =~ ^[0-9]+$ ]] && (( srv_d < 30 )) && srv_col="$RED"

	active="$(list_valid_clients | grep -c . || true)"
	revoked="$(awk '/^R/{n++} END{print n+0}' "${PKI_DIR}/index.txt" 2>/dev/null || echo 0)"

	_drow "Endpoint"  "$(_cell "${ENDPOINT:-?}:${PORT:-?}/${PROTOCOL:-?}" 26)" \
	      "Service"   "$(_cell "$svc_txt" 24 "$svc_col")"
	_drow "Interface" "$(_cell "${NIC:-?}  (10.8.0.0/24)" 26)" \
	      "Host up"   "$(_cell "$(system_uptime)" 24)"
	_drow "Load"      "$(_cell "$(awk '{print $1", "$2", "$3}' /proc/loadavg 2>/dev/null || echo 'n/a') ($(nproc 2>/dev/null || echo '?')c)" 26)" \
	      "CPU"       "$(_cell "$(cpu_usage)" 24)"
	_drow "Memory"    "$(_cell "$(mem_summary)" 26)" \
	      "Disk /"    "$(_cell "$(disk_usage)" 24)"

	local dev rx tx
	local -a pair=()
	for dev in tun0 "${NIC:-}"; do
		[[ -z "$dev" ]] && continue
		rx="$(iface_stat "$dev" rx)"; tx="$(iface_stat "$dev" tx)"
		if [[ -n "$rx" && -n "$tx" ]]; then
			pair+=("$dev" "RX $(human_bytes "$rx") / TX $(human_bytes "$tx")")
		else
			pair+=("$dev" "(down)")
		fi
	done
	_drow "${pair[0]:-tun0}" "$(_cell "${pair[1]:-n/a}" 26)" \
	      "${pair[2]:-}"     "$(_cell "${pair[3]:-}" 24)"

	_drow "CA cert"   "$(_cell "${ca_d} days" 26 "$ca_col")" \
	      "Srv cert"  "$(_cell "${srv_d} days" 24 "$srv_col")"
	_drow "Clients"   "$(_cell "${active} active / ${revoked} revoked" 26)" \
	      "Online"    "$(_cell "$(count_online)" 24)"
}

show_menu() {
	clear 2>/dev/null || printf '\033[2J\033[H'

	msg "${BOLD}============================================================================"
	msg "                           OpenVPN Server Manager"
	msg "============================================================================${NC}"
	printf ' %-34s %-24s %s\n' "Host: $(hostname)" "OS: ${OS_ID} ${OS_VERSION}" "$(date '+%Y-%m-%d %H:%M:%S')"
	msg "$RULE"

	if is_installed; then
		render_dashboard
		msg "$RULE"
		msg " ${BOLD}Connected${NC}"
		parse_status_brief "$STATUS_FILE" 4
	else
		msg "  ${YELLOW}OpenVPN is not installed on this host yet.${NC}"
		msg "  Choose option 1 to install it."
	fi

	msg "$RULE"
	printf '  1) Install server      5) Regenerate .ovpn\n'
	printf '  2) Add user            6) Full status report\n'
	printf '  3) Revoke user         7) Service & maintenance >\n'
	printf '  4) List users          8) Uninstall\n'
	printf '  r) Refresh             0) Exit\n'
	msg "$RULE"
}

main() {
	check_root
	check_tun
	detect_os

	while :; do
		show_menu
		read -r -p "Select an option (r = refresh): " choice
		case "$choice" in
			1) do_install; pause ;;
			2) add_user; pause ;;
			3) revoke_user; pause ;;
			4) show_users; pause ;;
			5) regenerate_config; pause ;;
			6) show_status; pause ;;
			7) if require_installed; then service_menu; else pause; fi ;;
			8) do_uninstall; pause ;;
			r|R|"") ;;   # redraw; Enter alone refreshes too
			0|q|Q) msg "Bye."; exit 0 ;;
			*) err "Invalid option." ; sleep 1 ;;
		esac
	done
}

main "$@"
