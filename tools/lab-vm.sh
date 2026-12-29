#!/usr/bin/env bash
# Libvirt (virt-manager / virsh) lab node for prototyping Isolera end-to-end.
#
# Registers a Debian 12 KVM domain (`isolera-lab-vm`) under `qemu:///system`
# with 8 vCPUs (4 cores x 2 SMT threads), real GRUB, and multi-queue virtio
# IRQs. Nothing runs outside libvirt.
#
# Usage:
#   tools/lab-vm.sh define              Download image (once) and register VM (stopped)
#   tools/lab-vm.sh up                  Start VM via libvirt and wait for SSH
#   tools/lab-vm.sh sync [--debug]      Build isolera and install binary + lab config into VM
#   tools/lab-vm.sh test                Run `cargo test` (on host if available, else inside VM)
#   tools/lab-vm.sh ssh [command...]    Open an SSH shell or run a command in the VM
#   tools/lab-vm.sh demo                Run audit + plan + apply --dry-run in the VM
#   tools/lab-vm.sh status              Show libvirt state and IP address
#   tools/lab-vm.sh down                Shut down the VM cleanly
#   tools/lab-vm.sh reset               Wipe overlay volume (keeps cached base volume)
#   tools/lab-vm.sh clean               Undefine VM and remove all lab volumes and .lab/
#
# Environment overrides:
#   LAB_URI, LAB_POOL, LAB_NET, LAB_NAME, LAB_RAM_MB, LAB_ROOT_PASSWORD, LAB_DIR
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "$0")/.." && pwd)
LAB_SCRIPT_DIR="$ROOT_DIR/tools/lab"

# shellcheck source=tools/lab/common.sh
. "$LAB_SCRIPT_DIR/common.sh"
# shellcheck source=tools/lab/provision.sh
. "$LAB_SCRIPT_DIR/provision.sh"
# shellcheck source=tools/lab/actions.sh
. "$LAB_SCRIPT_DIR/actions.sh"

usage() {
    sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
    define) shift; cmd_define "$@" ;;
    up) shift; cmd_up "$@" ;;
    sync) shift; cmd_sync "$@" ;;
    test) shift; cmd_test "$@" ;;
    ssh) shift; cmd_ssh "$@" ;;
    demo) shift; cmd_demo "$@" ;;
    status) shift; cmd_status "$@" ;;
    down) shift; cmd_down "$@" ;;
    reset) shift; cmd_reset "$@" ;;
    clean) shift; cmd_clean "$@" ;;
    -h|--help|"") usage ;;
    *) die "unknown command: $1 (try --help)" ;;
esac
