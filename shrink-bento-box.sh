#!/bin/bash
# Make a smaller copy of a Bento box, so it fits under GitHub's 2 GiB limit for
# release files. It clears unused disk space and doesn't change any packages.
# Run this on the host computer and not inside a virtual machine.
#
# Usage: bash shrink-bento-box.sh BOX OUTPUT_FILE
#   BOX is a box file or a URL. Use one that matches your computer: arm64 boxes
#   need an Apple Silicon Mac and amd64 boxes need an Intel or AMD computer.
#
# This needs about 40 GB of free disk space while it runs.

set -euo pipefail

fail() {
	echo "Error: $*" >&2
	exit 1
}

[ $# -eq 2 ] || fail "usage: bash shrink-bento-box.sh BOX OUTPUT_FILE"
BOX="$1"
[ ! -e "$2" ] || fail "$2 already exists."
OUTPUT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
MINIMISE="$(cd "$(dirname "$0")" && pwd)/minimise.sh"
[ -f "$MINIMISE" ] || fail "minimise.sh needs to be in the same folder as this script."
! grep -q '/tmp/whitespace' "$MINIMISE" || fail "this minimise.sh is too old to work on Ubuntu 26.04."
if [[ "$BOX" != http*://* ]]; then
	[ -f "$BOX" ] || fail "$BOX doesn't exist."
	BOX="$(cd "$(dirname "$BOX")" && pwd)/$(basename "$BOX")"
fi

# Stop a Mac going to sleep, as that disconnects the VM.
if command -v caffeinate > /dev/null; then
	caffeinate -i -w $$ &
fi

# Keep the box and VM separate from everything else in Vagrant.
WORK_DIR=$(mktemp -d)
export VAGRANT_HOME="$WORK_DIR/home"
export VAGRANT_CWD="$WORK_DIR"
cleanup() {
	vagrant destroy -f > /dev/null 2>&1 || true
	rm -rf "$WORK_DIR"
}
trap cleanup EXIT

cat > "$WORK_DIR/Vagrantfile" <<'VAGRANTFILE'
Vagrant.configure("2") do |config|
  config.vm.box = "shrink-bento-box"
  config.vm.synced_folder ".", "/vagrant", disabled: true
  # Keep Vagrant's default SSH key, as the box needs it to be there.
  config.ssh.insert_key = false
end
VAGRANTFILE

if [[ "$BOX" == http*://* ]]; then
	# Vagrant can mistake a box's URL for a catalog, so download it first.
	echo "Downloading the box..."
	curl -fL --retry 3 -o "$WORK_DIR/original.box" "$BOX"
	BOX="$WORK_DIR/original.box"
fi

echo "Starting a VM from the box..."
vagrant box add --name shrink-bento-box --provider virtualbox "$BOX"
rm -f "$WORK_DIR/original.box"
vagrant up --provider virtualbox
vagrant ssh-config > "$WORK_DIR/ssh-config"
in_vm() {
	ssh -F "$WORK_DIR/ssh-config" default "$1"
}
packages() {
	in_vm "dpkg-query -W" < /dev/null
}
packages > "$WORK_DIR/before"

echo "Resetting what this boot created..."
in_vm "sudo sh -eu" <<'RESET'
journalctl --rotate --quiet
journalctl --vacuum-time=1s --quiet
find /var/log -type f \( -name '*.gz' -o -name '*.1' \) -delete
find /var/log -type f -not -path '*/journal/*' -exec truncate -s 0 {} \;
rm -f /var/lib/systemd/random-seed /home/vagrant/.bash_history /root/.bash_history
truncate -s 0 /etc/machine-id
RESET

echo "Clearing unused disk space. This can take a few minutes..."
in_vm "sudo sh -eu" < "$MINIMISE"

packages > "$WORK_DIR/after"
cmp -s "$WORK_DIR/before" "$WORK_DIR/after" || fail "the installed packages changed."

echo "Packaging the box..."
vagrant halt
vagrant package --output "$OUTPUT"

SIZE=$(wc -c < "$OUTPUT" | tr -d ' ')
echo
echo "Box:      $OUTPUT"
echo "Size:     $SIZE bytes"
echo "SHA-256:  $(shasum -a 256 "$OUTPUT" | cut -d ' ' -f 1)"
[ "$SIZE" -lt 2147483648 ] || fail "the box is still over GitHub's 2 GiB limit."
echo "Done. The packages are the same as in the original box."
