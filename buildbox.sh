#!/bin/bash
# Build a new Chassis base box. Run this on the host computer and not inside the
# virtual machine. It only builds the box: use release-box.sh to publish it.
#
# Usage: bash buildbox.sh BOX_FILE
#   e.g. bash buildbox.sh chassis.box
#
# Run this from a fresh clone of Chassis with `_mode: base` set in config.yaml, so
# nothing from your own sites ends up in the box.

set -euo pipefail

fail() {
	echo "Error: $*" >&2
	exit 1
}

[ $# -eq 1 ] || fail "usage: bash buildbox.sh BOX_FILE"
[ ! -e "$1" ] || fail "$1 already exists."
BOX_FILE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")"

# Only build from a clean copy, as the box is made from whatever is in the VM.
grep -qE '^_mode: *base *$' config.yaml || fail "set '_mode: base' in config.yaml first."
for CONFIG in content/config.yaml content/config.local.yaml; do
	[ ! -e "$CONFIG" ] || fail "$CONFIG would change the box. Use a fresh clone of Chassis."
done
STATUS=$(vagrant status --machine-readable)
grep -q ',state,not_created' <<< "$STATUS" || fail "this copy of Chassis already has a VM. Use a fresh clone of Chassis."

LOG=$(mktemp)
SSH_CONFIG=$(mktemp)
trap 'rm -f "$LOG" "$SSH_CONFIG"' EXIT

echo "Building the VM..."
vagrant up --provider virtualbox 2>&1 | tee "$LOG"
# Vagrant reports success even when Puppet fails, so check the output as well.
! grep -q 'Error: ' "$LOG" || fail "provisioning failed. See the errors above."

vagrant ssh-config > "$SSH_CONFIG"
in_vm() {
	ssh -n -F "$SSH_CONFIG" default "$1"
}

echo "Checking the VM..."
PHP_VERSION=$(sed -nE 's/^php: *([0-9.]+).*/\1/p' config.yaml)
in_vm "php -r 'echo PHP_VERSION;'" | grep -q "^${PHP_VERSION//./\\.}" || fail "the VM isn't using PHP $PHP_VERSION."
PHP_SERVICE="php$(cut -d . -f 1,2 <<< "$PHP_VERSION")-fpm"
in_vm "systemctl is-active nginx mysql $PHP_SERVICE" || fail "a service isn't running."
in_vm "curl -fsS -o /dev/null -H 'Host: vagrant.local' http://localhost/" || fail "the site doesn't load."

echo "Cleaning up the VM..."
in_vm "sudo apt-get update"
in_vm "sudo rm -f /etc/chassis-provisioned /etc/chassis-updated"
in_vm "wp db drop --yes"
in_vm "sudo sh /vagrant/cleanup.sh"
in_vm "sudo sh -c 'rm -f /var/log/php/* /var/log/nginx/*'"
in_vm "sudo sh /vagrant/minimise.sh"

echo "Packaging the box..."
vagrant halt
vagrant package --output "$BOX_FILE"
echo "Built $BOX_FILE"
