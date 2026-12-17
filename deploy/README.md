# Betrieb auf dem eigenen Server

Statt alle zwei Tage auf GitHub Actions läuft der Monitor auf einem eigenen Linux-Server.
GitHub bleibt nur der Speicherort für Code, Datenstand und Website: Der Server pusht nach
jedem Lauf nach `main`, Cloudflare Pages veröffentlicht die Seite wie bisher automatisch.
Es laufen keine Actions-Minuten mehr auf, und ein Lauf darf länger dauern als die
6 Stunden, die GitHub Actions höchstens erlaubt.

Voraussetzungen: Linux mit systemd (z. B. Debian 12, Ubuntu 22.04/24.04), Python ab 3.10,
`git`, ausgehender Zugang zu GitHub (SSH, Port 22) und zu `smtp.gmail.com:587`.
Der Server muss nicht von außen erreichbar sein.

## 1. Benutzer und Repository anlegen

```bash
sudo apt update && sudo apt install -y git python3 python3-venv
sudo useradd --system --create-home --home-dir /var/lib/hrmonitor --shell /bin/bash hrmonitor
sudo mkdir -p /opt/hr-monitor && sudo chown hrmonitor:hrmonitor /opt/hr-monitor
```

## 2. Schreibzugang zu GitHub (Deploy-Key)

Der Server braucht nur Zugriff auf dieses eine Repository. Dafür einen eigenen SSH-Schlüssel
anlegen:

```bash
sudo -u hrmonitor ssh-keygen -t ed25519 -N "" -C "hr-monitor-server" -f /var/lib/hrmonitor/.ssh/id_ed25519
sudo cat /var/lib/hrmonitor/.ssh/id_ed25519.pub
```

Den ausgegebenen Schlüssel auf GitHub eintragen: Repository → **Settings** → **Deploy keys**
→ **Add deploy key**, Titel z. B. „Server“, **Allow write access** anhaken.

Dann klonen:

```bash
sudo -u hrmonitor ssh -o StrictHostKeyChecking=accept-new -T git@github.com   # einmal Host bestätigen
sudo -u hrmonitor git clone git@github.com:Olicokoli1896/hadnelsregister-monitor.git /opt/hr-monitor
```

## 3. Zugangsdaten hinterlegen

Dieselben Werte wie bisher in den GitHub-Secrets (die Secrets selbst lassen sich auf GitHub
nicht mehr auslesen, also aus dem Passwortmanager bzw. ein neues Gmail-App-Passwort):

```bash
sudo cp /opt/hr-monitor/deploy/hr-monitor.env.example /etc/hr-monitor.env
sudo chown root:hrmonitor /etc/hr-monitor.env && sudo chmod 640 /etc/hr-monitor.env
sudo nano /etc/hr-monitor.env
```

## 4. Testen

```bash
sudo -u hrmonitor /opt/hr-monitor/deploy/run.sh testmail   # Testmail an alle Verteiler
sudo -u hrmonitor /opt/hr-monitor/deploy/run.sh --no-mail  # voller Lauf ohne Mails (dauert Stunden)
```

Der erste Aufruf legt die Python-Umgebung `.venv` an. Ein voller Lauf dauert wegen der
Vorgabe von handelsregister.de (höchstens 60 Abrufe pro Stunde) gut 4,5 Stunden.

## 5. Zeitsteuerung mit systemd

```bash
sudo cp /opt/hr-monitor/deploy/hr-monitor.service /opt/hr-monitor/deploy/hr-monitor.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now hr-monitor.timer
systemctl list-timers hr-monitor.timer          # nächster Start
```

Wie bisher startet der Lauf an ungeraden Kalendertagen um 04:17 Uhr deutscher Zeit. War der
Server zu dem Zeitpunkt aus, wird der Lauf nach dem Hochfahren nachgeholt. Den Rhythmus
ändern Sie in `hr-monitor.timer` (`OnCalendar=*-*-* 04:17:00 Europe/Berlin` = täglich).

Nützliche Befehle:

```bash
sudo systemctl start hr-monitor.service          # sofort einen Lauf starten
journalctl -u hr-monitor.service -f             # Log live verfolgen
journalctl -u hr-monitor.service --since today  # Log von heute
```

### Ohne systemd: cron

```cron
# crontab -e als Benutzer hrmonitor
17 4 1-31/2 * * HR_ENV_FILE=/etc/hr-monitor.env /opt/hr-monitor/deploy/run.sh >> /var/lib/hrmonitor/hr-monitor.log 2>&1
```

(cron nutzt die Zeitzone des Servers; ggf. `CRON_TZ=Europe/Berlin` voranstellen.)

### Mit Docker

Wenn auf dem Server lieber nichts außer Docker installiert werden soll:

```bash
cd /opt/hr-monitor
HR_SSH_DIR=/var/lib/hrmonitor/.ssh docker compose -f deploy/docker-compose.yml build
HR_SSH_DIR=/var/lib/hrmonitor/.ssh docker compose -f deploy/docker-compose.yml run --rm hr-monitor --no-mail
```

und per cron des Hosts starten:

```cron
17 4 1-31/2 * * cd /opt/hr-monitor && HR_SSH_DIR=/var/lib/hrmonitor/.ssh docker compose -f deploy/docker-compose.yml run --rm hr-monitor >> /var/log/hr-monitor.log 2>&1
```

## 6. GitHub Actions abschalten

In diesem Stand hat der Workflow `Handelsregister-Update` keinen Zeitplan mehr. Diese
Änderung deshalb erst nach `main` übernehmen, wenn der Server eingerichtet ist (Schritte 1
bis 5), damit kein Lauf ausfällt. Beide parallel laufen zu lassen, ist nicht sinnvoll: Die
Mails könnten doppelt rausgehen, solange der eine Lauf vom anderen noch nichts weiß.

Der Workflow lässt sich unter **Actions** weiterhin von Hand starten, etwa als Notlösung,
wenn der Server ausfällt. Die Secrets auf GitHub können dafür bleiben.

## Fehlersuche

| Meldung im Log | Ursache |
|---|---|
| `git fetch fehlgeschlagen` / `Permission denied (publickey)` | Deploy-Key fehlt oder ohne Schreibrecht |
| `Push fehlgeschlagen` | dasselbe, oder GitHub kurz nicht erreichbar; der Stand geht beim nächsten Lauf mit |
| `Ein anderer Lauf ist noch aktiv` | der vorige Lauf dauert noch; kein Fehler |
| `SMTP … Authentication` | App-Passwort in `/etc/hr-monitor.env` falsch |
