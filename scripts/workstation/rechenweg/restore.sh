#!/usr/bin/env bash
# Restore the Rechenweg photo watcher (the reverse of sync-from-live.sh): the script from
# files.list, plus a config skeleton if none exists. Runs again safely. Live files that would
# change are kept as <file>.bak-<date>. The app password is a manual step (printed at the end).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
stamp=$(date +%F)

for cmd in curl python3 pdftoppm secret-tool; do
    command -v "$cmd" >/dev/null || echo "WARNING: missing $cmd (the watcher needs it)" >&2
done

while IFS='|' read -r rel live; do
    case "$rel" in ''|'#'*) continue ;; esac
    src="$here/$rel" dst="$HOME/$live"
    if [ -f "$dst" ]; then
        cmp -s "$src" "$dst" && continue
        cp -p "$dst" "$dst.bak-$stamp"
    fi
    install -D -m "$(stat -c %a "$src")" "$src" "$dst"
    echo "restored: $dst"
done < "$here/files.list"

conf="${XDG_CONFIG_HOME:-$HOME/.config}/rechenweg/rechenweg.conf"
if [ ! -f "$conf" ]; then
    install -D -m 600 "$here/rechenweg.conf.example" "$conf"
    echo "created:  $conf (example values - edit it)"
fi

cat <<'MSG'

Manual steps for the fast path (skip them and only the slow local path runs):
  1. Fill in ~/.config/rechenweg/rechenweg.conf (Nextcloud URL, login, folder).
  2. Nextcloud web -> Settings -> Security -> create an app password named
     "rechenweg-schnellabruf" (the password manager has a copy).
  3. secret-tool store --label='Nextcloud rechenweg-schnellabruf' \
       service rechenweg-schnellabruf user <your-login>
  4. Check: rechenweg-warten prints "SCHNELLABRUF: aktiv" as its first line.
MSG
