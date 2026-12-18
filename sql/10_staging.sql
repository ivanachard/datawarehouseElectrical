-- =====================================================================
-- 10_staging.sql : la zone de staging (séance 10)
-- Les quatre règles du cours :
--   1. une table par source, avec les colonnes du fichier, sous leur nom ;
--   2. le format d'origine : tout en text, sans conversion ;
--   3. rien de rejeté : doublons, lignes de total, codes inconnus, tout entre ;
--   4. des colonnes techniques, remplies par leur DEFAULT :
--        _source     le fichier chargé (eco2mix_regional.csv)
--        _charge_le  la date et l'heure du chargement
--        _charge_par le programme qui a chargé
--      + _id, numéro technique de la ligne, dans l'ordre du fichier :
--        il permet à la table de rejets (séance 11) de désigner une ligne précise.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Le catalogue des sources : d'où vient chaque fichier, et comment le lire
-- ---------------------------------------------------------------------
CREATE TABLE staging.source (
    ordre          integer PRIMARY KEY,
    table_staging  text NOT NULL UNIQUE,
    fichier        text NOT NULL,          -- nom du fichier dans donnees/
    delimiteur     text NOT NULL,
    producteur     text NOT NULL,
    origine        text NOT NULL,          -- l'adresse ou l'appel exact
    description    text
);

INSERT INTO staging.source VALUES
 (1, 'eco2mix_regional', 'eco2mix_regional.csv', ';', 'RTE via ODRÉ',
  'GET https://odre.opendatasoft.com/api/explore/v2.1/catalog/datasets/eco2mix-regional-cons-def/exports/csv (select et where de la période : voir scripts/telecharger_sources.sh)',
  'Consommation, production par filière et échanges, par région et par demi-heure (MW)'),
 (2, 'eco2mix_national', 'eco2mix_national.csv', ';', 'RTE via ODRÉ',
  'GET https://odre.opendatasoft.com/api/explore/v2.1/catalog/datasets/eco2mix-national-cons-def/exports/csv (select et where de la période)',
  'Consommation, production par filière et taux de CO2, France, par quart d''heure (MW)'),
 (3, 'temperature_regionale', 'temperature_regionale.csv', ';', 'ODRÉ',
  'GET https://odre.opendatasoft.com/api/explore/v2.1/catalog/datasets/temperature-quotidienne-regionale/exports/csv (where de la période)',
  'Températures minimale, maximale et moyenne, par région et par jour'),
 (4, 'ore_conso_departement', 'ore_conso_departement.csv', ',', 'Agence ORE',
  'GET https://opendata.agenceore.fr/data-fair/api/v1/datasets/consommation-annuelle-d-electricite-et-gaz-par-departement/convert',
  'Consommation annuelle d''électricité et de gaz par opérateur, département, année et secteur'),
 (5, 'population_departement', 'population_departement.csv', ';', 'INSEE',
  'https://www.insee.fr/fr/statistiques/fichier/8721456/estim-pop-dep-sexe-gca-1975-2026.xlsx (feuilles de l''année, lues par scripts/preparer_fichiers.py)',
  'Estimations de population au 1er janvier par département, sexe et grande classe d''âge'),
 (6, 'filosofi', 'filosofi_2023.csv', ';', 'INSEE',
  'https://www.insee.fr/fr/statistiques/fichier/8984752/FILOSOFI_CC_csv.zip (DS_FILOSOFI_CC_2023_data.csv)',
  'Indicateurs de revenus et de pauvreté 2023, tous niveaux géographiques'),
 (7, 'jours_feries', 'jours_feries_metropole.csv', ',', 'Etalab',
  'https://raw.githubusercontent.com/etalab/jours-feries-france-data/gh-pages/csv/jours_feries_metropole.csv',
  'Jours fériés en métropole'),
 (8, 'vacances_scolaires', 'vacances_scolaires.csv', ',', 'data.gouv.fr (A. Augusti)',
  'https://raw.githubusercontent.com/AntoineAugusti/vacances-scolaires/master/data.csv',
  'Vacances scolaires par zone, une ligne par jour');

-- ---------------------------------------------------------------------
-- Les tables de staging : colonnes du fichier (text), puis colonnes techniques
-- ---------------------------------------------------------------------

-- 1. RTE éCO2mix régional (colonnes sous leur nom ODRÉ)
CREATE TABLE staging.eco2mix_regional (
    code_insee_region text, libelle_region text, date text, heure text, date_heure text,
    consommation text, thermique text, nucleaire text, eolien text, solaire text,
    hydraulique text, pompage text, bioenergies text, ech_physiques text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 2. RTE éCO2mix national
CREATE TABLE staging.eco2mix_national (
    date text, heure text, date_heure text, consommation text,
    fioul text, charbon text, gaz text, nucleaire text, eolien text, solaire text,
    hydraulique text, pompage text, bioenergies text, ech_physiques text, taux_co2 text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 3. ODRÉ température quotidienne régionale
CREATE TABLE staging.temperature_regionale (
    date text, code_insee_region text, region text, tmin text, tmax text, tmoy text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 4. Agence ORE : les 42 colonnes du fichier, dans son ordre.
--    Les en-têtes du fichier contiennent des espaces et des accents
--    (« Code Département », « Conso totale (MWh) ») : on reprend le nom
--    de champ officiel du jeu de données (sa clé dans l'API data-fair).
CREATE TABLE staging.ore_conso_departement (
    operateur text, filiere text, annee text, code_departement text, nom_departement text,
    code_region text, nom_region text, code_categorie_consommation text,
    code_grand_secteur text, code_secteur_naf2 text, nb_sites text,
    conso_totale_mwh text, conso_moyenne_mwh text, nombre_de_mailles_secretisees text,
    part_thermosensible text,
    conso_totale_a_usages_thermosensibles_mwh text,
    conso_totale_a_usages_non_thermosensibles_mwh text,
    thermosensibilite_totale_kwh_dju text,
    conso_totale_corrigee_alea_climatique_thermosensibles_mwh text,   -- nom raccourci (63 caractères max.)
    conso_moyenne_a_usages_thermosensibles_mwh text,
    conso_moyenne_a_usages_non_thermosensibles_mwh text,
    thermosensibilite_moyenne_kwh_dju text,
    conso_moyenne_corrigee_alea_climatique_thermosensibles_mwh text,  -- nom raccourci (63 caractères max.)
    dju_a_tr text, dju_a_tn text, nombre_d_habitants text,
    taux_de_logements_collectifs text, taux_de_residences_principales text,
    superficie_des_logements_30_m2 text, superficie_des_logements_30_a_40_m2 text,
    superficie_des_logements_40_a_60_m2 text, superficie_des_logements_60_a_80_m2 text,
    superficie_des_logements_80_a_100_m2 text, superficie_des_logements_100_m2 text,
    residences_principales_avant_1919 text, residences_principales_de_1919_a_1945 text,
    residences_principales_de_1946_a_1970 text, residences_principales_de_1971_a_1990 text,
    residences_principales_de_1991_a_2005 text, residences_principales_de_2006_a_2018 text,
    residences_principales_apres_2019 text, taux_de_chauffage_electrique text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 5. INSEE population : le tableur tel quel (séance 10, « Un tableur »).
--    Toutes les lignes de chaque feuille : titre, en-têtes sur deux lignes,
--    cellules fusionnées (vides sauf la première), lignes de total.
--    Les colonnes portent la lettre de la colonne Excel, car les en-têtes
--    du classeur tiennent sur deux lignes fusionnées.
CREATE TABLE staging.population_departement (
    feuille text, num_ligne_excel text,
    a text, b text, c text, d text, e text, f text, g text, h text, i text, j text,
    k text, l text, m text, n text, o text, p text, q text, r text, s text, t text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 6. INSEE Filosofi 2023 (format long : une ligne par territoire et par mesure)
CREATE TABLE staging.filosofi (
    geo text, geo_object text, filosofi_measure text, unit_mult text, unit_measure text,
    conf_status text, obs_status text, time_period text, obs_value text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 7. Jours fériés
CREATE TABLE staging.jours_feries (
    date text, annee text, zone text, nom_jour_ferie text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- 8. Vacances scolaires
CREATE TABLE staging.vacances_scolaires (
    date text, vacances_zone_a text, vacances_zone_b text, vacances_zone_c text, nom_vacances text,
    _source     text        NOT NULL DEFAULT current_setting('etl.source'),
    _charge_le  timestamptz NOT NULL DEFAULT now(),
    _charge_par text        NOT NULL DEFAULT current_setting('etl.script'),
    _id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
);

-- ---------------------------------------------------------------------
-- Le journal : pour chaque fichier chargé, ses lignes et celles de la staging
-- ---------------------------------------------------------------------
CREATE TABLE staging.journal_chargement (
    id                 integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_staging      text    NOT NULL,
    source             text    NOT NULL,
    nb_lignes_fichier  bigint  NOT NULL,   -- enregistrements du fichier, en-tête exclu
    nb_lignes_staging  bigint  NOT NULL,   -- ce que COPY a inséré
    charge_le          timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- La procédure de chargement
--   * lit le catalogue, et charge chaque fichier présent dans donnees/ ;
--   * vide d'abord la table de staging : on recharge tout, on peut rejouer ;
--   * COPY, sans lister les colonnes techniques : elles prennent leur DEFAULT ;
--   * compte les lignes du fichier, et note les deux nombres dans le journal.
-- Le COPY côté serveur lit les fichiers du conteneur (/projet/donnees).
-- ---------------------------------------------------------------------
CREATE PROCEDURE staging.charger(p_racine text DEFAULT '/projet/donnees')
LANGUAGE plpgsql AS $$
DECLARE
    s         record;
    v_chemin  text;
    v_cols    text;
    v_n       bigint;
    v_nf      bigint;
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS _lignes_fichier (l text);

    FOR s IN SELECT * FROM staging.source ORDER BY ordre LOOP
        v_chemin := p_racine || '/' || s.fichier;

        IF pg_stat_file(v_chemin, true) IS NULL THEN
            RAISE NOTICE '% : absent, ignoré', s.fichier;
            CONTINUE;
        END IF;

        -- les valeurs que les DEFAULT des colonnes techniques vont lire
        PERFORM set_config('etl.source', s.fichier,                 true);
        PERFORM set_config('etl.script', 'staging.charger (sql/11)', true);

        -- rejouer le chargement : on vide la table, puis on recharge le fichier
        -- (RESTART IDENTITY : les _id repartent de 1, dans l'ordre du fichier)
        EXECUTE format('TRUNCATE staging.%I RESTART IDENTITY', s.table_staging);

        -- les colonnes du fichier, dans l'ordre de la table (sans les colonnes techniques)
        SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position)
          INTO v_cols
          FROM information_schema.columns
         WHERE table_schema = 'staging' AND table_name = s.table_staging
           AND column_name NOT LIKE '\_%';

        EXECUTE format('COPY staging.%I (%s) FROM %L WITH (FORMAT csv, DELIMITER %L, HEADER true, ENCODING %L)',
                       s.table_staging, v_cols, v_chemin, s.delimiteur, 'UTF8');
        GET DIAGNOSTICS v_n = ROW_COUNT;

        -- le nombre d'enregistrements du fichier, compté indépendamment des colonnes :
        -- chaque enregistrement entier tient dans un seul champ (séparateur improbable),
        -- les guillemets sont respectés (un nom sur plusieurs lignes reste UN enregistrement)
        TRUNCATE _lignes_fichier;
        EXECUTE format('COPY _lignes_fichier FROM %L WITH (FORMAT csv, DELIMITER %L, QUOTE %L)',
                       v_chemin, chr(31), '"');
        SELECT count(*) - 1 INTO v_nf FROM _lignes_fichier;   -- moins l'en-tête

        INSERT INTO staging.journal_chargement (table_staging, source, nb_lignes_fichier, nb_lignes_staging)
        VALUES (s.table_staging, s.fichier, v_nf, v_n);

        RAISE NOTICE '% : fichier % lignes, staging % lignes', s.fichier, v_nf, v_n;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- Le contrôle : lignes du fichier = lignes en staging
-- (dernier chargement de chaque fichier)
-- ---------------------------------------------------------------------
CREATE VIEW staging.v_controle_chargement AS
WITH dernier AS (
    SELECT DISTINCT ON (table_staging) *
    FROM staging.journal_chargement
    ORDER BY table_staging, charge_le DESC, id DESC
)
SELECT d.table_staging, d.source, d.nb_lignes_fichier, d.nb_lignes_staging,
       d.nb_lignes_fichier - d.nb_lignes_staging AS ecart,
       CASE WHEN d.nb_lignes_fichier = d.nb_lignes_staging THEN 'OK' ELSE 'ÉCART' END AS statut,
       d.charge_le
FROM dernier d
ORDER BY d.table_staging;
