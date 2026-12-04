#!/bin/bash
#
# Optional macOS system hardening. Run with sudo, separately from install.sh:
#
#   sudo ./macos-harden.sh
#
# Idempotent. None of these is destructive, but they touch system prefs —
# review the contents before running on a machine you didn't set up yourself.
#
set -euo pipefail

if [[ "$(uname)" != "Darwin" ]]; then
  echo "macOS only." >&2
  exit 1
fi

if [[ $EUID -ne 0 ]]; then
  echo "Re-run with sudo." >&2
  exit 1
fi

echo "== Firewall: on, stealth mode on, block unsigned/auto-allow off =="
/usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on
/usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode on
/usr/libexec/ApplicationFirewall/socketfilterfw --setallowsigned off
/usr/libexec/ApplicationFirewall/socketfilterfw --setallowsignedapp off
# Print the result: an MDM profile (e.g. Jamf) can silently override these.
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate

echo "== Screensaver: require password immediately =="
# Apply to the calling user (sudo's caller), not root.
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(dscl . -read "/Users/$TARGET_USER" NFSHomeDirectory | awk '{print $2}')"
sudo -u "$TARGET_USER" defaults write com.apple.screensaver askForPassword -int 1
sudo -u "$TARGET_USER" defaults write com.apple.screensaver askForPasswordDelay -int 0

echo "== Disable Power Nap (no background network while asleep) =="
pmset -a powernap 0 || true

echo "== Disable Wake for network access =="
pmset -a womp 0 || true

echo "== Disable the Guest account =="
sysadminctl -guestAccount off

echo "== Touch ID for sudo (a password prompt then stands out as suspicious) =="
if [[ -f /etc/pam.d/sudo_local ]]; then
  echo "  /etc/pam.d/sudo_local already exists; left alone."
else
  sed -e 's/^#auth/auth/' /etc/pam.d/sudo_local.template > /etc/pam.d/sudo_local
  echo "  enabled."
fi

echo "== OrbStack: keep container ports off the local network =="
if command -v orb >/dev/null 2>&1; then
  sudo -u "$TARGET_USER" orb config set docker.expose_ports_to_lan false || true
  sudo -u "$TARGET_USER" orb config set machines.expose_ports_to_lan false || true
else
  echo "  OrbStack not installed; skipped."
fi

echo "== Finder: show file extensions, hidden files, full POSIX path in title =="
sudo -u "$TARGET_USER" defaults write NSGlobalDomain AppleShowAllExtensions -bool true
sudo -u "$TARGET_USER" defaults write com.apple.finder AppleShowAllFiles -bool true
sudo -u "$TARGET_USER" defaults write com.apple.finder _FXShowPosixPathInTitle -bool true
sudo -u "$TARGET_USER" defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false
sudo -u "$TARGET_USER" defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false

echo "== Gatekeeper: verify enabled =="
spctl --status || true

echo "== FileVault status (enable manually via System Settings if Off) =="
fdesetup status || true

echo "== Check: SSH private keys without a passphrase (any process running as you can copy these) =="
for key in "$TARGET_HOME"/.ssh/id_*; do
  [[ -f "$key" && "$key" != *.pub && "$key" != *_sk* ]] || continue
  if ssh-keygen -y -P "" -f "$key" >/dev/null 2>&1; then
    echo "  WARNING: $key has no passphrase. Fix: ssh-keygen -p -f $key"
  fi
done

echo "== Check: services listening on all network interfaces (reachable from your Wi-Fi) =="
lsof -nP -iTCP -sTCP:LISTEN | awk '$9 ~ /^\*:/ {print "  WARNING: " $1 " on " $9}' | sort -u
echo "  (Bind dev servers to 127.0.0.1. *:22 = Remote Login, *:5900 = Screen Sharing.)"

killall Finder >/dev/null 2>&1 || true
killall SystemUIServer >/dev/null 2>&1 || true

echo
echo "Done. Some changes take effect on next login or app restart."
echo "If FileVault is Off above, enable it in System Settings → Privacy & Security."
echo "Also install every pending update: softwareupdate --list"
