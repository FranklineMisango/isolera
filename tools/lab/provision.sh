# Image caching, cloud-init seed ISO, libvirt storage volumes, and domain setup.
# Sourced by tools/lab-vm.sh; do not execute directly.

ensure_key() {
    mkdir -p "$LAB_DIR"
    if [ ! -f "$SSH_KEY" ]; then
        require_cmd ssh-keygen
        log "generating SSH keypair ($SSH_KEY)"
        ssh-keygen -q -t ed25519 -N "" -f "$SSH_KEY" -C "isolera-lab"
    fi
}

ensure_base_image() {
    mkdir -p "$LAB_DIR"
    if [ -f "$BASE_IMG" ]; then
        return
    fi
    log "downloading Debian 12 cloud image (~350-450 MB, one-time cache)"
    local tmp="$BASE_IMG.part"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --progress-bar "$IMAGE_URL" -o "$tmp"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$tmp" "$IMAGE_URL"
    else
        die "need curl or wget to download base image"
    fi
    mv "$tmp" "$BASE_IMG"
}

ensure_seed_iso() {
    ensure_key
    if [ -f "$SEED_ISO" ]; then
        return
    fi
    local pubkey work
    pubkey=$(cat "$SSH_KEY.pub")
    work="$LAB_DIR/cidata"
    mkdir -p "$work"

    printf 'instance-id: %s-01\nlocal-hostname: %s\n' "$VM_NAME" "$VM_NAME" \
        >"$work/meta-data"

    sed -e "s|@VM_NAME@|${VM_NAME}|g" \
        -e "s|@ROOT_PASSWORD@|${ROOT_PASSWORD}|g" \
        -e "s|@PUBKEY@|${pubkey}|g" \
        "$LAB_SCRIPT_DIR/user-data.in" >"$work/user-data"

    log "building cloud-init seed ISO"
    if command -v cloud-localds >/dev/null 2>&1; then
        cloud-localds "$SEED_ISO" "$work/user-data" "$work/meta-data"
    elif command -v xorriso >/dev/null 2>&1; then
        xorriso -as genisoimage -quiet -output "$SEED_ISO" \
            -volid cidata -joliet -rock "$work/user-data" "$work/meta-data"
    elif command -v genisoimage >/dev/null 2>&1; then
        genisoimage -quiet -output "$SEED_ISO" \
            -volid cidata -joliet -rock "$work/user-data" "$work/meta-data"
    elif command -v mkisofs >/dev/null 2>&1; then
        mkisofs -quiet -output "$SEED_ISO" \
            -volid cidata -joliet -rock "$work/user-data" "$work/meta-data"
    else
        die "need cloud-localds, xorriso, genisoimage, or mkisofs to build seed ISO"
    fi
}

upload_vol() {
    local vol_name="$1" src_file="$2" fmt="$3" size
    size=$(stat -c%s "$src_file")
    log "uploading $vol_name to libvirt pool '$POOL'"
    vsh vol-create-as "$POOL" "$vol_name" "$size" --format "$fmt" >/dev/null
    vsh vol-upload --pool "$POOL" "$vol_name" "$src_file"
}

ensure_volumes() {
    ensure_base_image
    ensure_seed_iso

    vol_exists "$BASE_VOL" || upload_vol "$BASE_VOL" "$BASE_IMG" qcow2
    vol_exists "$SEED_VOL" || upload_vol "$SEED_VOL" "$SEED_ISO" raw

    if ! vol_exists "$NODE_VOL"; then
        log "creating copy-on-write overlay volume $NODE_VOL (4G, backed by $BASE_VOL)"
        vsh vol-create-as "$POOL" "$NODE_VOL" 4G \
            --format qcow2 \
            --backing-vol "$BASE_VOL" \
            --backing-vol-format qcow2 >/dev/null
    fi
}

ensure_domain() {
    require_cmd virsh
    ensure_volumes
    domain_exists && return

    local node_path seed_path xml
    node_path=$(vsh vol-path --pool "$POOL" "$NODE_VOL")
    seed_path=$(vsh vol-path --pool "$POOL" "$SEED_VOL")
    xml="$LAB_DIR/${VM_NAME}.xml"

    log "registering libvirt domain '$VM_NAME' (8 vCPUs: 4 cores x 2 threads, ${RAM_MB} MiB RAM)"
    sed -e "s|@VM_NAME@|${VM_NAME}|g" \
        -e "s|@RAM_MB@|${RAM_MB}|g" \
        -e "s|@NODE_PATH@|${node_path}|g" \
        -e "s|@SEED_PATH@|${seed_path}|g" \
        -e "s|@NET@|${NET}|g" \
        "$LAB_SCRIPT_DIR/domain.xml.in" >"$xml"

    vsh define "$xml" >/dev/null
    log "defined '$VM_NAME' in libvirt (now visible in virt-manager)"
}

wait_for_ssh() {
    log "waiting for DHCP lease and SSH ..."
    local tries=60 ip
    while [ "$tries" -gt 0 ]; do
        is_running || die "domain '$VM_NAME' stopped unexpectedly"
        ip=$(vm_ip)
        if [ -n "$ip" ] && vm_ssh "true" 2>/dev/null; then
            log "VM is ready at $ip (ssh via: tools/lab-vm.sh ssh)"
            return 0
        fi
        tries=$((tries - 1))
        sleep 1
    done
    die "timed out waiting for SSH; inspect console in virt-manager"
}
