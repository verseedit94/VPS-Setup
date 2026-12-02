#!/usr/bin/env bash
# =====================================================================
#  VERSEEDIT PREMIUM VPS   -   KVM • Docker • LXD • Pterodactyl
#  Credit : VERSEEDIT
#
#  verseedit    -> dashboard menu
#  vpsconnect   -> wahi VPS wapas connect (band ho to pehle start)
# =====================================================================
VERSION="2.0"
# GitHub par upload karne ke baad apna raw link yahan daal do (optional, update ke liye):
VERSE_URL=""

# ---------- colors ----------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
PURPLE='\033[0;35m'; CYAN='\033[0;36m'; WHITE='\033[1;37m'; NC='\033[0m'

# prompts keyboard se padhe, chahe script pipe se aayi ho
if [ ! -t 0 ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then exec 3</dev/tty; else exec 3<&0; fi
rd() { IFS= read -r -u 3 "$1" || eval "$1=''"; }

if [ "$(id -u)" -eq 0 ]; then SUDO_CMD=""; else SUDO_CMD="sudo"; fi

BASE="${VERSE_DIR:-/var/lib/verseedit}"
ENVF="$BASE/vps.env"; DISK="$BASE/disk.qcow2"; SEED="$BASE/seed.img"
KEY="$BASE/id_ed25519"; PIDF="$BASE/qemu.pid"; IMG="$BASE/ubuntu22.img"
IMG_URL="https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img"

ensure_base() {
  [ -d "$BASE" ] || $SUDO_CMD mkdir -p "$BASE" 2>/dev/null
  [ -w "$BASE" ] || $SUDO_CMD chown "$(id -u):$(id -g)" "$BASE" 2>/dev/null
}

clr() { [ -t 1 ] && clear; }

# ---------- effects ----------
type_effect() {
  local text="$1" delay="${2:-0.02}" i
  for (( i=0; i<${#text}; i++ )); do echo -n "${text:$i:1}"; sleep "$delay"; done
  echo ""
}
loading_bar() {
  echo -ne "${YELLOW}⏳ $1 ${NC}[          ]"; sleep 0.2
  echo -ne "\b\b\b\b\b\b\b\b\b\b\b[===       ]"; sleep 0.2
  echo -ne "\b\b\b\b\b\b\b\b\b\b\b[======    ]"; sleep 0.2
  echo -ne "\b\b\b\b\b\b\b\b\b\b\b[==========]"
  echo -e " ${GREEN}DONE!${NC}"
}

banner() {
  clr
  echo -e "${RED}==========================================================${NC}"
  echo -e "${WHITE}        [ ⚡ VERSEEDIT PREMIUM VPS DASHBOARD ⚡ ]          ${NC}"
  echo -e "${RED}==========================================================${NC}"
  echo -e "${CYAN}"
  cat <<'ART'
  █   █ █████ ████   ████ █████ █████ ████  █████ █████
  █   █ █     █   █ █     █     █     █   █   █     █
  █   █ ████  ████   ███  ████  ████  █   █   █     █
   █ █  █     █  █      █ █     █     █   █   █     █
    █   █████ █   █ ████  █████ █████ ████  █████   █
ART
  echo -e "${NC}"
  echo -e "${PURPLE}     KVM • Docker • LXD • Pterodactyl   |   by VERSEEDIT${NC}"
  echo -e "${RED}==========================================================${NC}"
}

# ---------- environment ----------
has_kvm()     { [ -e /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; }
has_systemd() { [ -d /run/systemd/system ]; }
in_container(){ [ -f /.dockerenv ] || grep -qaE 'docker|lxc|containerd|kubepods' /proc/1/cgroup 2>/dev/null; }

cg_mem_mb() { local f v; for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
  if [ -r "$f" ]; then v="$(cat "$f" 2>/dev/null)"; if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -lt 1125899906842624 ]; then echo $((v/1048576)); return; fi; fi; done; }
cg_cpus()   { if [ -r /sys/fs/cgroup/cpu.max ]; then local q p; read -r q p < /sys/fs/cgroup/cpu.max
  if [[ "$q" =~ ^[0-9]+$ ]] && [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -gt 0 ]; then echo $(( (q + p - 1) / p )); fi; fi; }

# system ke saare resources (host ke liye thoda reserve chhod kar)
calc_resources() {
  local ram cg cpu cgc free
  ram="$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)"
  cg="$(cg_mem_mb)"; [ -n "$cg" ] && [ "$cg" -lt "$ram" ] && ram="$cg"
  local reserve=$(( ram / 10 )); [ "$reserve" -lt 512 ] && reserve=512
  VM_RAM_MB=$(( ram - reserve )); [ "$VM_RAM_MB" -lt 512 ] && VM_RAM_MB=$(( ram * 3 / 4 ))
  cpu="$(nproc 2>/dev/null || echo 1)"; cgc="$(cg_cpus)"; [ -n "$cgc" ] && [ "$cgc" -lt "$cpu" ] && cpu="$cgc"
  VM_CPUS="$cpu"; [ "$VM_CPUS" -lt 1 ] && VM_CPUS=1
  free="$(df -BG --output=avail "$BASE" 2>/dev/null | tail -1 | tr -dc '0-9')"; free="${free:-0}"
  VM_DISK_GB=$(( free - 2 ))     # host ke liye 2GB reserve
}

save_env() {
  cat > "$ENVF" <<EOF
RAM_MB=$RAM_MB
CPU_CORES=$CPU_CORES
DISK_GB=$DISK_GB
USER_NAME=$USER_NAME
$(printf 'USER_PASS=%q' "$USER_PASS")
TCP_HOST_PORT=${TCP_HOST_PORT:-2222}
TCP_GUEST_PORT=${TCP_GUEST_PORT:-22}
EXTRA_PORTS="${EXTRA_PORTS:-}"
EOF
  chmod 600 "$ENVF" 2>/dev/null
}
load_env() { [ -f "$ENVF" ] || return 1; # shellcheck disable=SC1090
  . "$ENVF"; TCP_HOST_PORT="${TCP_HOST_PORT:-2222}"; TCP_GUEST_PORT="${TCP_GUEST_PORT:-22}"; }

vm_exists()  { [ -f "$ENVF" ] && [ -f "$DISK" ] && [ -f "$SEED" ]; }
is_running() { [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF" 2>/dev/null)" 2>/dev/null; }

ssh_vm() {
  load_env || return 1
  ssh -i "$KEY" -p "$TCP_HOST_PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR -o ConnectTimeout=5 -o BatchMode=yes -o IdentitiesOnly=yes "$USER_NAME@127.0.0.1" "$@"
}

# ---------- host dependencies (qemu etc.) ----------
install_deps() {
  command -v apt-get >/dev/null 2>&1 || { echo -e "${RED}❌ Sirf Debian/Ubuntu supported hai (apt-get nahi mila).${NC}"; return 1; }
  [ "$(uname -m)" = "x86_64" ] || { echo -e "${RED}❌ Abhi sirf x86_64 supported hai (tumhara: $(uname -m)).${NC}"; return 1; }
  export DEBIAN_FRONTEND=noninteractive
  $SUDO_CMD apt-get update -y >/dev/null 2>&1
  $SUDO_CMD apt-get install -y qemu-system-x86 qemu-utils cloud-image-utils genisoimage wget curl openssh-client ca-certificates >/dev/null 2>&1
  command -v qemu-system-x86_64 >/dev/null 2>&1 && command -v qemu-img >/dev/null 2>&1 || {
    echo -e "${RED}❌ QEMU install nahi hua. Internet / apt check karo.${NC}"; return 1; }
  [ -f "$KEY" ] || ssh-keygen -t ed25519 -N "" -f "$KEY" -q
  return 0
}

# host par bhi Docker / LXD / KVM / Pterodactyl-Wings support (best effort)
host_support() {
  export DEBIAN_FRONTEND=noninteractive
  if ! command -v docker >/dev/null 2>&1; then $SUDO_CMD apt-get install -y docker.io >/dev/null 2>&1; fi
  if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
    if has_systemd; then $SUDO_CMD systemctl enable --now docker >/dev/null 2>&1
    else ( nohup $SUDO_CMD dockerd >/tmp/verseedit-dockerd.log 2>&1 & ) 2>/dev/null; sleep 4; fi
  fi
  if has_systemd && ! command -v lxc >/dev/null 2>&1; then
    command -v snap >/dev/null 2>&1 || $SUDO_CMD apt-get install -y snapd >/dev/null 2>&1
    command -v snap >/dev/null 2>&1 && { $SUDO_CMD snap install lxd >/dev/null 2>&1 && $SUDO_CMD lxd init --auto >/dev/null 2>&1; }
  fi
  [ -e /dev/kvm ] && $SUDO_CMD chmod 666 /dev/kvm 2>/dev/null
  # Pterodactyl Wings tayyar (config panel se aati hai)
  $SUDO_CMD mkdir -p /etc/pterodactyl >/dev/null 2>&1
  if [ ! -x /usr/local/bin/wings ] && command -v curl >/dev/null 2>&1; then
    $SUDO_CMD curl -fsSL -o /usr/local/bin/wings "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_amd64" >/dev/null 2>&1 \
      && $SUDO_CMD chmod u+x /usr/local/bin/wings
  fi
}

status_screen() {
  echo ""
  echo -e "${WHITE}  HOST STATUS${NC}"
  if has_kvm; then echo -e "  ${GREEN}✅ KVM     : ON (/dev/kvm mila - full speed)${NC}"
  else echo -e "  ${YELLOW}⚠️  KVM     : NAHI - VPS software mode me chalega (slow). Asli VPS/dedicated server par nested virtualization ON hona chahiye.${NC}"; fi
  local n=""; [ -r /sys/module/kvm_intel/parameters/nested ] && n="$(cat /sys/module/kvm_intel/parameters/nested)"
  [ -r /sys/module/kvm_amd/parameters/nested ] && n="$(cat /sys/module/kvm_amd/parameters/nested)"
  [ -n "$n" ] && { case "$n" in Y|1) echo -e "  ${GREEN}✅ Nested  : ON (VPS ke andar bhi KVM chalega)${NC}";; *) echo -e "  ${YELLOW}⚠️  Nested  : OFF (VPS ke andar KVM nahi chalega)${NC}";; esac; }
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then echo -e "  ${GREEN}✅ Docker  : host par chal raha hai${NC}"; else echo -e "  ${YELLOW}⚠️  Docker  : host par nahi (VPS ke andar milega)${NC}"; fi
  if command -v lxc >/dev/null 2>&1 && lxc info >/dev/null 2>&1; then echo -e "  ${GREEN}✅ LXD     : host par chal raha hai${NC}"; else echo -e "  ${YELLOW}⚠️  LXD     : host par nahi (VPS ke andar milega)${NC}"; fi
  [ -x /usr/local/bin/wings ] && echo -e "  ${GREEN}✅ Wings   : binary host par tayyar${NC}"
  in_container && echo -e "  ${YELLOW}⚠️  Ye machine container jaisi hai: container me KVM/LXD aam taur par nahi chalte.${NC}"
  echo ""
}

# ---------- qemu control ----------
boot_qemu() {
  load_env || return 1
  if is_running; then return 0; fi
  local fwd="hostfwd=tcp::${TCP_HOST_PORT}-:${TCP_GUEST_PORT}" p
  for p in ${EXTRA_PORTS//,/ }; do fwd="$fwd,hostfwd=tcp::${p%%:*}-:${p##*:}"; done
  local try accel cpu
  for try in kvm tcg; do
    if [ "$try" = "kvm" ]; then has_kvm || continue; accel="kvm"; cpu="host"; else accel="tcg,thread=multi"; cpu="max"; fi
    rm -f "$PIDF"
    if qemu-system-x86_64 -name verseedit-vps -machine q35 -accel "$accel" -cpu "$cpu" \
        -smp "$CPU_CORES" -m "${RAM_MB}M" \
        -drive "file=$DISK,if=virtio,format=qcow2" -drive "file=$SEED,if=virtio,format=raw" \
        -netdev "user,id=net0,$fwd" -device virtio-net-pci,netdev=net0 \
        -display none -serial "file:$BASE/console.log" -pidfile "$PIDF" -daemonize \
        -monitor "unix:$BASE/mon.sock,server,nowait" 2>"$BASE/qemu.err"; then
      MODE_USED="$try"; touch "$BASE/want"; return 0
    fi
  done
  echo -e "${RED}❌ QEMU start nahi hua. Error: $(tail -n 3 "$BASE/qemu.err" 2>/dev/null)${NC}"
  return 1
}

stop_qemu() {
  local i=0; rm -f "$BASE/want"
  is_running || { rm -f "$PIDF"; return 0; }
  ssh_vm 'sudo systemctl poweroff' >/dev/null 2>&1
  while [ "$i" -lt 25 ] && is_running; do sleep 1; i=$((i+1)); done
  is_running && { kill "$(cat "$PIDF")" 2>/dev/null; sleep 2; }
  is_running && kill -9 "$(cat "$PIDF")" 2>/dev/null
  rm -f "$PIDF" "$BASE/mon.sock"
}

wait_ssh() {
  local t="${1:-900}" i=0
  echo -e "${YELLOW}⏳ VPS boot ho raha hai, SSH ka wait... (pehli baar kuch minute lag sakte hain)${NC}"
  while [ "$i" -lt "$t" ]; do
    ssh_vm true >/dev/null 2>&1 && return 0
    is_running || { echo -e "${RED}❌ VPS band ho gaya. Log: $BASE/console.log${NC}"; return 1; }
    sleep 3; i=$((i+3))
  done
  echo -e "${RED}❌ SSH $t sec me nahi aaya. Log: $BASE/console.log${NC}"; return 1
}

# ---------- info box ----------
info_box() {
  load_env || return 1
  echo -e "${GREEN}==========================================================${NC}"
  echo -e "🎉        VERSEEDIT VPS - NETWORK ACTIVE ${MODE_USED:+(${MODE_USED^^})}"
  echo -e "${GREEN}==========================================================${NC}"
  echo -e "${WHITE}👤 Username : ${CYAN}${USER_NAME}${NC}"
  echo -e "${WHITE}🔑 Password : ${CYAN}${USER_PASS}${NC}   (jo tumne set kiya)"
  echo -e "${WHITE}⚙️  Resources: ${CYAN}${RAM_MB} MB RAM | ${CPU_CORES} Cores | ${DISK_GB} GB SSD${NC}"
  echo -e "${WHITE}🚀 Port Rule : ${YELLOW}Host ${TCP_HOST_PORT} -> VM ${TCP_GUEST_PORT}${EXTRA_PORTS:+  | extra: $EXTRA_PORTS}${NC}"
  echo -e "${RED}----------------------------------------------------------${NC}"
  echo -e "${WHITE}👉 Wapas connect : ${CYAN}vpsconnect${WHITE}   (ya: verseedit)${NC}"
  echo -e "${WHITE}👉 SSH           : ssh ${USER_NAME}@localhost -p ${TCP_HOST_PORT}${NC}"
  echo -e "${WHITE}🐳 Docker • 📦 LXD • 🦅 Pterodactyl Wings • 🖥️  KVM tools VPS me tayyar${NC}"
  echo -e "${GREEN}==========================================================${NC}"
  echo -e "${PURPLE}                    Credit : VERSEEDIT${NC}"
  echo ""
}

connect_ssh() {
  load_env || return 1
  echo -e "${CYAN}🔌 VERSEEDIT VPS me ja rahe hain... (bahar aane ke liye: exit)${NC}"
  ssh -t -i "$KEY" -p "$TCP_HOST_PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR -o IdentitiesOnly=yes "$USER_NAME@127.0.0.1"
}

ask_password() {
  local p1 p2
  while true; do
    echo -ne "${BLUE}🔑 VPS ke root user ka PASSWORD set karo (min 8 akshar): ${NC}"
    IFS= read -r -s -u 3 p1 || { echo; return 1; }; echo
    if [ "${#p1}" -lt 8 ]; then echo -e "${RED}❌ Kam se kam 8 akshar chahiye (root SSH internet par khula ho sakta hai).${NC}"; continue; fi
    echo -ne "${BLUE}🔑 Password dobara likho: ${NC}"
    IFS= read -r -s -u 3 p2 || { echo; return 1; }; echo
    [ "$p1" = "$p2" ] && break
    echo -e "${RED}❌ Dono password alag hain, dobara try karo.${NC}"
  done
  USER_PASS="$p1"
}

# ================= 1) CREATE (kuch bhi nahi poochta) =================
create_vps() {
  ensure_base
  banner
  if vm_exists; then
    echo -e "${YELLOW}⚠️  VERSEEDIT VPS pehle se bana hua hai.${NC}"
    echo -e "${WHITE}   Wahi VPS wapas lene ke liye [2] Restart ya command:  ${CYAN}vpsconnect${NC}"
    echo -e "${WHITE}   Naya banane ke liye pehle [4] Remove dabao.${NC}"
    return 1
  fi
  echo -e "${WHITE}⚙️  VPS auto-config: system ki poori RAM / CPU / SSD use hogi (sirf password poochega)${NC}\n"
  loading_bar "Installing core dependencies"
  install_deps || return 1
  host_support >/dev/null 2>&1

  if [ ! -s "$IMG" ]; then
    echo -e "${YELLOW}📥 Ubuntu 22.04 cloud image download ho rahi hai (ek hi baar)...${NC}"
    wget -q --show-progress "$IMG_URL" -O "$IMG.part" && mv "$IMG.part" "$IMG" \
      || { rm -f "$IMG.part"; echo -e "${RED}❌ Image download fail. Internet check karo.${NC}"; return 1; }
  else echo -e "${GREEN}✅ Ubuntu image cache mili.${NC}"; fi

  calc_resources
  if [ "$VM_DISK_GB" -lt 8 ]; then
    echo -e "${RED}❌ Disk space kam hai (free: ~$((VM_DISK_GB+2)) GB). Kam se kam 10 GB free chahiye.${NC}"; return 1; fi
  RAM_MB="$VM_RAM_MB"; CPU_CORES="$VM_CPUS"; DISK_GB="$VM_DISK_GB"
  USER_NAME="root"
  echo -e "${WHITE}👤 Username : ${CYAN}root${NC}\n"
  ask_password || { echo -e "${RED}❌ Password nahi mila, cancel.${NC}"; return 1; }
  TCP_HOST_PORT=2222; TCP_GUEST_PORT=22; EXTRA_PORTS=""
  while (exec 9<>/dev/tcp/127.0.0.1/"$TCP_HOST_PORT") 2>/dev/null; do TCP_HOST_PORT=$((TCP_HOST_PORT+1)); done

  loading_bar "Generating Cloud-Init Matrix"
  cat > "$BASE/user-data" <<EOF
#cloud-config
hostname: verseedit-vps
manage_etc_hosts: true
disable_root: false
ssh_pwauth: true
chpasswd:
  list: |
    root:${USER_PASS}
  expire: false
users:
  - default
  - name: root
    ssh_authorized_keys:
      - $(cat "$KEY.pub")
write_files:
  - path: /etc/ssh/sshd_config.d/00-verseedit.conf
    content: |
      PermitRootLogin yes
      PasswordAuthentication yes
  - path: /etc/motd
    content: |
      ==============================================
        VERSEEDIT VPS  -  KVM | Docker | LXD | Ptero
        Credit: VERSEEDIT
      ==============================================
package_update: true
packages:
  - docker.io
  - qemu-system-x86
  - qemu-utils
  - libvirt-daemon-system
  - libvirt-clients
  - bridge-utils
  - cpu-checker
  - curl
  - wget
  - git
  - tar
  - unzip
  - ca-certificates
  - qemu-guest-agent
runcmd:
  - "systemctl restart ssh || systemctl restart sshd || true"
  - "systemctl enable --now docker"
  - "snap install lxd || true"
  - "lxd init --auto || true"
  - "mkdir -p /etc/pterodactyl /var/run/wings"
  - "curl -fsSL -o /usr/local/bin/wings https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_amd64 || true"
  - "chmod u+x /usr/local/bin/wings || true"
  - "touch /etc/verseedit-ready"
EOF
  printf 'instance-id: verseedit-%s\nlocal-hostname: verseedit-vps\n' "$(date +%s)" > "$BASE/meta-data"
  if command -v cloud-localds >/dev/null 2>&1; then
    cloud-localds "$SEED" "$BASE/user-data" "$BASE/meta-data" >/dev/null 2>&1
  fi
  [ -s "$SEED" ] || { echo -e "${RED}❌ cloud-init seed nahi bana (cloud-image-utils?).${NC}"; return 1; }

  loading_bar "Expanding Server Hard Disk Allocation (${DISK_GB} GB)"
  qemu-img create -f qcow2 -F qcow2 -b "$IMG" "$DISK" "${DISK_GB}G" >/dev/null 2>&1 \
    || { echo -e "${RED}❌ Disk image nahi bani.${NC}"; return 1; }
  save_env

  type_effect "⚡ VERSEEDIT SYSTEM SYNCHRONIZED! VPS BOOT HO RAHA HAI..." 0.02
  boot_qemu || return 1
  info_box
  has_kvm || echo -e "${YELLOW}⚠️  KVM nahi mila, isliye VPS software mode me chal raha hai (slow). Docker/LXD phir bhi chalenge.${NC}\n"
  echo -e "${YELLOW}ℹ️  Docker, LXD aur Wings VPS ke andar background me install ho rahe hain (2-10 min).${NC}\n"
  if wait_ssh 900; then connect_ssh; else echo -e "${YELLOW}Thodi der baad likho: vpsconnect${NC}"; fi
}

# ================= 2) RESTART (wahi VPS wapas) =================
restart_vps() {
  banner
  if ! vm_exists; then
    echo -e "${RED}❌ Koi VPS bana hua nahi hai! Pehle [1] Create dabao.${NC}"; return 1; fi
  ensure_base; command -v qemu-system-x86_64 >/dev/null 2>&1 || install_deps || return 1
  echo -e "${GREEN}🔄 Wahi VERSEEDIT VPS restart ho raha hai (data safe rahega)...${NC}"
  stop_qemu
  boot_qemu || return 1
  info_box
  wait_ssh 900 && connect_ssh
}

# ================= vpsconnect =================
vpsconnect() {
  if ! vm_exists; then echo -e "${RED}❌ Koi VERSEEDIT VPS nahi mila. Pehle 'verseedit' chalao -> [1] Create.${NC}"; return 1; fi
  command -v qemu-system-x86_64 >/dev/null 2>&1 || install_deps || return 1
  if is_running; then echo -e "${GREEN}✅ VPS pehle se chal raha hai.${NC}"
  else echo -e "${YELLOW}↻ VPS band tha, wahi VPS wapas start kar rahe hain...${NC}"; boot_qemu || return 1; fi
  wait_ssh 900 && { info_box; connect_ssh; }
}

# ================= 3) PORT RULES =================
configure_tcp() {
  banner
  if ! load_env; then echo -e "${RED}❌ Pehle VPS banao [1].${NC}"; return 1; fi
  echo -e "${WHITE}🔄⚙️  CUSTOM TCP PORT FORWARDING${NC}\n"
  echo -e "SSH Host Port : ${CYAN}${TCP_HOST_PORT}${NC} -> VM ${CYAN}${TCP_GUEST_PORT}${NC}"
  echo -e "Extra rules   : ${CYAN}${EXTRA_PORTS:-none}${NC}\n"
  echo -ne "${BLUE}🔹 NEW SSH Host Port [${TCP_HOST_PORT}]: ${NC}"; local a; rd a
  [[ "$a" =~ ^[0-9]+$ ]] && TCP_HOST_PORT="$a"
  echo -ne "${BLUE}🔹 Extra host:guest ports (jaise 25565:25565,8080:80) [Enter = same]: ${NC}"; rd a
  if [ -n "$a" ]; then
    local ok=1 p; for p in ${a//,/ }; do [[ "$p" =~ ^[0-9]+:[0-9]+$ ]] || ok=0; done
    [ "$ok" = 1 ] && EXTRA_PORTS="$a" || echo -e "${RED}❌ Format galat, extra rules change nahi hue.${NC}"
  fi
  save_env
  echo -e "\n${GREEN}✅ Rules save ho gaye. Lagne ke liye [2] Restart dabao.${NC}"
}

# ================= 4) REMOVE =================
clean_vps() {
  banner
  echo -e "${RED}⚠️  VPS aur uska poora data hamesha ke liye delete hoga.${NC}"
  echo -ne "${WHITE}Confirm karne ke liye ${CYAN}DELETE${WHITE} likho: ${NC}"; local a; rd a
  [ "$a" = "DELETE" ] || { echo -e "${YELLOW}Cancel.${NC}"; return 1; }
  stop_qemu
  rm -f "$ENVF" "$DISK" "$SEED" "$BASE/user-data" "$BASE/meta-data" "$BASE/console.log" "$BASE/qemu.err" "$BASE/want"
  echo -e "${GREEN}✅ VERSEEDIT VPS delete ho gaya. (Ubuntu image cache rakhi gayi, dobara jaldi banega.)${NC}"
}

# ================= 5) web link (sshx, optional) =================
web_link() {
  banner
  echo -e "${YELLOW}ℹ️  Ye option sshx.io ki script download karke chalata hai (third-party).${NC}"
  echo -ne "${WHITE}Chalaun? [y/N]: ${NC}"; local a; rd a
  case "$a" in y|Y) ;; *) return 0;; esac
  local log; log="$(mktemp)"
  ( curl -sSf https://sshx.io/get | sh -s run > "$log" 2>&1 & )
  sleep 8
  local url; url="$(grep -o 'https://sshx.io/s/[a-zA-Z0-9#_-]*' "$log" | head -n 1)"; rm -f "$log"
  if [ -n "$url" ]; then echo -e "${GREEN}👉 $url 👈${NC}   (browser me kholo - ye HOST ka terminal hai)"
  else echo -e "${RED}⚠️ sshx link nahi mila (network band ho sakta hai).${NC}"; fi
}

# ================= 6) host status/support =================
host_screen() {
  banner
  loading_bar "Host support setup (Docker / LXD / KVM / Wings)"
  install_deps >/dev/null 2>&1; host_support >/dev/null 2>&1
  status_screen
}

# ---------- install commands ----------
install_self() {
  local src="$0"
  if [ ! -f "$src" ] || [ "$(readlink -f "$src" 2>/dev/null)" = "/usr/local/bin/verseedit" ]; then return 0; fi
  $SUDO_CMD install -m 0755 "$src" /usr/local/bin/verseedit 2>/dev/null || return 0
  for c in vpsconnect vpsback; do
    printf '#!/bin/sh\nexec /usr/local/bin/verseedit --connect "$@"\n' | $SUDO_CMD tee /usr/local/bin/$c >/dev/null
    $SUDO_CMD chmod 0755 /usr/local/bin/$c
  done
  printf '%s\n' '[ -t 1 ] && [ -f /var/lib/verseedit/want ] && ! pgrep -f "name verseedit-vps" >/dev/null 2>&1 && echo "VERSEEDIT: VPS band hai. Wapas laane ke liye likho:  vpsconnect"' \
    | $SUDO_CMD tee /etc/profile.d/verseedit.sh >/dev/null 2>&1
  if has_systemd; then
    $SUDO_CMD tee /etc/systemd/system/verseedit.service >/dev/null <<'EOF'
[Unit]
Description=VERSEEDIT VPS autostart
After=network-online.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/verseedit --autostart
ExecStop=/usr/local/bin/verseedit --stop
[Install]
WantedBy=multi-user.target
EOF
    $SUDO_CMD systemctl daemon-reload >/dev/null 2>&1; $SUDO_CMD systemctl enable verseedit.service >/dev/null 2>&1
  fi
}

# ---------- menu ----------
show_menu() {
  while true; do
    banner
    echo ""
    echo -e "${YELLOW}👉 SELECT AN OPTION FROM LIST:${NC}"
    if vm_exists; then
      if is_running; then echo -e "   ${GREEN}● VPS running${NC}"; else echo -e "   ${RED}● VPS stopped${NC} (restart / vpsconnect se wapas aayega)"; fi
    else echo -e "   ${YELLOW}● Abhi koi VPS nahi hai${NC}"; fi
    echo ""
    echo -e "  ${CYAN}[1]${NC} Create & Boot New VPS  (root + password, poora RAM/CPU/SSD)"
    echo -e "  ${CYAN}[2]${NC} Restart VPS            (wahi VPS wapas connect)"
    echo -e "  ${CYAN}[3]${NC} Modify TCP Port Forward Rules"
    echo -e "  ${CYAN}[4]${NC} Remove VPS"
    echo -e "  ${CYAN}[5]${NC} Web access link (sshx)"
    echo -e "  ${CYAN}[6]${NC} Host support + status (Docker / LXD / KVM / Ptero)"
    echo -e "  ${CYAN}[7]${NC} Exit"
    echo ""
    echo -e "${RED}==========================================================${NC}"
    echo -ne "${WHITE}🔹 Enter Choice [1-7]: ${NC}"; local c; rd c
    case "$c" in
      1) create_vps;;
      2) restart_vps;;
      3) configure_tcp;;
      4) clean_vps;;
      5) web_link;;
      6) host_screen;;
      7|q|Q) echo -e "${PURPLE}Credit : VERSEEDIT${NC}"; exit 0;;
      *) echo -e "${RED}❌ Invalid Choice! 1-7 chuno.${NC}";;
    esac
    echo ""; echo -ne "${WHITE}Enter dabao menu par wapas jaane ke liye...${NC}"; rd c
  done
}

ensure_base
case "${1:-}" in
  --connect|connect|vpsconnect) vpsconnect;;
  --autostart)  [ -f "$BASE/want" ] && vm_exists && boot_qemu;;
  --stop)       stop_qemu;;
  --status)     banner; status_screen;;
  --version)    echo "verseedit $VERSION";;
  *)            install_self; show_menu;;
esac
