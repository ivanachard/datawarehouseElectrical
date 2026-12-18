-- =====================================================================
-- 21_nettoyer.sql : de la staging à la zone de travail (séance 11)
-- Usage : psql -U projet -d conso_elec -f /projet/sql/21_nettoyer.sql
--
-- Pour chaque source, toujours le même schéma :
--   1. on vide la table de travail (le script se rejoue) ;
--   2. on type chaque ligne, et on lui attribue au plus UN motif d'écart ;
--   3. les lignes écartées vont dans travail.rejet, les autres en zone de travail ;
--   4. les lignes gardées mais douteuses sont signalées dans travail.rejet.
-- Contrôle final : lignes en staging = lignes en travail + lignes écartées.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

TRUNCATE travail.rejet;

-- =====================================================================
-- 1. éCO2mix régional
-- =====================================================================
TRUNCATE travail.electricite_region;

CREATE TEMP TABLE t_reg ON COMMIT DROP AS
SELECT s._id,
       travail.code_region(s.code_insee_region)          AS code_region,
       nullif(trim(s.libelle_region), '')                AS libelle_region,
       travail.date_iso(s.date)                          AS date,
       travail.heure(s.heure)                            AS heure,
       travail.nombre(s.consommation)                    AS conso,
       travail.nombre(s.thermique)   AS thermique,  travail.nombre(s.nucleaire)   AS nucleaire,
       travail.nombre(s.eolien)      AS eolien,     travail.nombre(s.solaire)     AS solaire,
       travail.nombre(s.hydraulique) AS hydraulique, travail.nombre(s.pompage)    AS pompage,
       travail.nombre(s.bioenergies) AS bioenergies, travail.nombre(s.ech_physiques) AS ech,
       travail.nombre_valide(s.consommation) AS conso_ok,
       (    travail.nombre_valide(s.thermique)
        AND travail.nombre_valide(s.nucleaire)    AND travail.nombre_valide(s.eolien)
        AND travail.nombre_valide(s.solaire)      AND travail.nombre_valide(s.hydraulique)
        AND travail.nombre_valide(s.pompage)      AND travail.nombre_valide(s.bioenergies)
        AND travail.nombre_valide(s.ech_physiques)) AS nombres_ok
FROM staging.eco2mix_regional s;

CREATE TEMP TABLE t_reg_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN code_region IS NULL                  THEN 'code région absent'
    WHEN date IS NULL OR heure IS NULL        THEN 'date ou heure invalide'
    WHEN NOT conso_ok                         THEN 'consommation non numérique'
    WHEN conso IS NULL                        THEN 'consommation absente'
    WHEN date NOT BETWEEN travail.debut() AND travail.fin() THEN 'hors période d''analyse'
    WHEN row_number() OVER (PARTITION BY code_region, date, heure, conso IS NULL ORDER BY _id) > 1
                                              THEN 'doublon : même région, date et heure'
  END AS motif
FROM t_reg t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'eco2mix_regional', _id, motif, 'écartée' FROM t_reg_motif WHERE motif IS NOT NULL;

INSERT INTO travail.electricite_region
SELECT _id, code_region, libelle_region, date, heure, conso,
       thermique, nucleaire, eolien, solaire, hydraulique, pompage, bioenergies, ech
FROM t_reg_motif WHERE motif IS NULL;

-- signalée : une production illisible est mise à vide, la consommation est gardée
INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'eco2mix_regional', _id, 'production ou échange non numérique (mis à vide)', 'signalée'
FROM t_reg_motif WHERE motif IS NULL AND NOT nombres_ok;

-- =====================================================================
-- 2. éCO2mix national
--    La source publie une ligne par quart d'heure, mais une mesure par
--    demi-heure seulement : les quarts d'heure vides sont écartés.
-- =====================================================================
TRUNCATE travail.electricite_france;

CREATE TEMP TABLE t_nat ON COMMIT DROP AS
SELECT s._id, travail.date_iso(s.date) AS date, travail.heure(s.heure) AS heure,
       travail.nombre(s.consommation) AS conso,
       travail.nombre(s.fioul) AS fioul, travail.nombre(s.charbon) AS charbon, travail.nombre(s.gaz) AS gaz,
       travail.nombre(s.nucleaire) AS nucleaire, travail.nombre(s.eolien) AS eolien,
       travail.nombre(s.solaire) AS solaire, travail.nombre(s.hydraulique) AS hydraulique,
       travail.nombre(s.pompage) AS pompage, travail.nombre(s.bioenergies) AS bioenergies,
       travail.nombre(s.ech_physiques) AS ech, travail.nombre(s.taux_co2) AS taux_co2,
       travail.nombre_valide(s.consommation) AS conso_ok,
       (    travail.nombre_valide(s.fioul)
        AND travail.nombre_valide(s.charbon) AND travail.nombre_valide(s.gaz)
        AND travail.nombre_valide(s.nucleaire) AND travail.nombre_valide(s.eolien)
        AND travail.nombre_valide(s.solaire) AND travail.nombre_valide(s.hydraulique)
        AND travail.nombre_valide(s.pompage) AND travail.nombre_valide(s.bioenergies)
        AND travail.nombre_valide(s.ech_physiques) AND travail.nombre_valide(s.taux_co2)) AS nombres_ok
FROM staging.eco2mix_national s;

CREATE TEMP TABLE t_nat_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN date IS NULL OR heure IS NULL THEN 'date ou heure invalide'
    WHEN NOT conso_ok                  THEN 'consommation non numérique'
    WHEN conso IS NULL                 THEN 'quart d''heure sans mesure (une mesure par demi-heure)'
    WHEN date NOT BETWEEN travail.debut() AND travail.fin() THEN 'hors période d''analyse'
    WHEN row_number() OVER (PARTITION BY date, heure, conso IS NULL ORDER BY _id) > 1
                                       THEN 'doublon : même date et heure'
  END AS motif
FROM t_nat t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'eco2mix_national', _id, motif, 'écartée' FROM t_nat_motif WHERE motif IS NOT NULL;

INSERT INTO travail.electricite_france
SELECT _id, date, heure, conso, fioul, charbon, gaz, nucleaire, eolien, solaire,
       hydraulique, pompage, bioenergies, ech, taux_co2
FROM t_nat_motif WHERE motif IS NULL;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'eco2mix_national', _id, 'production ou taux non numérique (mis à vide)', 'signalée'
FROM t_nat_motif WHERE motif IS NULL AND NOT nombres_ok;

-- signalée : une mesure sans taux de CO2 (les émissions seront incomplètes)
INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'eco2mix_national', _id, 'taux de CO2 absent', 'signalée'
FROM t_nat_motif WHERE motif IS NULL AND taux_co2 IS NULL;

-- =====================================================================
-- 3. Températures régionales
-- =====================================================================
TRUNCATE travail.temperature_region;

CREATE TEMP TABLE t_tmp ON COMMIT DROP AS
SELECT s._id, travail.code_region(s.code_insee_region) AS code_region,
       nullif(trim(s.region), '') AS region, travail.date_iso(s.date) AS date,
       travail.nombre(s.tmin) AS tmin, travail.nombre(s.tmax) AS tmax, travail.nombre(s.tmoy) AS tmoy,
       travail.nombre_valide(s.tmin) AND travail.nombre_valide(s.tmax) AND travail.nombre_valide(s.tmoy) AS nombres_ok
FROM staging.temperature_regionale s;

CREATE TEMP TABLE t_tmp_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN code_region IS NULL           THEN 'code région absent'
    WHEN date IS NULL                  THEN 'date invalide'
    WHEN NOT nombres_ok                THEN 'valeur non numérique'
    WHEN tmoy IS NULL                  THEN 'température moyenne absente'
    WHEN date NOT BETWEEN travail.debut() AND travail.fin() THEN 'hors période d''analyse'
    WHEN row_number() OVER (PARTITION BY code_region, date, tmoy IS NULL ORDER BY _id) > 1
                                       THEN 'doublon : même région et même jour'
  END AS motif
FROM t_tmp t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'temperature_regionale', _id, motif, 'écartée' FROM t_tmp_motif WHERE motif IS NOT NULL;

INSERT INTO travail.temperature_region
SELECT _id, code_region, region, date, tmin, tmax, tmoy
FROM t_tmp_motif WHERE motif IS NULL;

-- =====================================================================
-- 4. Agence ORE : consommation annuelle par département
-- =====================================================================
TRUNCATE travail.conso_departement;

CREATE TEMP TABLE t_ore ON COMMIT DROP AS
SELECT s._id, nullif(trim(s.operateur), '') AS operateur,
       travail.normaliser(s.filiere) AS filiere_norm,
       CASE WHEN trim(s.annee) ~ '^\d{4}$' THEN trim(s.annee)::integer END AS annee,
       travail.code_departement(s.code_departement) AS code_departement,
       nullif(trim(s.nom_departement), '') AS nom_departement,
       travail.code_region(s.code_region) AS code_region,
       nullif(trim(s.nom_region), '') AS nom_region,
       nullif(trim(s.code_categorie_consommation), '') AS code_categorie,
       upper(nullif(trim(s.code_grand_secteur), '')) AS code_grand_secteur,
       nullif(trim(s.code_secteur_naf2), '') AS code_secteur_naf2,
       travail.nombre(s.nb_sites) AS nb_sites,
       travail.nombre(s.conso_totale_mwh) AS conso,
       travail.nombre(s.taux_de_chauffage_electrique) AS taux_chauffage,
       travail.nombre_valide(s.nb_sites) AND travail.nombre_valide(s.conso_totale_mwh)
         AND travail.nombre_valide(s.taux_de_chauffage_electrique) AS nombres_ok
FROM staging.ore_conso_departement s;

CREATE TEMP TABLE t_ore_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN filiere_norm IS DISTINCT FROM 'electricite' THEN 'hors périmètre : filière gaz'
    WHEN code_departement IS NULL      THEN 'code département absent'
    WHEN code_departement LIKE '97%'   THEN 'hors périmètre : outre-mer'
    WHEN annee IS NULL                 THEN 'année invalide'
    WHEN annee < extract(year FROM travail.debut()) THEN 'hors période d''analyse (avant 2021)'
    WHEN NOT nombres_ok                THEN 'valeur non numérique'
    WHEN row_number() OVER (PARTITION BY operateur, annee, code_departement, code_categorie,
                                         code_grand_secteur, code_secteur_naf2, filiere_norm
                            ORDER BY _id) > 1
                                       THEN 'doublon : même opérateur, département, année et secteur'
  END AS motif
FROM t_ore t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'ore_conso_departement', _id, motif, 'écartée' FROM t_ore_motif WHERE motif IS NOT NULL;

INSERT INTO travail.conso_departement
SELECT _id, operateur, annee, code_departement, nom_departement, code_region, nom_region,
       code_categorie, code_grand_secteur, code_secteur_naf2, nb_sites, conso, taux_chauffage
FROM t_ore_motif WHERE motif IS NULL;

-- signalées : gardées, mais à regarder
INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'ore_conso_departement', _id, 'consommation absente (secret statistique)', 'signalée'
FROM t_ore_motif WHERE motif IS NULL AND conso IS NULL;
INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'ore_conso_departement', _id, 'millésime 2021 : ancienne méthodologie ORE (rupture en 2022)', 'signalée'
FROM t_ore_motif WHERE motif IS NULL AND annee = 2021;

-- =====================================================================
-- 5. INSEE population : le tableur, ligne par ligne
--    Lignes de données : un code département en colonne A.
--    Colonnes : I à M = Hommes, O à S = Femmes, par classe d'âge ;
--    H, N, T = totaux (servent seulement au contrôle).
-- =====================================================================
TRUNCATE travail.population_departement;

CREATE TEMP TABLE t_pop ON COMMIT DROP AS
SELECT s._id, s.feuille, s.num_ligne_excel,
       CASE WHEN trim(s.a) ~ '^(\d{1,3}|2[AaBb])$' THEN travail.code_departement(s.a) END AS code_departement,
       nullif(trim(s.b), '') AS nom_departement,
       trim(coalesce(s.a, '')) AS col_a,
       CASE WHEN trim(s.feuille) ~ '^\d{4}$' THEN trim(s.feuille)::integer END AS annee,
       concat_ws('', s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j, s.k, s.l, s.m, s.n,
                 s.o, s.p, s.q, s.r, s.s, s.t) = '' AS vide,
       ARRAY[travail.nombre(s.i), travail.nombre(s.j), travail.nombre(s.k), travail.nombre(s.l), travail.nombre(s.m),
             travail.nombre(s.o), travail.nombre(s.p), travail.nombre(s.q), travail.nombre(s.r), travail.nombre(s.s)] AS valeurs,
       travail.nombre(s.h) AS total_ensemble
FROM staging.population_departement s;

CREATE TEMP TABLE t_pop_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN vide                                      THEN 'ligne vide du tableur'
    WHEN col_a ILIKE 'France%' OR col_a ILIKE 'DOM%' THEN 'ligne de total'
    WHEN col_a ILIKE 'Source%'                     THEN 'note de bas de tableau'
    WHEN code_departement IS NULL                  THEN 'titre ou en-tête du tableur'
    WHEN code_departement LIKE '97%'               THEN 'hors périmètre : outre-mer'
    WHEN annee IS NULL                             THEN 'feuille sans année'
    WHEN array_position(valeurs, NULL) IS NOT NULL THEN 'valeur non numérique ou absente'
    WHEN row_number() OVER (PARTITION BY annee, code_departement ORDER BY _id) > 1
                                                   THEN 'doublon : même département et même année'
  END AS motif
FROM t_pop t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'population_departement', _id, motif, 'écartée' FROM t_pop_motif WHERE motif IS NOT NULL;

INSERT INTO travail.population_departement
SELECT t._id, t.annee, t.code_departement, t.nom_departement, g.sexe, g.classe_age, t.valeurs[g.k]::integer
FROM t_pop_motif t
CROSS JOIN (VALUES
    (1, 'Hommes', '0 à 19 ans'), (2, 'Hommes', '20 à 39 ans'), (3, 'Hommes', '40 à 59 ans'),
    (4, 'Hommes', '60 à 74 ans'), (5, 'Hommes', '75 ans et plus'),
    (6, 'Femmes', '0 à 19 ans'), (7, 'Femmes', '20 à 39 ans'), (8, 'Femmes', '40 à 59 ans'),
    (9, 'Femmes', '60 à 74 ans'), (10, 'Femmes', '75 ans et plus')
) AS g(k, sexe, classe_age)
WHERE t.motif IS NULL;

-- signalée : le détail ne retombe pas sur la colonne Total du tableur
INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'population_departement', _id, 'détail différent du total du tableur', 'signalée'
FROM t_pop_motif
WHERE motif IS NULL
  AND total_ensemble IS DISTINCT FROM (SELECT sum(v) FROM unnest(valeurs) v);

-- =====================================================================
-- 6. INSEE Filosofi 2023 : on garde le niveau de vie médian et le taux de
--    pauvreté des départements de métropole
-- =====================================================================
TRUNCATE travail.revenu_departement;

CREATE TEMP TABLE t_fil ON COMMIT DROP AS
SELECT s._id, upper(trim(s.geo_object)) AS geo_object, upper(trim(s.filosofi_measure)) AS mesure,
       travail.code_departement(s.geo) AS code_departement,
       CASE WHEN trim(s.time_period) ~ '^\d{4}$' THEN trim(s.time_period)::integer END AS annee,
       travail.nombre(s.obs_value) AS valeur, travail.nombre_valide(s.obs_value) AS nombre_ok
FROM staging.filosofi s;

CREATE TEMP TABLE t_fil_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN geo_object IS DISTINCT FROM 'DEP'      THEN 'hors périmètre : niveau géographique ' || coalesce(geo_object, '?')
    WHEN mesure NOT IN ('MED_SL', 'PR_MD60')    THEN 'mesure non utilisée'
    WHEN code_departement IS NULL               THEN 'code département absent'
    WHEN code_departement LIKE '97%'            THEN 'hors périmètre : outre-mer'
    WHEN annee IS NULL                          THEN 'année invalide'
    WHEN NOT nombre_ok                          THEN 'valeur non numérique'
    -- le doublon se cherche parmi les lignes du même niveau géographique : sans
    -- geo_object, la région 84 ou une commune au même code passait avant le département 84
    WHEN row_number() OVER (PARTITION BY geo_object, code_departement, annee, mesure ORDER BY _id) > 1
                                                THEN 'doublon : même département, année et mesure'
  END AS motif
FROM t_fil t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'filosofi', _id, motif, 'écartée' FROM t_fil_motif WHERE motif IS NOT NULL;

INSERT INTO travail.revenu_departement
SELECT _id, code_departement, annee, mesure, valeur FROM t_fil_motif WHERE motif IS NULL;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'filosofi', _id, 'valeur absente (secret statistique)', 'signalée'
FROM t_fil_motif WHERE motif IS NULL AND valeur IS NULL;

-- =====================================================================
-- 7. Jours fériés et vacances scolaires
-- =====================================================================
TRUNCATE travail.jour_ferie;

CREATE TEMP TABLE t_fer ON COMMIT DROP AS
SELECT s._id, travail.date_iso(s.date) AS date, nullif(trim(s.nom_jour_ferie), '') AS nom,
       travail.normaliser(s.zone) AS zone
FROM staging.jours_feries s;

CREATE TEMP TABLE t_fer_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN zone IS DISTINCT FROM 'metropole' THEN 'hors périmètre : zone'
    WHEN date IS NULL                      THEN 'date invalide'
    WHEN nom IS NULL                       THEN 'libellé absent'
    WHEN date NOT BETWEEN travail.debut() AND travail.fin() THEN 'hors période d''analyse'
    WHEN row_number() OVER (PARTITION BY date ORDER BY _id) > 1 THEN 'doublon : même date'
  END AS motif
FROM t_fer t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'jours_feries', _id, motif, 'écartée' FROM t_fer_motif WHERE motif IS NOT NULL;
INSERT INTO travail.jour_ferie SELECT _id, date, nom FROM t_fer_motif WHERE motif IS NULL;

TRUNCATE travail.vacances;

CREATE TEMP TABLE t_vac ON COMMIT DROP AS
SELECT s._id, travail.date_iso(s.date) AS date,
       CASE lower(trim(s.vacances_zone_a)) WHEN 'true' THEN true WHEN 'false' THEN false END AS zone_a,
       CASE lower(trim(s.vacances_zone_b)) WHEN 'true' THEN true WHEN 'false' THEN false END AS zone_b,
       CASE lower(trim(s.vacances_zone_c)) WHEN 'true' THEN true WHEN 'false' THEN false END AS zone_c,
       nullif(trim(s.nom_vacances), '') AS nom
FROM staging.vacances_scolaires s;

CREATE TEMP TABLE t_vac_motif ON COMMIT DROP AS
SELECT t.*,
  CASE
    WHEN date IS NULL THEN 'date invalide'
    WHEN zone_a IS NULL OR zone_b IS NULL OR zone_c IS NULL THEN 'valeur vrai/faux invalide'
    WHEN date NOT BETWEEN travail.debut() AND travail.fin() THEN 'hors période d''analyse'
    WHEN row_number() OVER (PARTITION BY date ORDER BY _id) > 1 THEN 'doublon : même date'
  END AS motif
FROM t_vac t;

INSERT INTO travail.rejet (table_source, ligne, motif, gravite)
SELECT 'vacances_scolaires', _id, motif, 'écartée' FROM t_vac_motif WHERE motif IS NOT NULL;
INSERT INTO travail.vacances SELECT _id, date, zone_a, zone_b, zone_c, nom FROM t_vac_motif WHERE motif IS NULL;

COMMIT;

-- =====================================================================
-- Contrôle : pour chaque source, en staging = en travail + écartées
-- =====================================================================
\echo
\echo '=== Contrôle du nettoyage : staging = travail + écartées ==='
SELECT * FROM travail.v_controle_nettoyage;

\echo '=== Motifs des rejets ==='
SELECT table_source, gravite, motif, count(*) AS nb_lignes
FROM travail.rejet
GROUP BY table_source, gravite, motif
ORDER BY table_source, gravite, nb_lignes DESC;
