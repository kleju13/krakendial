#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 kleju13 and KrakenDial contributors
# Installs KrakenDial on Linux for the user who runs it: the program in
# ~/.local/share/krakendial, a systemd user service that starts it now and at every login,
# and a menu entry that opens the settings in the browser. No root needed.
#
# From a clone with Rust installed it builds the program; anywhere else it downloads the
# latest release and checks it against its SHA-256:
#   curl -fsSL https://raw.githubusercontent.com/kleju13/krakendial/main/scripts/install.sh | sh
# Running it again updates KrakenDial and keeps the settings, faces and media.
set -eu

github=kleju13/krakendial
raw=https://raw.githubusercontent.com/$github/main
asset=krakendial-linux-x86_64
addr=http://127.0.0.1:30640

if [ "$(id -u)" = 0 ]; then
  echo "Run this as yourself, not as root: KrakenDial runs as your user." >&2
  exit 1
fi

data_home=${XDG_DATA_HOME:-$HOME/.local/share}
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
dir=$data_home/krakendial
me=$(id -u)

# The folder goes into the service and the menu entries, where these characters would mean
# something else.
case $dir in
  *[\|\&\\\"\$%\`]*)
    echo "KrakenDial cannot be installed with | & \\ \" \$ % or \` in the folder's name: $dir" >&2
    exit 1 ;;
esac

# Run from a file in a clone, not piped from curl.
repo=
if [ -f "$0" ]; then
  repo=$(cd "$(dirname "$0")/.." && pwd)
  [ -f "$repo/Cargo.toml" ] && command -v cargo >/dev/null 2>&1 || repo=
fi

fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --proto '=https' -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$2" "$1"
  else
    echo "KrakenDial needs curl or wget to download it." >&2
    return 1
  fi
}

# Whether the service answers on its port.
answers() {
  if command -v curl >/dev/null 2>&1; then
    curl -fs -o /dev/null "$addr/api/state"
  else
    wget -q -O /dev/null "$addr/api/state"
  fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' INT HUP TERM

if [ -n "$repo" ]; then
  cargo build --release --manifest-path "$repo/Cargo.toml"
  built=$repo/target/release/krakendial
  # its own target folder, if cargo is told to use another
  if [ ! -f "$built" ]; then
    target=$(cargo metadata --format-version 1 --no-deps --manifest-path "$repo/Cargo.toml" | sed -n 's/.*"target_directory":"\([^"]*\)".*/\1/p')
    built=$target/release/krakendial
  fi
  cp "$repo/assets/icon.svg" "$tmp/icon.svg"
  cp "$repo/scripts/uninstall.sh" "$tmp/uninstall.sh"
else
  if [ "$(uname -m)" != x86_64 ]; then
    echo "Releases are built for x86_64 only. On $(uname -m), build KrakenDial from a clone: ./scripts/install.sh" >&2
    exit 1
  fi
  echo "Downloading the latest KrakenDial..."
  fetch "https://github.com/$github/releases/latest/download/$asset" "$tmp/$asset"
  fetch "https://github.com/$github/releases/latest/download/$asset.sha256" "$tmp/$asset.sha256"
  if ! (cd "$tmp" && sha256sum -c --status "$asset.sha256"); then
    echo "The download does not match its checksum." >&2
    exit 1
  fi
  built=$tmp/$asset
  # the icon and the uninstaller are not in the release; without them it works anyway
  fetch "$raw/assets/icon.svg" "$tmp/icon.svg" || rm -f "$tmp/icon.svg"
  fetch "$raw/scripts/uninstall.sh" "$tmp/uninstall.sh" || rm -f "$tmp/uninstall.sh"
fi

mkdir -p "$dir" "$data_home/applications"
# Copied next to the old one, then renamed over it: that works while it runs.
cp "$built" "$dir/.krakendial.new"
chmod 755 "$dir/.krakendial.new"
mv -f "$dir/.krakendial.new" "$dir/krakendial"
if [ -f "$tmp/uninstall.sh" ]; then
  cp "$tmp/uninstall.sh" "$dir/uninstall.sh"
  chmod 755 "$dir/uninstall.sh"
fi
icon=krakendial
if [ -f "$tmp/icon.svg" ]; then
  mkdir -p "$data_home/icons/hicolor/scalable/apps"
  cp "$tmp/icon.svg" "$data_home/icons/hicolor/scalable/apps/krakendial.svg"
fi

# The menu entry opens the settings; KrakenDial itself runs as the service.
cat > "$data_home/applications/krakendial.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=KrakenDial
GenericName=Kraken LCD dial
Comment=Settings of the dial for the NZXT Kraken LCD
Exec=xdg-open $addr/settings
Icon=$icon
Terminal=false
Categories=Utility;Settings;
Keywords=NZXT;Kraken;LCD;dial;camless;
Actions=editor;

[Desktop Action editor]
Name=Face editor
Exec=xdg-open $addr/editor
EOF
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q "$data_home/applications" || true; fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t "$data_home/icons/hicolor" || true; fi

# Copies running outside the service, such as one started by hand: the port is the
# service's from now on. Called once the service is stopped.
stop_outside() {
  pkill -x -u "$me" krakendial 2>/dev/null || return 0
  n=0
  while pgrep -x -u "$me" krakendial >/dev/null && [ $n -lt 25 ]; do
    sleep 0.2
    n=$((n + 1))
  done
}

if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
  # Where this user's systemd looks for units, which follows its own environment.
  units=$(systemctl --user show-environment | sed -n 's/^XDG_CONFIG_HOME=//p')
  units=${units:-$HOME/.config}/systemd/user
  mkdir -p "$units"
  # A data folder set for the shell, but maybe not for systemd: the service must use the same.
  data_env=
  [ -z "${XDG_DATA_HOME:-}" ] || data_env="Environment=\"XDG_DATA_HOME=$XDG_DATA_HOME\""
  cat > "$units/krakendial.service" <<EOF
# KrakenDial as a systemd user service: it runs as you, from login. scripts/install.sh
# writes this file; running it again writes it anew.
[Unit]
Description=KrakenDial: the dial for the NZXT Kraken LCD, at $addr/
Documentation=https://github.com/$github
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple
ExecStart="$dir/krakendial"
# An update puts the new program in place and exits with 75: systemd starts the new one.
Environment=KRAKENDIAL_SERVICE=systemd
$data_env
SuccessExitStatus=75
RestartForceExitStatus=75
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF
  # An autostart entry from an install without systemd would start a second copy.
  rm -f "$config_home/autostart/krakendial.desktop"
  systemctl --user daemon-reload
  systemctl --user stop krakendial.service 2>/dev/null || true
  stop_outside
  systemctl --user enable krakendial.service >/dev/null 2>&1
  systemctl --user restart krakendial.service
  started="It runs as a systemd user service and starts when you log in: systemctl --user status krakendial"
else
  # No systemd user session: the desktop starts it at login.
  mkdir -p "$config_home/autostart"
  cat > "$config_home/autostart/krakendial.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=KrakenDial
Comment=The dial for the NZXT Kraken LCD
Exec="$dir/krakendial"
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
  stop_outside
  (cd "$dir" && setsid "$dir/krakendial" </dev/null >/dev/null 2>&1 &)
  started="No systemd user session, so your desktop starts it when you log in."
fi

# The service answers once it listens; a copy that cannot start says why in the log.
n=0
until answers || [ $n -ge 25 ]; do
  sleep 0.2
  n=$((n + 1))
done

echo "Installed: $dir/krakendial"
echo "$started"
echo "In camless: the LCD's web mode with the URL $addr/"
echo "Settings: $addr/   Face editor: $addr/editor   Preview: $addr/lcd?mock"
[ $n -lt 25 ] || echo "KrakenDial does not answer yet. Its log: $dir/log.txt" >&2
