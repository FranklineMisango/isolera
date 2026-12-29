# CLI subcommand implementations for tools/lab-vm.sh.
# Sourced by tools/lab-vm.sh; do not execute directly.

ensure_vm_rust() {
    vm_ssh 'export PATH="$HOME/.cargo/bin:$PATH"
        if ! command -v cargo >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive apt-get update -qq
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gcc libc6-dev curl
            curl --proto "=https" --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
        fi'
}

sync_source_to_vm() {
    tar -C "$ROOT_DIR" -cf - Cargo.toml Cargo.lock src examples tests \
        | vm_ssh "rm -rf /root/isolera-src && mkdir -p /root/isolera-src && tar -C /root/isolera-src -xf -"
}

cmd_define() {
    ensure_domain
    log "state: $(domain_state) — start from virt-manager or run: tools/lab-vm.sh up"
}

cmd_up() {
    ensure_domain
    if is_running; then
        log "VM '$VM_NAME' is already running ($(vm_ip || echo 'no IP yet'))"
        return 0
    fi
    log "starting '$VM_NAME' via libvirt"
    vsh start "$VM_NAME" >/dev/null
    wait_for_ssh
}

cmd_sync() {
    is_running || die "VM is not running; start it in virt-manager or run: tools/lab-vm.sh up"

    local profile="release"
    local cargo_args=(--release)
    if [ "${1:-}" = "--debug" ]; then
        profile="debug"
        cargo_args=()
    fi

    if command -v cargo >/dev/null 2>&1; then
        log "building isolera on host ($profile)"
        (cd "$ROOT_DIR" && cargo build ${cargo_args[@]+"${cargo_args[@]}"})
        local bin="$ROOT_DIR/target/$profile/isolera"
        [ -x "$bin" ] || die "binary not found at $bin"
        log "copying binary into VM"
        vm_scp "$bin" /usr/local/bin/isolera
    else
        log "cargo not found on host; syncing source and building inside VM ($profile)"
        sync_source_to_vm
        ensure_vm_rust
        local build_flag=""
        [ "$profile" = "release" ] && build_flag="--release"
        vm_ssh "export PATH=\"\$HOME/.cargo/bin:\$PATH\" && \
            cd /root/isolera-src && cargo build ${build_flag} && \
            install -m 0755 target/$profile/isolera /usr/local/bin/isolera"
    fi

    log "copying lab config and harness into VM"
    vm_scp "$CONFIG_SRC" /etc/isolera.toml
    vm_scp "$ROOT_DIR/tools/cyclictest-harness.sh" /usr/local/sbin/cyclictest-harness.sh
    vm_ssh "chmod 0755 /usr/local/bin/isolera /usr/local/sbin/cyclictest-harness.sh"
    log "synced: /usr/local/bin/isolera + /etc/isolera.toml"
}

cmd_test() {
    if command -v cargo >/dev/null 2>&1; then
        log "running cargo test on host"
        (cd "$ROOT_DIR" && cargo test "$@")
        return
    fi
    is_running || die "cargo not found on host and VM is stopped; start VM with: tools/lab-vm.sh up"
    log "running cargo test inside VM"
    sync_source_to_vm
    ensure_vm_rust
    local extra="$*"
    vm_ssh "export PATH=\"\$HOME/.cargo/bin:\$PATH\" && cd /root/isolera-src && cargo test ${extra}"
}

cmd_ssh() {
    is_running || die "VM is not running; start it in virt-manager or run: tools/lab-vm.sh up"
    vm_ssh "$@"
}

cmd_demo() {
    is_running || die "VM is not running; start it in virt-manager or run: tools/lab-vm.sh up"
    if ! vm_ssh "test -x /usr/local/bin/isolera" 2>/dev/null; then
        cmd_sync
    fi
    log "=== isolera audit ==="
    vm_ssh "isolera --config /etc/isolera.toml audit"
    log "=== isolera plan ==="
    vm_ssh "isolera --config /etc/isolera.toml plan"
    log "=== isolera apply --dry-run ==="
    vm_ssh "isolera --config /etc/isolera.toml apply --dry-run"
}

cmd_status() {
    if ! domain_exists; then
        log "domain '$VM_NAME' is not defined in $URI (run: tools/lab-vm.sh define)"
        return 0
    fi
    local state ip
    state=$(domain_state)
    ip=$(vm_ip)
    log "domain: $VM_NAME ($URI)"
    log "state:  $state"
    if [ -n "$ip" ]; then
        log "ip:     $ip (ssh via: tools/lab-vm.sh ssh)"
    fi
}

cmd_down() {
    if ! domain_exists; then
        log "domain '$VM_NAME' is not defined"
        return 0
    fi
    if ! is_running; then
        log "VM '$VM_NAME' is already stopped"
        return 0
    fi
    log "shutting down '$VM_NAME'"
    vsh shutdown "$VM_NAME" >/dev/null 2>&1 || true
    local tries=20
    while [ "$tries" -gt 0 ] && is_running; do
        tries=$((tries - 1))
        sleep 1
    done
    if is_running; then
        log "forcing power off"
        vsh destroy "$VM_NAME" >/dev/null 2>&1 || true
    fi
    log "stopped"
}

cmd_reset() {
    cmd_down
    if vol_exists "$NODE_VOL"; then
        vsh vol-delete --pool "$POOL" "$NODE_VOL" >/dev/null
        log "removed overlay volume $NODE_VOL (base volume $BASE_VOL kept)"
    fi
    ensure_volumes
    log "recreated fresh overlay volume $NODE_VOL"
}

cmd_clean() {
    cmd_down
    if domain_exists; then
        vsh undefine "$VM_NAME" >/dev/null
        log "undefined domain '$VM_NAME'"
    fi
    local vol
    for vol in "$NODE_VOL" "$SEED_VOL" "$BASE_VOL"; do
        if vol_exists "$vol"; then
            vsh vol-delete --pool "$POOL" "$vol" >/dev/null
            log "deleted volume $vol"
        fi
    done
    rm -rf "$LAB_DIR"
    log "removed $LAB_DIR"
}
