#!/usr/bin/env bash
# Ein Durchlauf des Handelsregister-Monitors auf dem eigenen Server:
#   1. neuesten Stand von GitHub holen
#   2. Daten abrufen, Website bauen, Mails senden
#   3. Datenstand (data/state) und Website (docs) nach GitHub pushen
#      -> Cloudflare Pages veröffentlicht die Seite wie bisher automatisch.
#
# Aufruf:  deploy/run.sh            normaler Lauf
#          deploy/run.sh --no-mail  ohne Mailversand
#          deploy/run.sh testmail   nur Testmail an alle Verteiler
#
# Zugangsdaten (SMTP_USER, SMTP_PASSWORD, MAIL_TO, EMPFAENGER_* …) kommen aus der
# Umgebung oder aus der Datei in HR_ENV_FILE (Standard: /etc/hr-monitor.env,
# sonst ~/.config/hr-monitor.env). Vorlage: deploy/hr-monitor.env.example
set -uo pipefail

# Alles in einer Funktion: bash liest sie vollständig ein, bevor sie läuft. So schadet
# es nicht, wenn "git merge" weiter unten diese Datei während des Laufs aktualisiert.
main() {

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"
BRANCH="${HR_BRANCH:-main}"
PYTHON="${HR_PYTHON:-python3}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Nur ein Lauf gleichzeitig
exec 9>"${TMPDIR:-/tmp}/hr-monitor.lock"
if ! flock -n 9; then
  log "Ein anderer Lauf ist noch aktiv, breche ab."
  exit 0
fi

# Zugangsdaten laden (Zeilen NAME=Wert; Werte dürfen Leerzeichen und <> enthalten)
load_env() {
  local line key
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|\#*) continue ;; esac
    key="${line%%=*}"
    [ "$key" = "$line" ] && continue
    key="${key//[[:space:]]/}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    export "$key=${line#*=}"
  done < "$1"
}
for f in "${HR_ENV_FILE:-}" /etc/hr-monitor.env "$HOME/.config/hr-monitor.env"; do
  if [ -n "$f" ] && [ -r "$f" ]; then
    load_env "$f"
    break
  fi
done

retry() {  # retry <befehl…>: bis zu 4 Versuche mit wachsender Pause
  local n=0
  until "$@"; do
    n=$((n + 1))
    [ "$n" -ge 4 ] && return 1
    log "Fehlgeschlagen, neuer Versuch in $((n * 20)) s: $*"
    sleep $((n * 20))
  done
}

log "Hole aktuellen Stand von GitHub ($BRANCH)"
retry git fetch origin "$BRANCH" || { log "git fetch fehlgeschlagen"; exit 1; }
git checkout -q "$BRANCH"
git merge -q --ff-only "origin/$BRANCH" || {
  log "Lokaler Stand weicht ab, versuche Rebase"
  git rebase "origin/$BRANCH" || { git rebase --abort; log "Rebase fehlgeschlagen"; exit 1; }
}

# Python-Umgebung (einmalig anlegen, bei geänderten Abhängigkeiten aktualisieren)
if [ -z "${HR_NO_VENV:-}" ]; then
  if [ ! -x .venv/bin/python ]; then
    log "Lege Python-Umgebung .venv an"
    "$PYTHON" -m venv .venv || exit 1
  fi
  if ! cmp -s requirements.txt .venv/.requirements.installed; then
    .venv/bin/pip install -q --upgrade pip
    .venv/bin/pip install -q -r requirements.txt || exit 1
    cp requirements.txt .venv/.requirements.installed
  fi
  PY=.venv/bin/python
else
  PY="$PYTHON"
fi

if [ "${1:-}" = "testmail" ]; then
  exec "$PY" -m hr_monitor testmail
fi

log "Starte Lauf"
"$PY" -m hr_monitor run "$@"
rc=$?
[ $rc -ne 0 ] && log "Lauf endete mit Fehlercode $rc, Zwischenstand wird trotzdem gespeichert"

"$PY" -m hr_monitor site || log "Website-Bau fehlgeschlagen"

git add data/state docs
if git diff --cached --quiet; then
  log "Keine Änderungen"
else
  git -c user.name="${GIT_AUTHOR_NAME:-hr-monitor-bot}" \
      -c user.email="${GIT_AUTHOR_EMAIL:-hr-monitor-bot@users.noreply.github.com}" \
      commit -q -m "Update $(date -u +%Y-%m-%d)"
  push_ok() {
    git pull -q --rebase --autostash origin "$BRANCH" || { git rebase --abort; return 1; }
    git push -q origin "HEAD:$BRANCH"
  }
  if retry push_ok; then
    log "Ergebnisse nach GitHub gepusht"
  else
    log "Push fehlgeschlagen; der Stand bleibt lokal und geht beim nächsten Lauf mit"
    rc=1
  fi
fi
log "Fertig"
exit $rc
}

main "$@"
exit $?
