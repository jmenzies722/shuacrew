#!/bin/bash
# Back up Shua's personal data (~/.shuacrew) to iCloud Drive, encrypted, keeping the last 14 days.
#
#   backup.sh            make a backup now
#   backup.sh restore F  unpack backup F into ~/.shuacrew-restore (never over the live folder)
#
# ShuaCrew runs it once a day (Backup.swift): a launchd job can't, because macOS lets one create files in
# iCloud Drive but not list or delete them.
#
# Left out on purpose: reinstallable models and voice runtime, logs, old app copies, and secrets
# (Claude logins, *-key files, mcp-auth.json): sign in again after a restore.
# The encryption key lives in the login Keychain as "ShuaCrew-backup"; keep a copy in your password manager,
# or a backup can't be opened without this Mac.
set -euo pipefail

SRC="$HOME/.shuacrew"
DEST="${SHUACREW_BACKUP_DIR:-$HOME/Library/Mobile Documents/com~apple~CloudDocs/ShuaCrew Backups}"
KEEP=14
SERVICE="ShuaCrew-backup"   # same Keychain item the old gateway backup used, so one key opens every backup
OPENSSL=$(command -v /opt/homebrew/bin/openssl || command -v openssl)
LOG="$SRC/backup.log"

INDEX="$SRC/backup-index"   # names of the backups in $DEST, newest last
log() { local line; line="$(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; echo "$line" >> "$LOG"; [ -t 2 ] && echo "$line" >&2; return 0; }

key() {
  if ! security find-generic-password -a backup -s "$SERVICE" >/dev/null 2>&1; then
    security add-generic-password -a backup -s "$SERVICE" -l "ShuaCrew backup passphrase" -w "$("$OPENSSL" rand -base64 32)" -T /usr/bin/security >/dev/null
    log "made a new backup key in the Keychain ($SERVICE)"
  fi
  security find-generic-password -a backup -s "$SERVICE" -w
}

backup() {
  mkdir -p "$DEST"
  local work; work=$(mktemp -d); trap 'rm -rf "$work"' RETURN
  local stage="$work/shuacrew"; mkdir -p "$stage"

  rsync -a \
    --exclude speech --exclude models --exclude app-backups --exclude backups --exclude claude-accounts \
    --exclude '*.log' --exclude 'selftest-*.png' --exclude '*-key' --exclude extension-key \
    --exclude mcp-auth.json --exclude '*.db' --exclude '*.db-wal' --exclude '*.db-shm' --exclude '.DS_Store' \
    "$SRC/" "$stage/"

  # Databases copied through SQLite, so a write in progress can't leave a torn copy.
  while IFS= read -r db; do
    local rel=${db#"$SRC/"}; mkdir -p "$stage/$(dirname "$rel")"
    sqlite3 "$db" ".backup '$stage/$rel'"
  done < <(find "$SRC" -name '*.db' -not -path "$SRC/speech/*" -not -path "$SRC/models/*" \
             -not -path "$SRC/app-backups/*" -not -path "$SRC/backups/*" -not -path "$SRC/claude-accounts/*")

  local name; name="shuacrew-$(date +%Y-%m-%d-%H%M).tar.gz.enc"
  tar -czf - -C "$work" shuacrew | "$OPENSSL" enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass fd:3 -out "$work/$name" 3<<<"$(key)"
  mv "$work/$name" "$DEST/$name"
  log "backed up to $DEST/$name ($(du -h "$DEST/$name" | cut -f1))"

  # Keep the newest $KEEP. Run by launchd, macOS lets this write into iCloud Drive but not list it, so the names
  # come from our own index; when the folder can be listed (run by hand), the index is rebuilt from it.
  local listed; listed=$(cd "$DEST" 2>/dev/null && ls -1tr shuacrew-*.tar.gz.enc 2>/dev/null || true)
  if [ -n "$listed" ]; then echo "$listed" > "$INDEX"
  else grep -qxF "$name" "$INDEX" 2>/dev/null || echo "$name" >> "$INDEX"; fi
  local total; total=$(grep -c . "$INDEX" || true)
  if [ "$total" -gt "$KEEP" ]; then
    head -n $((total - KEEP)) "$INDEX" | while IFS= read -r old; do rm -f "$DEST/$old"; log "removed old backup $old"; done
    tail -n "$KEEP" "$INDEX" > "$INDEX.tmp" && mv "$INDEX.tmp" "$INDEX"
  fi
}

restore() {
  local file=${1:?usage: backup.sh restore <file>}
  local out="$HOME/.shuacrew-restore"
  [ -e "$out" ] && { echo "$out already exists; move it away first" >&2; exit 1; }
  mkdir -p "$out"
  "$OPENSSL" enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass fd:3 -in "$file" 3<<<"$(key)" | tar -xzf - -C "$out"
  echo "restored into $out/shuacrew — check it, then quit ShuaCrew and copy what you need into ~/.shuacrew"
}

case "${1:-backup}" in
  backup) backup ;;
  restore) restore "${2:-}" ;;
  *) echo "usage: backup.sh [backup|restore <file>]" >&2; exit 2 ;;
esac
