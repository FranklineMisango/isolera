# Shared configuration, logging, and libvirt/SSH helpers for tools/lab-vm.sh.
# Sourced by tools/lab-vm.sh; do not execute directly.

LAB_DIR=${LAB_DIR:-"$ROOT_DIR/.lab"}
URI=${LAB_URI:-"qemu:///system"}
POOL=${LAB_POOL:-"default"}
NET=${LAB_NET:-"default"}
VM_NAME=${LAB_NAME:-"isolera-lab-vm"}
RAM_MB=${LAB_RAM_MB:-1536}
ROOT_PASSWORD=${LAB_ROOT_PASSWORD:-"isolera"}
IMAGE_URL=${LAB_IMAGE_URL:-"https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2"}

BASE_IMG="$LAB_DIR/base.qcow2"
SEED_ISO="$LAB_DIR/seed.iso"
SSH_KEY="$LAB_DIR/id_ed25519"
CONFIG_SRC="$ROOT_DIR/examples/lab-vm.toml"

BASE_VOL="${VM_NAME}-base.qcow2"
NODE_VOL="${VM_NAME}-node.qcow2"
SEED_VOL="${VM_NAME}-seed.iso"

log() {
    printf 'lab-vm: %s\n' "$*"
}

die() {
    printf 'lab-vm: error: %s\n' "$*" >&2
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

vsh() {
    virsh -c "$URI" "$@"
}

domain_exists() {
    vsh dominfo "$VM_NAME" >/dev/null 2>&1
}

domain_state() {
    vsh domstate "$VM_NAME" 2>/dev/null | tr -d '\r' | xargs || true
}

is_running() {
    [ "$(domain_state)" = "running" ]
}

vol_exists() {
    vsh vol-info --pool "$POOL" "$1" >/dev/null 2>&1
}

vm_ip() {
    (vsh domifaddr "$VM_NAME" 2>/dev/null || true) \
        | awk '/ipv4/ { split($4, a, "/"); print a[1]; exit }'
}

SSH_COMMON_OPTS=(
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o LogLevel=ERROR
    -o ConnectTimeout=5
)

vm_ssh() {
    local ip
    ip=$(vm_ip)
    [ -n "$ip" ] || die "VM has no IPv4 address yet; check: tools/lab-vm.sh status"
    ssh -i "$SSH_KEY" "${SSH_COMMON_OPTS[@]}" "root@${ip}" "$@"
}

vm_scp() {
    local ip
    ip=$(vm_ip)
    [ -n "$ip" ] || die "VM has no IPv4 address yet; check: tools/lab-vm.sh status"
    scp -i "$SSH_KEY" "${SSH_COMMON_OPTS[@]}" "$1" "root@${ip}:$2"
}
