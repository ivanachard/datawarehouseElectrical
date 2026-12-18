-- =====================================================================
-- 11_charger_staging.sql : charge tous les fichiers en staging, puis le contrôle
-- Usage (dans le conteneur) :
--   psql -U projet -d conso_elec -f /projet/sql/11_charger_staging.sql
-- Les fichiers à charger sont dans donnees/ (période 2021-2025).
-- =====================================================================
\if :{?racine}
\else
  \set racine '/projet/donnees'
\endif

CALL staging.charger(:'racine');

\echo
\echo '=== Contrôle : lignes du fichier = lignes en staging ==='
SELECT table_staging, source, nb_lignes_fichier, nb_lignes_staging, ecart, statut
FROM staging.v_controle_chargement;
