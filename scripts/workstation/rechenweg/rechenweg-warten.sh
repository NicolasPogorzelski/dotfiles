#!/usr/bin/env bash
# Wait until a new photo or scan PDF lands in the Nextcloud upload folder, print its path and a
# readable preview, then exit. Used by the Claude Code tutor role to check handwritten work.
#
# Two paths, the faster one wins:
#  1. Server (fast path): asks the Nextcloud folder over WebDAV every second and downloads a new
#     photo straight into ~/.cache/rechenweg/server/. This bypasses the desktop client, which
#     only polls the server every 30 s. Needs NC_URL/NC_USER/NC_REMOTE_DIR in the config file
#     and an app password in the keyring:
#       secret-tool store --label='Nextcloud rechenweg-schnellabruf' service rechenweg-schnellabruf user <NC_USER>
#     Without them only path 2 runs.
#  2. Local: Nextcloud sets the mtime to the capture time, so the ctime (when the file reached
#     this PC) is compared. Hidden temp files of the client are ignored.
#
# Config: ~/.config/rechenweg/rechenweg.conf (see rechenweg.conf.example in the dotfiles repo).
# Usage:  rechenweg-warten [local folder]
set -u
conf="${XDG_CONFIG_HOME:-$HOME/.config}/rechenweg/rechenweg.conf"
NC_URL="" NC_USER="" NC_REMOTE_DIR="" LOCAL_DIR="$HOME/Nextcloud/Documents/Uni/Rechenwege"
# shellcheck source=/dev/null
[[ -r "$conf" ]] && . "$conf"
dir="${1:-$LOCAL_DIR}"
dav="${NC_URL%/}/remote.php/dav/files/$NC_USER/${NC_REMOTE_DIR#/}"; dav="${dav%/}/"
out="$HOME/.cache/rechenweg"; mkdir -p "$out/server"
marker=$(mktemp); known=$(mktemp)
trap 'rm -f "$marker" "$known"' EXIT
end=$((SECONDS + 3 * 3600))   # give up after 3 hours without a photo
bild='\.(jpe?g|png|heic|webp|pdf)$'

pw=""
if [[ -n "$NC_URL" && -n "$NC_USER" && -n "$NC_REMOTE_DIR" ]]; then
  pw=$(secret-tool lookup service rechenweg-schnellabruf user "$NC_USER" 2>/dev/null)
fi

# curl reads the credentials from stdin so they never show up in the process list.
dav_curl() { printf 'user = "%s:%s"\n' "$NC_USER" "$pw" | curl -s -K - --max-time 5 "$@"; }

# Print one line "name<TAB>size" per file in the remote folder.
dav_list() {
  dav_curl -X PROPFIND -H 'Depth: 1' -H 'Content-Type: application/xml' \
    --data '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getcontentlength/></d:prop></d:propfind>' \
    "$dav" \
  | python3 -I -c '
import sys, urllib.parse, xml.etree.ElementTree as ET
ns = {"d": "DAV:"}
try:
    root = ET.fromstring(sys.stdin.read())
except ET.ParseError:
    sys.exit(1)
for r in root.findall("d:response", ns):
    href = r.findtext("d:href", namespaces=ns) or ""
    size = r.findtext(".//d:getcontentlength", namespaces=ns)
    if size is None or href.endswith("/"):
        continue
    print(urllib.parse.unquote(href.rsplit("/", 1)[-1]) + "\t" + size)
'
}

melden() {   # report and exit; $1 = readable file, $2 = where it came from
  echo "NEUES FOTO: $1"
  echo "QUELLE: $2"
  rm -f "$out"/vorschau*
  case "${1,,}" in
    *.pdf) pdftoppm -scale-to 1600 -jpeg "$1" "$out/vorschau" && ls "$out"/vorschau* | sed 's/^/VORSCHAU: /' ;;
    *)     echo "VORSCHAU: $1" ;;
  esac
  exit 0
}

if [[ -n "$pw" ]]; then
  if dav_list > "$known"; then
    echo "SCHNELLABRUF: aktiv (Server jede Sekunde)"
  else
    echo "SCHNELLABRUF: Server nicht erreichbar oder Passwort falsch, nur lokal"; pw=""
  fi
else
  echo "SCHNELLABRUF: aus (kein App-Passwort im Schlüsselbund), nur lokal"
fi

declare -A seen_size=()
while (( SECONDS < end )); do
  # Path 1: server
  if [[ -n "$pw" ]]; then
    while IFS=$'\t' read -r name size; do
      [[ -z "$name" || "$name" == .* ]] && continue
      [[ "${name,,}" =~ $bild ]] || continue
      grep -qxF "$name"$'\t'"$size" "$known" && continue
      # new or changed: report only once the size is the same on two polls
      if [[ "${seen_size[$name]:-}" == "$size" && "$size" != 0 ]]; then
        tmp="$out/server/.$name.part"
        if dav_curl -f -o "$tmp" "$dav$(python3 -I -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$name")"; then
          mv -f "$tmp" "$out/server/$name"
          melden "$out/server/$name" "Server (lokale Kopie folgt in $dir)"
        fi
      fi
      seen_size[$name]=$size
    done < <(dav_list)
  fi

  # Path 2: local
  f=$(find "$dir" -maxdepth 1 -type f -cnewer "$marker" ! -name '.*' \
        \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.heic' -o -iname '*.webp' -o -iname '*.pdf' \) \
        -printf '%C@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2-)
  if [[ -n "$f" ]]; then
    a=$(stat -c %s "$f" 2>/dev/null); sleep 0.3; b=$(stat -c %s "$f" 2>/dev/null)
    [[ -n "$a" && "$a" == "$b" && "$a" != 0 ]] && melden "$f" "lokal"
    continue
  fi

  sleep 0.5
done
echo "TIMEOUT: 3 h kein neues Foto"
exit 1
