#!/usr/bin/env bash
# Create the runtime VM on the workstation. Run on the HOST, not the guest.
#
# Why a VM and not just a container/user: OpenHands needs the Docker socket,
# root-equivalent on whatever host holds it. That host must not be the one with
# your source tree and SSH keys. The VM boundary caps the blast radius.
#
# "No hardware changes" — this is software. 7950X = 16C/96GB; overnight,
# inference uses ~25GB and ~16 threads, so 8 vCPU / 32GB here leaves headroom.
# They contend on CPU during active decode — fine for an unattended batch.
set -euo pipefail

VM=agent-vm; RAM=32768; VCPUS=8
DISK=/var/lib/libvirt/images/${VM}.qcow2; DISK_GB=80
BASE=${BASE:-/var/lib/libvirt/images/debian-13-generic-amd64.qcow2}

[[ -f "$BASE" ]] || { echo "fetch a Debian 13 cloud image to $BASE first"; exit 1; }
sudo qemu-img create -f qcow2 -F qcow2 -b "$BASE" "$DISK" "${DISK_GB}G"
sudo virt-install --name "$VM" --memory "$RAM" --vcpus "$VCPUS" \
  --cpu host-passthrough \
  --disk path="$DISK",format=qcow2,bus=virtio \
  --os-variant debian12 --network network=default,model=virtio \
  --graphics none --noautoconsole \
  --cloud-init user-data=./cloud-init.user-data --import
echo "provisioned. give it a static lease matching from= in authorized_keys."
echo "then: virsh autostart ${VM}"