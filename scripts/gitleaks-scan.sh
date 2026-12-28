#!/usr/bin/env bash
# Lädt Gitleaks, prüft das Archiv und scannt die Git-History. Läuft auf
# Linux x64, im Checkout des geprüften Repos.
#
# Einzige Stelle für Version, Hash und Aufruf in diesem Repo. Es nutzen sie:
#   gitleaks.yml        Pflicht-Check dieses Repos
#   gitleaks-woche.yml  Wochenlauf der App-Repos (Reusable Workflow)
#   node-ci.yml         gemeinsame CI, läuft im aufrufenden Repo
#
# Aufruf: scripts/gitleaks-scan.sh HEAD    Historie des ausgecheckten Stands
#         scripts/gitleaks-scan.sh --all   alle geholten Branches
#
# Neue Version: VERSION und SHA256 zusammen anheben. Der Hash steht in der
# Datei gitleaks_<version>_checksums.txt des Releases, Zeile linux_x64.
set -euo pipefail

VERSION="8.21.2"
SHA256="5bc41815076e6ed6ef8fbecc9d9b75bcae31f39029ceb55da08086315316e3ba"

umfang="${1:-}"
case "$umfang" in
  HEAD | --all) ;;
  *)
    echo "::error::Aufruf: gitleaks-scan.sh HEAD oder gitleaks-scan.sh --all"
    exit 1
    ;;
esac

archiv="${RUNNER_TEMP}/gitleaks.tar.gz"
curl -fsSL --retry 3 -o "$archiv" \
  "https://github.com/gitleaks/gitleaks/releases/download/v${VERSION}/gitleaks_${VERSION}_linux_x64.tar.gz"
if ! echo "${SHA256}  ${archiv}" | sha256sum -c -; then
  echo "::error::Das Gitleaks-Archiv passt nicht zum festgeschriebenen SHA-256. Es wurde nicht entpackt und nichts gescannt."
  exit 1
fi
tar -xzf "$archiv" -C "$RUNNER_TEMP" gitleaks

# `--diff-merges=first-parent` prüft auch Merge-Commits: `git log -p` zeigt
# sie sonst nicht, und ein beim Auflösen eines Konflikts eingetragener
# Schlüssel fiele im PR nicht auf.
#
# Den Vorab-Lauf nicht entfernen: Bricht `git log` mittendrin ab und gab es
# bis dahin keinen Fund, endet Gitleaks 8.21.2 trotzdem mit 0. Der Check wäre
# dann grün, obwohl nur ein Teil gescannt ist. Die Optionen müssen zum Aufruf
# von Gitleaks passen: `-p -U0` setzt es selbst, der Rest kommt aus --log-opts.
if ! git log -p -U0 --diff-merges=first-parent "$umfang" >/dev/null; then
  echo "::error::Die Git-Historie ist nicht vollständig lesbar. Es wurde nichts gescannt."
  exit 1
fi

# Eigener Exit-Code für Funde: Gitleaks endet bei eigenen Fehlern mit 1,
# ein abgestürztes Go-Programm mit 2.
code=0
"${RUNNER_TEMP}/gitleaks" detect \
  --source . \
  --log-opts="--diff-merges=first-parent ${umfang}" \
  --redact \
  --verbose \
  --exit-code 42 || code=$?
case "$code" in
  0) ;;
  42)
    echo "::error::Gitleaks hat Secrets gefunden, siehe Ausgabe oben. Echter Schlüssel: sofort melden und tauschen. Fehlalarm: Ausnahme mit Grund in der .gitleaks.toml, über Datei und Muster, nie über den Commit."
    exit 1
    ;;
  *)
    echo "::error::Gitleaks selbst ist fehlgeschlagen (Exit-Code ${code}), der Scan ist nicht vollständig. Stehen oben Funde, gelten sie: sofort melden und den Schlüssel tauschen."
    exit 1
    ;;
esac
