#!/usr/bin/env bash

set -euo pipefail

CURL_BIN="$(type -P curl 2>/dev/null || true)"
if [[ -z "$CURL_BIN" ]]; then
    for candidate in /usr/bin/curl /usr/local/bin/curl /bin/curl /opt/homebrew/bin/curl /snap/bin/curl; do
        if [[ -x "$candidate" ]]; then
            CURL_BIN="$candidate"
            break
        fi
    done
fi
if [[ -z "$CURL_BIN" ]]; then
    echo "curl wurde im PATH und in den üblichen Installationspfaden nicht gefunden (PATH: $PATH)." >&2
    exit 1
fi

#########################################
# Farben
#########################################
GREEN="\e[32m"
RED="\e[31m"
YELLOW="\e[33m"
BLUE="\e[34m"
RESET="\e[0m"

#########################################
# Header
#########################################

clear

echo "=============================================="
echo "   CrowdSec AppSec (WAF) Test-Skript"
echo "=============================================="
echo

read -rp "Bitte gib deinen Traefik-Hostnamen ein (z.B. traefik.deinedomain.de): " DOMAIN

if [[ ! "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]] || ((${#DOMAIN} > 253)); then
    echo "Ungültiger Hostname. Bitte nur DNS-Labels ohne Schema, Port oder Pfad eingeben." >&2
    exit 1
fi

URL="https://${DOMAIN}"

echo
echo "Ziel-URL festgelegt auf: ${URL}"

#########################################
# Metriken vorher
#########################################

echo "[1/4] Zeige initiale AppSec-Metriken..."
echo

docker exec -it crowdsec cscli metrics

#########################################
# Funktion
#########################################

test_attack() {

    local NAME="$1"
    local PATH="$2"
    local CODE
    local CURL_STATUS

    printf "  -> Teste %-40s" "$NAME"

    if CODE=$("$CURL_BIN" -ks --connect-timeout 5 --max-time 15 -o /dev/null -w '%{http_code}' -- "${URL}${PATH}"); then
        if [[ "$CODE" == "403" ]]; then
            echo -e "${GREEN}Blockiert (HTTP Code: ${CODE}) ✓${RESET}"
        else
            echo -e "${RED}NICHT blockiert (HTTP Code: ${CODE}) ✗${RESET}"
        fi
    else
        CURL_STATUS=$?
        echo -e "${RED}Curl-Verbindungsfehler (Exit-Code: ${CURL_STATUS}, HTTP Code: ${CODE:-nicht verfügbar}) ✗${RESET}"
    fi
}

#########################################
# Tests
#########################################

echo
echo "[2/4] Führe simulierte Angriffe gegen ${URL} aus..."
echo

echo "--- Standard Web-Angriffe (OWASP CRS IDs) ---"

test_attack \
"SQL-Injection (SQLi)..." \
"/?id=1%20UNION%20SELECT%201,2,3"

test_attack \
"Cross-Site Scripting (XSS)..." \
"/?q=%3Cscript%3Ealert(1)%3C/script%3E"

test_attack \
"Local File Inclusion (LFI)..." \
"/?file=../../../../etc/passwd"

echo
echo "--- Generische Web-Angriffe (Namen-IDs) ---"

test_attack \
"WP Uploads PHP (generic-wordpress-uploads-php)..." \
"/wp-content/uploads/shell.php"

test_attack \
"WP Uploads Listing (generic-wordpress-uploads-listing)..." \
"/wp-content/uploads/"

echo
echo "--- Virtual Patching (CVEs & Exposures) ---"

test_attack \
"PHP CGI RCE (CVE-2024-4577)..." \
"/?%ADd+allow_url_include=1"

test_attack \
"Exposed .env Datei (vpatch-env-access)..." \
"/.env"

test_attack \
"Exposed Git Verzeichnis (vpatch-git-config)..." \
"/.git/config"

#########################################
# Warten
#########################################

echo
echo "[3/4] Warte 4 Sekunden auf die Verarbeitung durch CrowdSec..."
sleep 4

#########################################
# Metriken danach
#########################################

echo
echo "[4/4] Zeige aktualisierte AppSec-Metriken..."
echo

docker exec -it crowdsec cscli metrics

echo
echo "=============================================="
echo "Test beendet!"
echo "Die Metriken ('Processed' und 'Blocked') sollten nun exakt um 8 gestiegen sein."
echo "=============================================="
