#!/usr/bin/env bash
# Lädt zizmor, prüft das Archiv und sucht in den Workflows und Actions des
# Checkouts nach ungeprüften Eingaben in Shell-Skripten (Regel
# template-injection). Läuft auf Linux x64, im Root des geprüften Repos.
#
# Einzige Stelle für Version, Hash und Aufruf. Es nutzen sie:
#   zizmor.yml   Check dieses Repos
#   node-ci.yml  gemeinsame CI, läuft im aufrufenden Repo
#
# Nur template-injection zählt, alle anderen Regeln bleiben ungenannt. Eine
# zizmor.yml im geprüften Repo wirkt nicht (--no-config), sonst könnte sie die
# Regel still abschalten. Ausnahmen stehen mit Grund an der Zeile, siehe
# README, Abschnitt „zizmor exceptions“.
#
# Neue Version: VERSION und SHA256 zusammen anheben, danach mit einer
# absichtlich ungeprüften Eingabe testen, dass der Check noch rot wird. Den
# Hash zeigt das Release bei zizmor-x86_64-unknown-linux-gnu.tar.gz, die
# Herkunft prüft `gh attestation verify <Archiv> -R zizmorcore/zizmor`.
set -euo pipefail

VERSION="1.33.1"
SHA256="3e6a301c7a820a2501915f5a9de8c0486da82bdec7965f068477538a98743d43"

archiv="${RUNNER_TEMP}/zizmor.tar.gz"
if ! curl -fsSL --retry 3 -o "$archiv" \
  "https://github.com/zizmorcore/zizmor/releases/download/v${VERSION}/zizmor-x86_64-unknown-linux-gnu.tar.gz"; then
  echo "::error::zizmor ließ sich nicht laden. Es wurde nichts geprüft. Das ist kein Fund."
  exit 1
fi
if ! echo "${SHA256}  ${archiv}" | sha256sum -c -; then
  echo "::error::Das zizmor-Archiv passt nicht zum festgeschriebenen SHA-256. Es wurde nicht entpackt und nichts geprüft."
  exit 1
fi
tar -xzf "$archiv" -C "$RUNNER_TEMP" zizmor

# Nur eingecheckte Workflows und Actions, einzeln übergeben: So zählen auch
# Dateien aus der .gitignore, und eine für zizmor nicht lesbare dependabot.yml
# macht den Check nicht rot.
mapfile -d '' dateien < <(git ls-files -z -- \
  ':(glob).github/workflows/*.yml' ':(glob).github/workflows/*.yaml' \
  ':(glob)**/action.yml' ':(glob)**/action.yaml')
if [ "${#dateien[@]}" -eq 0 ]; then
  echo "::error::Keine Workflows gefunden, es wurde nichts geprüft. Läuft das Skript im Root eines Git-Checkouts? Das ist kein Fund."
  exit 1
fi

# --no-exit-codes: Funde enden mit 0, jeder andere Code ist ein Fehler von
# zizmor selbst. --strict-collection: Eine nicht lesbare Datei ist ein Fehler
# und wird nicht übersprungen. Kennt zizmor eine neue Workflow-Syntax noch
# nicht, hilft nur eine neuere VERSION.
bericht="${RUNNER_TEMP}/zizmor.json"
code=0
"${RUNNER_TEMP}/zizmor" \
  --offline \
  --no-config \
  --no-exit-codes \
  --strict-collection \
  --no-progress \
  --format json \
  -- "${dateien[@]}" >"$bericht" || code=$?

# Der Typ-Test fängt einen leeren oder abgeschnittenen Bericht ab, der sonst
# wie „keine Funde“ aussähe.
if [ "$code" -ne 0 ] || ! jq -es 'length == 1 and (.[0] | type == "array")' "$bericht" >/dev/null; then
  echo "::error::zizmor selbst ist fehlgeschlagen (Exit-Code ${code}), die Prüfung ist nicht vollständig. Das ist kein Fund, die Ursache steht oben. Kann zizmor dort eine Datei nicht lesen, die GitHub annimmt: zizmor-Version in 8knots-consulting/.github anheben (scripts/zizmor-scan.sh), dann den Pin im Repo."
  exit 1
fi

# Gezählt wird der Fund selbst. Die Zeilen darunter sind nur die Anzeige.
anzahl="$(jq '[.[] | select(.ident == "template-injection")] | length' "$bericht")"
if [ "$anzahl" -ne 0 ]; then
  jq -r '
    .[] | select(.ident == "template-injection")
    | .locations[] | select(.symbolic.kind == "Primary")
    | (.symbolic.key.Local | .verbatim_path // .given_path // "" | ltrimstr("./")) as $datei
    | (.symbolic.feature_kind | .Subfeature?.fragment.Raw? // "siehe Zeile" | gsub("[\r\n]+"; " ")) as $ausdruck
    | "::error file=\($datei),line=\(.concrete.location.start_point.row + 1)::Ungeprüfte Eingabe im Skript: \($ausdruck)"
  ' "$bericht" || true
  echo "::error::zizmor hat ${anzahl} ungeprüfte Eingabe(n) in Workflows gefunden (template-injection). Den Wert über env: übergeben und im Skript als \"\$NAME\" lesen. Ausnahme nur mit Grund, Form: README von 8knots-consulting/.github, Abschnitt zizmor exceptions."
  exit 1
fi
echo "zizmor ${VERSION}: keine ungeprüften Eingaben in Workflows (template-injection)."
