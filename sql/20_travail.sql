-- =====================================================================
-- 20_travail.sql : la zone de travail (séances 11 et 12) - création des tables
--   * des fonctions de typage qui ne plantent jamais : une valeur
--     impossible à convertir rend NULL, et la ligne part dans les rejets ;
--   * une table typée par source ;
--   * la table de rejets : source, ligne, motif, gravité.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Fonctions de typage et de normalisation (séance 11, « Du brut au typé »)
-- ---------------------------------------------------------------------

-- '89,70' -> 89.70 ; '1 234' -> 1234 ; '' -> NULL ; 'abc' -> NULL
CREATE FUNCTION travail.nombre(t text) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN x ~ '^[-+]?[0-9]+(\.[0-9]+)?$' THEN x::numeric END
    FROM (SELECT replace(replace(replace(replace(nullif(trim(t), ''), ',', '.'), ' ', ''),
                         chr(160), ''), chr(8239), '') AS x) s
$$;

-- vrai si la valeur est vide ou convertible en nombre
CREATE FUNCTION travail.nombre_valide(t text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT nullif(trim(t), '') IS NULL OR travail.nombre(t) IS NOT NULL
$$;

-- 'AAAA-MM-JJ' -> date ; date impossible (2024-02-30) ou format inconnu -> NULL
CREATE FUNCTION travail.date_iso(t text) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
        WHEN t ~ '^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$'
         AND substr(t, 9, 2)::integer <= extract(day FROM
               make_date(substr(t, 1, 4)::integer, substr(t, 6, 2)::integer, 1)
               + interval '1 month - 1 day')
        THEN t::date
    END
$$;

-- 'HH:MM' -> time
CREATE FUNCTION travail.heure(t text) RETURNS time
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN t ~ '^([01]\d|2[0-3]):[0-5]\d$' THEN t::time END
$$;

-- code département : '1' -> '01', '2a' -> '2A', '971' -> '971' (zéro initial perdu)
CREATE FUNCTION travail.code_departement(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT upper(lpad(nullif(trim(t), ''), 2, '0'))
$$;

-- code région : '84', 84 ou '84.0' -> '84'
CREATE FUNCTION travail.code_region(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT lpad(split_part(nullif(trim(t), ''), '.', 1), 2, '0')
$$;

-- libellé normalisé : sert à comparer, pas à afficher
-- « Côtes-d’Armor » et « COTES D'ARMOR » donnent tous deux « cotes d armor »
CREATE FUNCTION travail.normaliser(t text) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT nullif(trim(regexp_replace(lower(unaccent(coalesce(t, ''))), '[^a-z0-9]+', ' ', 'g')), '')
$$;

-- ---------------------------------------------------------------------
-- 2. La table de rejets : rien ne disparaît en silence
--   écartée  : n'entrera pas dans l'entrepôt (la ligne n'est pas en zone de travail)
--   signalée : entre, mais quelqu'un doit regarder (la ligne reste en zone de travail)
-- ---------------------------------------------------------------------
CREATE TABLE travail.rejet (
    id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_source  text    NOT NULL,          -- table de staging
    ligne         bigint  NOT NULL,          -- son _id en staging
    motif         text    NOT NULL,
    gravite       text    NOT NULL CHECK (gravite IN ('écartée', 'signalée')),
    detecte_le    timestamptz NOT NULL DEFAULT now(),
    UNIQUE (table_source, ligne, motif)
);
CREATE INDEX ON travail.rejet (table_source, gravite);

-- ---------------------------------------------------------------------
-- 3. Les sources typées. Chaque ligne garde son _id de staging.
-- ---------------------------------------------------------------------

-- RTE éCO2mix régional : une ligne par région, jour et demi-heure (MW)
CREATE TABLE travail.electricite_region (
    _id            bigint  NOT NULL,
    code_region    text    NOT NULL,
    libelle_region text,
    date           date    NOT NULL,
    heure          time    NOT NULL,
    consommation_mw  integer NOT NULL,
    thermique_mw     integer, nucleaire_mw integer, eolien_mw  integer, solaire_mw integer,
    hydraulique_mw   integer, pompage_mw   integer, bioenergies_mw integer,
    ech_physiques_mw integer,                  -- > 0 : la région importe
    UNIQUE (code_region, date, heure)
);

-- RTE éCO2mix national : une ligne par demi-heure (France métropolitaine)
CREATE TABLE travail.electricite_france (
    _id            bigint  NOT NULL,
    date           date    NOT NULL,
    heure          time    NOT NULL,
    consommation_mw integer NOT NULL,
    fioul_mw integer, charbon_mw integer, gaz_mw integer, nucleaire_mw integer,
    eolien_mw integer, solaire_mw integer, hydraulique_mw integer, pompage_mw integer,
    bioenergies_mw integer, ech_physiques_mw integer,
    taux_co2_g_kwh integer,
    UNIQUE (date, heure)
);

-- ODRÉ : une ligne par région et par jour
CREATE TABLE travail.temperature_region (
    _id         bigint  NOT NULL,
    code_region text    NOT NULL,
    region      text,
    date        date    NOT NULL,
    tmin        numeric, tmax numeric, tmoy numeric NOT NULL,
    UNIQUE (code_region, date)
);

-- Agence ORE, électricité, métropole : une ligne par opérateur, département,
-- année, catégorie et secteur
CREATE TABLE travail.conso_departement (
    _id                bigint  NOT NULL,
    operateur          text    NOT NULL,
    annee              integer NOT NULL,
    code_departement   text    NOT NULL,
    nom_departement    text,
    code_region        text,
    nom_region         text,
    code_categorie     text,
    code_grand_secteur text,
    code_secteur_naf2  text,
    nb_sites           numeric,
    conso_totale_mwh   numeric,               -- NULL si secrétisée
    taux_chauffage_electrique numeric
);

-- INSEE population, dépivotée : une ligne par département, année, sexe et classe d'âge
-- (les colonnes « Total » ne sont pas reprises : elles se recalculent)
CREATE TABLE travail.population_departement (
    _id              bigint  NOT NULL,          -- la ligne du tableur
    annee            integer NOT NULL,          -- population au 1er janvier
    code_departement text    NOT NULL,
    nom_departement  text,
    sexe             text    NOT NULL,
    classe_age       text    NOT NULL,
    population       integer NOT NULL,
    UNIQUE (annee, code_departement, sexe, classe_age)
);

-- INSEE Filosofi : une ligne par département, année et mesure
CREATE TABLE travail.revenu_departement (
    _id              bigint  NOT NULL,
    code_departement text    NOT NULL,
    annee            integer NOT NULL,
    mesure           text    NOT NULL,          -- MED_SL, PR_MD60
    valeur           numeric,
    UNIQUE (code_departement, annee, mesure)
);

-- Calendrier
CREATE TABLE travail.jour_ferie (
    _id   bigint  NOT NULL,
    date  date PRIMARY KEY,
    nom   text NOT NULL
);

CREATE TABLE travail.vacances (
    _id     bigint  NOT NULL,
    date    date PRIMARY KEY,
    zone_a  boolean NOT NULL,
    zone_b  boolean NOT NULL,
    zone_c  boolean NOT NULL,
    nom     text
);

-- ---------------------------------------------------------------------
-- 4. La période d'analyse : 2021 -> 2025
-- ---------------------------------------------------------------------
CREATE TABLE travail.parametre (
    nom    text PRIMARY KEY,
    valeur text NOT NULL
);
INSERT INTO travail.parametre VALUES
    ('debut_periode', '2021-01-01'),
    ('fin_periode',   '2025-12-31');

CREATE FUNCTION travail.debut() RETURNS date LANGUAGE sql STABLE AS
$$ SELECT valeur::date FROM travail.parametre WHERE nom = 'debut_periode' $$;
CREATE FUNCTION travail.fin() RETURNS date LANGUAGE sql STABLE AS
$$ SELECT valeur::date FROM travail.parametre WHERE nom = 'fin_periode' $$;

-- ---------------------------------------------------------------------
-- 5. Le contrôle après le chargement (séance 11) :
--    lignes en staging = lignes en zone de travail + lignes écartées
-- ---------------------------------------------------------------------
CREATE VIEW travail.v_controle_nettoyage AS
WITH en_staging AS (
              SELECT 'eco2mix_regional'       AS source, count(*) AS n FROM staging.eco2mix_regional
    UNION ALL SELECT 'eco2mix_national',       count(*) FROM staging.eco2mix_national
    UNION ALL SELECT 'temperature_regionale',  count(*) FROM staging.temperature_regionale
    UNION ALL SELECT 'ore_conso_departement',  count(*) FROM staging.ore_conso_departement
    UNION ALL SELECT 'population_departement', count(*) FROM staging.population_departement
    UNION ALL SELECT 'filosofi',               count(*) FROM staging.filosofi
    UNION ALL SELECT 'jours_feries',           count(*) FROM staging.jours_feries
    UNION ALL SELECT 'vacances_scolaires',     count(*) FROM staging.vacances_scolaires
),
en_travail AS (   -- une ligne de staging peut donner plusieurs lignes typées (population) : on compte les _id
              SELECT 'eco2mix_regional' AS source, count(DISTINCT _id) AS n FROM travail.electricite_region
    UNION ALL SELECT 'eco2mix_national',       count(DISTINCT _id) FROM travail.electricite_france
    UNION ALL SELECT 'temperature_regionale',  count(DISTINCT _id) FROM travail.temperature_region
    UNION ALL SELECT 'ore_conso_departement',  count(DISTINCT _id) FROM travail.conso_departement
    UNION ALL SELECT 'population_departement', count(DISTINCT _id) FROM travail.population_departement
    UNION ALL SELECT 'filosofi',               count(DISTINCT _id) FROM travail.revenu_departement
    UNION ALL SELECT 'jours_feries',           count(DISTINCT _id) FROM travail.jour_ferie
    UNION ALL SELECT 'vacances_scolaires',     count(DISTINCT _id) FROM travail.vacances
),
rejets AS (
    SELECT table_source AS source,
           count(DISTINCT ligne) FILTER (WHERE gravite = 'écartée')  AS ecartees,
           count(DISTINCT ligne) FILTER (WHERE gravite = 'signalée') AS signalees
    FROM travail.rejet GROUP BY 1
)
SELECT s.source,
       s.n                       AS en_staging,
       coalesce(t.n, 0)          AS en_travail,
       coalesce(r.ecartees, 0)   AS ecartees,
       coalesce(r.signalees, 0)  AS signalees,
       s.n - coalesce(t.n, 0) - coalesce(r.ecartees, 0) AS ecart,
       CASE WHEN s.n = coalesce(t.n, 0) + coalesce(r.ecartees, 0) THEN 'OK' ELSE 'ÉCART' END AS statut
FROM en_staging s
LEFT JOIN en_travail t ON t.source = s.source
LEFT JOIN rejets     r ON r.source = s.source
ORDER BY s.source;
