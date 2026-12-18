-- =====================================================================
-- 23_relier.sql : mesurer le rapprochement (séance 12)
-- « Un taux se donne avec son numérateur, son dénominateur et ce qu'il compte. »
--
--   Taux de rapprochement : identifiants d'une source retrouvés dans l'autre
--                           ÷ identifiants de cette source (dans chaque sens)
--   Taux d'identification : part des faits qui retrouvent leur entité
--                           (en lignes, et en MWh quand c'est pertinent)
-- À lancer après 22_dedoublonner.sql.
-- =====================================================================
\set ON_ERROR_STOP on

CREATE OR REPLACE VIEW travail.v_taux_rapprochement AS
WITH corr AS (
    SELECT 'région' AS entite, source, identifiant, code_region AS code FROM travail.correspondance_region
    UNION ALL
    SELECT 'département', source, identifiant, code_departement FROM travail.correspondance_departement
),
ids AS (
    SELECT 'région' AS entite, source, identifiant FROM travail.identifiant_region
    UNION ALL
    SELECT 'département', source, identifiant FROM travail.identifiant_departement
),
sources AS (SELECT DISTINCT entite, source FROM ids)
SELECT a.entite,
       a.source  AS source_a,
       b.source  AS source_b,
       count(*) FILTER (WHERE EXISTS (
           SELECT 1 FROM corr ca JOIN corr cb ON cb.entite = ca.entite AND cb.code = ca.code
           WHERE ca.entite = a.entite AND ca.source = a.source AND ca.identifiant = a.identifiant
             AND cb.source = b.source))                     AS identifiants_retrouves,
       count(*)                                             AS identifiants_source_a,
       round(100.0 * count(*) FILTER (WHERE EXISTS (
           SELECT 1 FROM corr ca JOIN corr cb ON cb.entite = ca.entite AND cb.code = ca.code
           WHERE ca.entite = a.entite AND ca.source = a.source AND ca.identifiant = a.identifiant
             AND cb.source = b.source)) / count(*), 1)      AS taux_pct,
       'identifiants de ' || a.source || ' retrouvés dans ' || b.source AS ce_que_compte_le_taux
FROM ids a
JOIN sources b ON b.entite = a.entite AND b.source <> a.source
GROUP BY a.entite, a.source, b.source
ORDER BY a.entite, a.source, b.source;

CREATE OR REPLACE VIEW travail.v_taux_identification AS
-- éCO2mix : demi-heures dont la région est connue du référentiel
SELECT 'électricité régionale' AS fait, 'demi-heures' AS compte,
       count(*) FILTER (WHERE c.code_region IS NOT NULL) AS numerateur, count(*) AS denominateur,
       round(100.0 * count(*) FILTER (WHERE c.code_region IS NOT NULL) / nullif(count(*), 0), 1) AS taux_pct,
       'demi-heures dont la région est rapprochée ÷ toutes les demi-heures' AS definition
FROM travail.electricite_region e
LEFT JOIN travail.correspondance_region c ON c.source = 'eco2mix' AND c.identifiant = e.code_region
UNION ALL
-- éCO2mix x températures : jours de consommation qui ont une température
SELECT 'électricité régionale × météo', 'jours-région',
       count(*) FILTER (WHERE t.code_region IS NOT NULL), count(*),
       round(100.0 * count(*) FILTER (WHERE t.code_region IS NOT NULL) / nullif(count(*), 0), 1),
       'jours-région de consommation ayant une température ÷ tous les jours-région'
FROM (SELECT DISTINCT code_region, date FROM travail.electricite_region) e
LEFT JOIN travail.correspondance_region ce ON ce.source = 'eco2mix' AND ce.identifiant = e.code_region
LEFT JOIN travail.correspondance_region ct ON ct.source = 'temperature' AND ct.code_region = ce.code_region
LEFT JOIN travail.temperature_region t ON t.code_region = ct.identifiant AND t.date = e.date
UNION ALL
-- Agence ORE : consommation dont le département est rapproché, en lignes puis en MWh
SELECT 'consommation annuelle (ORE)', 'lignes',
       count(*) FILTER (WHERE c.code_departement IS NOT NULL), count(*),
       round(100.0 * count(*) FILTER (WHERE c.code_departement IS NOT NULL) / nullif(count(*), 0), 1),
       'lignes dont le département est rapproché ÷ toutes les lignes'
FROM travail.conso_departement o
LEFT JOIN travail.correspondance_departement c ON c.source = 'ore' AND c.identifiant = o.code_departement
UNION ALL
SELECT 'consommation annuelle (ORE)', 'MWh',
       round(sum(o.conso_totale_mwh) FILTER (WHERE c.code_departement IS NOT NULL)), round(sum(o.conso_totale_mwh)),
       round(100.0 * sum(o.conso_totale_mwh) FILTER (WHERE c.code_departement IS NOT NULL) / nullif(sum(o.conso_totale_mwh), 0), 1),
       'MWh dont le département est rapproché ÷ tous les MWh'
FROM travail.conso_departement o
LEFT JOIN travail.correspondance_departement c ON c.source = 'ore' AND c.identifiant = o.code_departement
UNION ALL
-- ORE x INSEE : départements-années de consommation qui ont une population
SELECT 'consommation annuelle × population', 'départements-années',
       count(*) FILTER (WHERE p.code_departement IS NOT NULL), count(*),
       round(100.0 * count(*) FILTER (WHERE p.code_departement IS NOT NULL) / nullif(count(*), 0), 1),
       'départements-années de conso ayant une population INSEE ÷ tous les départements-années de conso'
FROM (SELECT DISTINCT code_departement, annee FROM travail.conso_departement) o
LEFT JOIN (SELECT DISTINCT code_departement, annee FROM travail.population_departement) p
       ON p.code_departement = o.code_departement AND p.annee = o.annee;

\echo
\echo '=== Taux de rapprochement, dans chaque sens ==='
SELECT * FROM travail.v_taux_rapprochement;
\echo '=== Taux d''identification des faits ==='
SELECT * FROM travail.v_taux_identification;
