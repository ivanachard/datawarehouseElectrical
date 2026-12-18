#!/usr/bin/env bash
# Fait passer toutes les données par la chaîne : staging -> travail -> entrepôt.
# Usage, depuis le dossier du projet :  bash scripts/charger.sh
# Se relance sans rien dupliquer : chaque étape vide ses tables puis les recharge.
set -euo pipefail
cd "$(dirname "$0")/.."
PSQL="docker compose exec -T db psql -U projet -d conso_elec -v ON_ERROR_STOP=1"
for f in 11_charger_staging 21_nettoyer 22_dedoublonner 23_relier 31_charger_entrepot; do
  echo
  echo "################ $f"
  $PSQL -q -f "/projet/sql/$f.sql"
done
