#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 kleju13 and KrakenDial contributors
# Stops KrakenDial on Linux and removes what install.sh put in place: the program, the
# systemd user service or the autostart entry, the menu entry and the icon. Settings, faces
# and media in ~/.local/share/krakendial stay unless --purge is given.
#   ./scripts/uninstall.sh [--purge]
# install.sh leaves a copy of this script in that folder.
set -eu

if [ "$(id -u)" = 0 ]; then
  echo "Run this as yourself, not as root: it removes KrakenDial for the user who runs it." >&2
  exit 1
fi
purge=false
[ "${1:-}" = "--purge" ] && purge=true

data_home=${XDG_DATA_HOME:-$HOME/.local/share}
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
dir=$data_home/krakendial

if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
  systemctl --user disable --now krakendial.service 2>/dev/null || true
  # Where install.sh put it: where this user's systemd looks.
  units=$(systemctl --user show-environment | sed -n 's/^XDG_CONFIG_HOME=//p')
  rm -f "${units:-$HOME/.config}/systemd/user/krakendial.service"
  systemctl --user daemon-reload
fi
# A copy outside the service, from the autostart entry or started by hand.
pkill -x -u "$(id -u)" krakendial 2>/dev/null || true

rm -f "$dir/krakendial" "$dir/krakendial.old" "$dir/krakendial.new" "$dir/.krakendial.new" "$dir/uninstall.sh" \
  "$data_home/applications/krakendial.desktop" \
  "$data_home/icons/hicolor/scalable/apps/krakendial.svg" \
  "$config_home/autostart/krakendial.desktop"
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q "$data_home/applications" || true; fi

if $purge; then
  rm -rf "$dir"
  echo "KrakenDial uninstalled, with its settings, faces and media."
else
  rmdir "$dir" 2>/dev/null || true
  echo "KrakenDial uninstalled. Its settings, faces and media are still in $dir."
fi
