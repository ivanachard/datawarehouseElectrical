-- =====================================================================
-- 22_dedoublonner.sql : une région, un département, quelle que soit la source
-- (séance 11 « Dédoublonner », séance 12 « Relier les sources »)
--
-- Les mêmes entités arrivent par plusieurs sources, chacune avec son code
-- et son libellé :
--   région      : éCO2mix (code_insee_region, libelle_region),
--                 températures (code_insee_region, region), Agence ORE (code_region, nom_region)
--   département : Agence ORE (code, nom), INSEE population (code, nom), Filosofi (code seul)
--
-- Les quatre temps du cours :
--   1. une règle  : le même code INSEE, et un libellé proche ;
--   2. des paires : chaque identifiant d'une source face au référentiel, avec un score
--                   similarity(libellé normalisé de la source, libellé normalisé du référentiel) ;
--   3. une décision : paire sûre acceptée d'office ; paire douteuse -> un humain tranche
--                   dans travail.decision (rejouée à chaque chargement) ;
--   4. la correspondance : chaque (source, identifiant) pointe vers une seule entité.
--
-- Se relance après chaque chargement : tout est recalculé, sauf les décisions humaines.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- ---------------------------------------------------------------------
-- Les décisions humaines : créées une fois, jamais effacées par le flux
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS travail.decision (
    entite       text NOT NULL CHECK (entite IN ('region', 'departement')),
    source       text NOT NULL,
    identifiant  text NOT NULL,
    code_ref     text NOT NULL,
    decision     text NOT NULL CHECK (decision IN ('acceptée', 'refusée')),
    decide_par   text NOT NULL DEFAULT current_user,
    decide_le    timestamptz NOT NULL DEFAULT now(),
    commentaire  text,
    PRIMARY KEY (entite, source, identifiant, code_ref)
);

DROP TABLE IF EXISTS travail.correspondance_region, travail.correspondance_departement,
                     travail.paire_region, travail.paire_departement,
                     travail.ref_region, travail.ref_departement,
                     travail.identifiant_region, travail.identifiant_departement
    CASCADE;   -- emporte les vues de 23_relier.sql, que ce script recrée

-- ---------------------------------------------------------------------
-- 1. Les identifiants de chaque source (libellé le plus fréquent par code)
-- ---------------------------------------------------------------------
CREATE TABLE travail.identifiant_region AS
SELECT source, identifiant, libelle, travail.normaliser(libelle) AS libelle_norm, nb_lignes
FROM (
    SELECT 'eco2mix' AS source, code_region AS identifiant,
           mode() WITHIN GROUP (ORDER BY libelle_region) AS libelle, count(*) AS nb_lignes
    FROM travail.electricite_region GROUP BY code_region
    UNION ALL
    SELECT 'temperature', code_region, mode() WITHIN GROUP (ORDER BY region), count(*)
    FROM travail.temperature_region GROUP BY code_region
    UNION ALL
    SELECT 'ore', code_region, mode() WITHIN GROUP (ORDER BY nom_region), count(*)
    FROM travail.conso_departement WHERE code_region IS NOT NULL GROUP BY code_region
) s;
ALTER TABLE travail.identifiant_region ADD PRIMARY KEY (source, identifiant);

CREATE TABLE travail.identifiant_departement AS
SELECT source, identifiant, libelle, travail.normaliser(libelle) AS libelle_norm, code_region, nb_lignes
FROM (
    SELECT 'ore' AS source, code_departement AS identifiant,
           mode() WITHIN GROUP (ORDER BY nom_departement) AS libelle,
           mode() WITHIN GROUP (ORDER BY code_region)     AS code_region, count(*) AS nb_lignes
    FROM travail.conso_departement GROUP BY code_departement
    UNION ALL
    SELECT 'insee_population', code_departement, mode() WITHIN GROUP (ORDER BY nom_departement), NULL, count(*)
    FROM travail.population_departement GROUP BY code_departement
    UNION ALL
    SELECT 'filosofi', code_departement, NULL, NULL, count(*)       -- Filosofi ne donne que le code
    FROM travail.revenu_departement GROUP BY code_departement
) s;
ALTER TABLE travail.identifiant_departement ADD PRIMARY KEY (source, identifiant);

-- ---------------------------------------------------------------------
-- 2. Les référentiels, avec leur règle de survie
--    région      : le libellé d'éCO2mix, à défaut celui de l'ORE, à défaut celui des températures
--    département : le libellé de l'INSEE (officiel), à défaut celui de l'ORE ;
--                  la région de rattachement vient de l'ORE (seule source qui la donne)
-- ---------------------------------------------------------------------
CREATE TABLE travail.ref_region AS
SELECT DISTINCT ON (identifiant)
       identifiant AS code_region, libelle AS nom_region, source AS source_libelle
FROM travail.identifiant_region
WHERE libelle IS NOT NULL
ORDER BY identifiant, CASE source WHEN 'eco2mix' THEN 1 WHEN 'ore' THEN 2 ELSE 3 END;
ALTER TABLE travail.ref_region ADD PRIMARY KEY (code_region);

CREATE TABLE travail.ref_departement AS
SELECT d.code_departement,
       (SELECT libelle FROM travail.identifiant_departement i
         WHERE i.identifiant = d.code_departement AND i.libelle IS NOT NULL
         ORDER BY CASE i.source WHEN 'insee_population' THEN 1 ELSE 2 END LIMIT 1) AS nom_departement,
       (SELECT code_region FROM travail.identifiant_departement i
         WHERE i.identifiant = d.code_departement AND i.source = 'ore') AS code_region
FROM (SELECT DISTINCT identifiant AS code_departement FROM travail.identifiant_departement) d;
ALTER TABLE travail.ref_departement ADD PRIMARY KEY (code_departement);

-- ---------------------------------------------------------------------
-- 3. Les paires candidates, et leur statut
--    Règle A (même code) : sûre si le libellé est proche (score >= 0,6)
--                          ou si la source n'a pas de libellé ; sinon à valider.
--    Règle B (même libellé, autre code) : toujours à valider : un code faux ?
-- ---------------------------------------------------------------------
CREATE TABLE travail.paire_region AS
SELECT i.source, i.identifiant, i.libelle AS libelle_source,
       r.code_region AS code_ref, r.nom_region AS libelle_ref,
       round(similarity(i.libelle_norm, travail.normaliser(r.nom_region))::numeric, 2) AS score,
       CASE WHEN i.identifiant = r.code_region THEN 'A : même code' ELSE 'B : même libellé, autre code' END AS regle
FROM travail.identifiant_region i
JOIN travail.ref_region r
  ON r.code_region = i.identifiant
  OR (i.libelle_norm = travail.normaliser(r.nom_region) AND r.code_region <> i.identifiant);

ALTER TABLE travail.paire_region ADD COLUMN statut text;
UPDATE travail.paire_region SET statut =
    CASE WHEN regle LIKE 'A%' AND (libelle_source IS NULL OR score >= 0.6) THEN 'sûre' ELSE 'à valider' END;

CREATE TABLE travail.paire_departement AS
SELECT i.source, i.identifiant, i.libelle AS libelle_source,
       r.code_departement AS code_ref, r.nom_departement AS libelle_ref,
       round(similarity(i.libelle_norm, travail.normaliser(r.nom_departement))::numeric, 2) AS score,
       CASE WHEN i.identifiant = r.code_departement THEN 'A : même code' ELSE 'B : même libellé, autre code' END AS regle
FROM travail.identifiant_departement i
JOIN travail.ref_departement r
  ON r.code_departement = i.identifiant
  OR (i.libelle_norm = travail.normaliser(r.nom_departement) AND r.code_departement <> i.identifiant);

ALTER TABLE travail.paire_departement ADD COLUMN statut text;
UPDATE travail.paire_departement SET statut =
    CASE WHEN regle LIKE 'A%' AND (libelle_source IS NULL OR score >= 0.6) THEN 'sûre' ELSE 'à valider' END;

-- ---------------------------------------------------------------------
-- 4. La correspondance : paires sûres + paires douteuses acceptées par un humain
--    Clé : le couple (source, identifiant) - un identifiant n'a de sens que dans sa source.
-- ---------------------------------------------------------------------
CREATE TABLE travail.correspondance_region AS
SELECT DISTINCT ON (p.source, p.identifiant) p.source, p.identifiant, p.code_ref AS code_region,
       CASE WHEN p.statut = 'sûre' THEN 'règle' ELSE 'décision humaine' END AS origine
FROM travail.paire_region p
LEFT JOIN travail.decision d
       ON d.entite = 'region' AND d.source = p.source AND d.identifiant = p.identifiant AND d.code_ref = p.code_ref
WHERE (p.statut = 'sûre' AND d.decision IS DISTINCT FROM 'refusée')
   OR d.decision = 'acceptée'
ORDER BY p.source, p.identifiant, (d.decision = 'acceptée') DESC NULLS LAST, p.score DESC;
ALTER TABLE travail.correspondance_region ADD PRIMARY KEY (source, identifiant);

CREATE TABLE travail.correspondance_departement AS
SELECT DISTINCT ON (p.source, p.identifiant) p.source, p.identifiant, p.code_ref AS code_departement,
       CASE WHEN p.statut = 'sûre' THEN 'règle' ELSE 'décision humaine' END AS origine
FROM travail.paire_departement p
LEFT JOIN travail.decision d
       ON d.entite = 'departement' AND d.source = p.source AND d.identifiant = p.identifiant AND d.code_ref = p.code_ref
WHERE (p.statut = 'sûre' AND d.decision IS DISTINCT FROM 'refusée')
   OR d.decision = 'acceptée'
ORDER BY p.source, p.identifiant, (d.decision = 'acceptée') DESC NULLS LAST, p.score DESC;
ALTER TABLE travail.correspondance_departement ADD PRIMARY KEY (source, identifiant);

COMMIT;

\echo
\echo '=== Paires par statut ==='
SELECT 'région' AS entite, statut, count(*) FROM travail.paire_region GROUP BY statut
UNION ALL
SELECT 'département', statut, count(*) FROM travail.paire_departement GROUP BY statut
ORDER BY 1, 2;

\echo '=== Paires à valider (sans décision) : à trancher dans travail.decision ==='
SELECT 'region' AS entite, p.source, p.identifiant, p.libelle_source, p.code_ref, p.libelle_ref, p.score, p.regle
FROM travail.paire_region p
WHERE p.statut = 'à valider'
  AND NOT EXISTS (SELECT 1 FROM travail.decision d WHERE d.entite = 'region' AND d.source = p.source
                  AND d.identifiant = p.identifiant AND d.code_ref = p.code_ref)
UNION ALL
SELECT 'departement', p.source, p.identifiant, p.libelle_source, p.code_ref, p.libelle_ref, p.score, p.regle
FROM travail.paire_departement p
WHERE p.statut = 'à valider'
  AND NOT EXISTS (SELECT 1 FROM travail.decision d WHERE d.entite = 'departement' AND d.source = p.source
                  AND d.identifiant = p.identifiant AND d.code_ref = p.code_ref);

-- Pour trancher une paire, par exemple :
-- INSERT INTO travail.decision (entite, source, identifiant, code_ref, decision, commentaire)
-- VALUES ('region', 'temperature', '93', '93', 'acceptée', 'apostrophe typographique, même région');
-- puis relancer ce script.
