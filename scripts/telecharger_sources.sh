#!/usr/bin/env bash
# =====================================================================
# Télécharge toutes les sources du projet (01/01/2021 -> 31/12/2025),
# puis prépare les fichiers à charger dans donnees/.
# Usage, depuis le dossier du projet :   bash scripts/telecharger_sources.sh
# Prérequis : curl, unzip, python3 (+ openpyxl : pip3 install openpyxl)
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

SRC=donnees/sources
mkdir -p "$SRC"

ODRE=https://odre.opendatasoft.com/api/explore/v2.1/catalog/datasets
# Bornes de la période en UTC (minuit heure de Paris = 23h UTC la veille, en hiver)
PERIODE="date_heure>=date'2020-12-31T23:00:00Z' AND date_heure<date'2025-12-31T23:00:00Z'"

COLS_REG="code_insee_region,libelle_region,date,heure,date_heure,consommation,thermique,nucleaire,eolien,solaire,hydraulique,pompage,bioenergies,ech_physiques"
COLS_NAT="date,heure,date_heure,consommation,fioul,charbon,gaz,nucleaire,eolien,solaire,hydraulique,pompage,bioenergies,ech_physiques,taux_co2"
COLS_TMP="date,code_insee_region,region,tmin,tmax,tmoy"

odre () {  # odre <jeu de données> <colonnes> <filtre> <fichier>
  echo "  -> $4"
  curl -sS -fL -G "$ODRE/$1/exports/csv" \
       --data-urlencode "select=$2" --data-urlencode "where=$3" \
       --data-urlencode "order_by=date" --data-urlencode "timezone=UTC" \
       -o "$4"
}

echo "1/4 éCO2mix et températures (ODRÉ), 2021 à 2025. Le régional est gros : patience."
odre eco2mix-regional-cons-def "$COLS_REG" "$PERIODE" donnees/eco2mix_regional.csv
odre eco2mix-national-cons-def "$COLS_NAT" "$PERIODE" donnees/eco2mix_national.csv
odre temperature-quotidienne-regionale "$COLS_TMP" "date>=date'2021-01-01' AND date<date'2026-01-01'" donnees/temperature_regionale.csv

echo "2/4 Agence ORE (fichier complet, électricité et gaz)"
curl -sS -fL -o "$SRC/ore_conso_departement.csv" \
  "https://opendata.agenceore.fr/data-fair/api/v1/datasets/consommation-annuelle-d-electricite-et-gaz-par-departement/convert"

echo "3/4 INSEE : population (Excel) et Filosofi 2023 (CSV zippé)"
curl -sS -fL -o "$SRC/estim-pop-dep-sexe-gca-1975-2026.xlsx" \
  "https://www.insee.fr/fr/statistiques/fichier/8721456/estim-pop-dep-sexe-gca-1975-2026.xlsx"
curl -sS -fL -o "$SRC/FILOSOFI_CC_csv.zip" \
  "https://www.insee.fr/fr/statistiques/fichier/8984752/FILOSOFI_CC_csv.zip"
unzip -o -q "$SRC/FILOSOFI_CC_csv.zip" -d "$SRC"

echo "4/4 Calendrier : jours fériés et vacances scolaires"
curl -sS -fL -o "$SRC/jours_feries_metropole.csv" \
  "https://raw.githubusercontent.com/etalab/jours-feries-france-data/gh-pages/csv/jours_feries_metropole.csv"
curl -sS -fL -o "$SRC/vacances_scolaires.csv" \
  "https://raw.githubusercontent.com/AntoineAugusti/vacances-scolaires/master/data.csv"

echo "Préparation des fichiers à charger..."
python3 scripts/preparer_fichiers.py

echo "Terminé. Nombre de lignes par fichier :"
wc -l donnees/*.csv
