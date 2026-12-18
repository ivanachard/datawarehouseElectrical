#!/usr/bin/env bash
# Crée les trois schémas et toutes les tables. ATTENTION : efface la base.
# Usage, depuis le dossier du projet :  bash scripts/initialiser_base.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PSQL="docker compose exec -T db psql -U projet -d conso_elec -v ON_ERROR_STOP=1"
for f in 00_initialiser 10_staging 20_travail 30_entrepot; do
  echo "== $f"
  $PSQL -q -f "/projet/sql/$f.sql"
done
echo "Base prête. Chargez les données :  bash scripts/charger.sh"
