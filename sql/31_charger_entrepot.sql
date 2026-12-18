-- =====================================================================
-- 31_charger_entrepot.sql : de la zone de travail à l'entrepôt
-- Usage : psql -U projet -d conso_elec -f /projet/sql/31_charger_entrepot.sql
--
--   * les dimensions sont mises à jour (SCD 0 ou 1 : on insère, on écrase) ;
--   * les faits sont vidés puis rechargés : relancer le script ne
--     duplique rien (la clé primaire de chaque fait le garantit aussi) ;
--   * chaque code passe par la table de correspondance de la zone de travail ;
--     un code absent prend le membre -1, il reste dans les totaux.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- ---------------------------------------------------------------------
-- 1. dim_date : toute la période d'analyse (2021 -> 2025)
-- ---------------------------------------------------------------------
INSERT INTO entrepot.dim_date
SELECT to_char(d, 'YYYYMMDD')::integer,
       d,
       extract(year FROM d), extract(quarter FROM d), extract(month FROM d),
       (ARRAY['janvier','février','mars','avril','mai','juin','juillet','août',
              'septembre','octobre','novembre','décembre'])[extract(month FROM d)],
       extract(day FROM d),
       extract(isodow FROM d),
       (ARRAY['lundi','mardi','mercredi','jeudi','vendredi','samedi','dimanche'])[extract(isodow FROM d)],
       extract(isodow FROM d) >= 6,
       f.date IS NOT NULL,
       f.nom,
       coalesce(v.zone_a, false), coalesce(v.zone_b, false), coalesce(v.zone_c, false),
       CASE WHEN extract(month FROM d) IN (12, 1, 2) THEN 'Hiver'
            WHEN extract(month FROM d) IN (3, 4, 5)  THEN 'Printemps'
            WHEN extract(month FROM d) IN (6, 7, 8)  THEN 'Été'
            ELSE 'Automne' END,
       CASE WHEN f.date IS NOT NULL THEN 'Férié'
            WHEN extract(isodow FROM d) = 6 THEN 'Samedi'
            WHEN extract(isodow FROM d) = 7 THEN 'Dimanche'
            ELSE 'Ouvré' END
FROM generate_series(travail.debut(), travail.fin(), interval '1 day') AS g(ts)
CROSS JOIN LATERAL (SELECT g.ts::date AS d) x
LEFT JOIN travail.jour_ferie f ON f.date = x.d
LEFT JOIN travail.vacances   v ON v.date = x.d
ON CONFLICT (cle_date) DO UPDATE SET
    est_ferie = EXCLUDED.est_ferie, libelle_ferie = EXCLUDED.libelle_ferie,
    vacances_zone_a = EXCLUDED.vacances_zone_a, vacances_zone_b = EXCLUDED.vacances_zone_b,
    vacances_zone_c = EXCLUDED.vacances_zone_c, type_jour = EXCLUDED.type_jour;

-- ---------------------------------------------------------------------
-- 2. dim_heure : les 48 demi-heures
-- ---------------------------------------------------------------------
INSERT INTO entrepot.dim_heure
SELECT (extract(hour FROM h) * 100 + extract(minute FROM h))::smallint,
       h,
       -- libellé lisible : '0h', '0h30', '1h', '1h30'... '23h30'
       extract(hour FROM h)::integer || 'h'
         || CASE WHEN extract(minute FROM h) = 0 THEN '' ELSE lpad(extract(minute FROM h)::integer::text, 2, '0') END,
       extract(hour FROM h),
       CASE WHEN h < '06:00' THEN 'Nuit (0h-6h)'
            WHEN h < '12:00' THEN 'Matin (6h-12h)'
            WHEN h < '18:00' THEN 'Après-midi (12h-18h)'
            ELSE 'Soirée (18h-24h)' END
FROM generate_series('2000-01-01 00:00'::timestamp, '2000-01-01 23:30', interval '30 min') AS g(t)
CROSS JOIN LATERAL (SELECT g.t::time AS h) x
ON CONFLICT (cle_heure) DO UPDATE SET libelle = EXCLUDED.libelle, plage = EXCLUDED.plage;

-- ---------------------------------------------------------------------
-- 3. dim_region et dim_departement, depuis les référentiels (SCD 1)
--    zone de vacances : zone des académies de la région (réforme de 2016)
-- ---------------------------------------------------------------------
INSERT INTO entrepot.dim_region (code_region, nom_region, zone_vacances, dans_eco2mix)
SELECT r.code_region, r.nom_region,
       CASE r.code_region
            WHEN '11' THEN 'C' WHEN '76' THEN 'C'
            WHEN '27' THEN 'A' WHEN '75' THEN 'A' WHEN '84' THEN 'A'
            WHEN '94' THEN NULL                       -- la Corse a son propre calendrier
            ELSE 'B' END,
       EXISTS (SELECT 1 FROM travail.correspondance_region c
               WHERE c.source = 'eco2mix' AND c.code_region = r.code_region)
FROM travail.ref_region r
ON CONFLICT (code_region) DO UPDATE SET
    nom_region = EXCLUDED.nom_region, zone_vacances = EXCLUDED.zone_vacances,
    dans_eco2mix = EXCLUDED.dans_eco2mix;

INSERT INTO entrepot.dim_departement
       (code_departement, nom_departement, cle_region, niveau_vie_median, taux_pauvrete, millesime_revenu)
SELECT d.code_departement, coalesce(d.nom_departement, d.code_departement),
       coalesce(r.cle_region, -1),
       rv.niveau_vie, rv.pauvrete, rv.annee
FROM travail.ref_departement d
LEFT JOIN entrepot.dim_region r ON r.code_region = d.code_region
LEFT JOIN LATERAL (
    SELECT annee,
           max(valeur) FILTER (WHERE mesure = 'MED_SL')  AS niveau_vie,
           max(valeur) FILTER (WHERE mesure = 'PR_MD60') AS pauvrete
    FROM travail.revenu_departement v
    WHERE v.code_departement = d.code_departement
    GROUP BY annee ORDER BY annee DESC LIMIT 1
) rv ON true
ON CONFLICT (code_departement) DO UPDATE SET
    nom_departement = EXCLUDED.nom_departement, cle_region = EXCLUDED.cle_region,
    niveau_vie_median = EXCLUDED.niveau_vie_median, taux_pauvrete = EXCLUDED.taux_pauvrete,
    millesime_revenu = EXCLUDED.millesime_revenu;

-- ---------------------------------------------------------------------
-- 4. dim_secteur et dim_groupe_age
-- ---------------------------------------------------------------------
INSERT INTO entrepot.dim_secteur (code_secteur, libelle)
SELECT DISTINCT code_grand_secteur,
       CASE code_grand_secteur
            WHEN 'RESIDENTIEL' THEN 'Résidentiel' WHEN 'TERTIAIRE'   THEN 'Tertiaire'
            WHEN 'INDUSTRIE'   THEN 'Industrie'   WHEN 'AGRICULTURE' THEN 'Agriculture'
            WHEN 'INCONNU'     THEN 'Non affecté' ELSE initcap(code_grand_secteur) END
FROM travail.conso_departement
WHERE code_grand_secteur IS NOT NULL
ON CONFLICT (code_secteur) DO UPDATE SET libelle = EXCLUDED.libelle;

INSERT INTO entrepot.dim_groupe_age (sexe, classe_age, age_min, age_max)
SELECT DISTINCT sexe, classe_age,
       substring(classe_age FROM '^(\d+)')::smallint,
       substring(classe_age FROM 'à (\d+) ans')::smallint
FROM travail.population_departement
ON CONFLICT (sexe, classe_age) DO NOTHING;

-- ---------------------------------------------------------------------
-- 5. fait_electricite_region (MW x 0,5 h = MWh)
-- ---------------------------------------------------------------------
TRUNCATE entrepot.fait_electricite_region;

INSERT INTO entrepot.fait_electricite_region
SELECT coalesce(r.cle_region, -1),
       coalesce(d.cle_date, -1),
       coalesce(h.cle_heure, -1),
       e.consommation_mw * 0.5,
       coalesce(e.thermique_mw, 0) * 0.5,  coalesce(e.nucleaire_mw, 0) * 0.5,
       coalesce(e.eolien_mw, 0) * 0.5,     coalesce(e.solaire_mw, 0) * 0.5,
       coalesce(e.hydraulique_mw, 0) * 0.5, coalesce(e.bioenergies_mw, 0) * 0.5,
       coalesce(e.pompage_mw, 0) * 0.5,    coalesce(e.ech_physiques_mw, 0) * 0.5
FROM travail.electricite_region e
LEFT JOIN travail.correspondance_region c ON c.source = 'eco2mix' AND c.identifiant = e.code_region
LEFT JOIN entrepot.dim_region r ON r.code_region = c.code_region
LEFT JOIN entrepot.dim_date   d ON d.date = e.date
LEFT JOIN entrepot.dim_heure  h ON h.heure = e.heure;

-- ---------------------------------------------------------------------
-- 6. fait_electricite_france
-- ---------------------------------------------------------------------
TRUNCATE entrepot.fait_electricite_france;

INSERT INTO entrepot.fait_electricite_france
SELECT coalesce(d.cle_date, -1), coalesce(h.cle_heure, -1),
       x.conso, x.fioul, x.charbon, x.gaz, x.nucleaire, x.eolien, x.solaire, x.hydraulique, x.bioenergies,
       x.production,
       x.taux_co2 * x.production / 1000      -- g/kWh = kg/MWh ; kg / 1000 = t
FROM (
    SELECT e.date, e.heure, e.taux_co2_g_kwh AS taux_co2,
           e.consommation_mw * 0.5 AS conso,
           coalesce(e.fioul_mw, 0) * 0.5 AS fioul, coalesce(e.charbon_mw, 0) * 0.5 AS charbon,
           coalesce(e.gaz_mw, 0) * 0.5 AS gaz, coalesce(e.nucleaire_mw, 0) * 0.5 AS nucleaire,
           coalesce(e.eolien_mw, 0) * 0.5 AS eolien, coalesce(e.solaire_mw, 0) * 0.5 AS solaire,
           coalesce(e.hydraulique_mw, 0) * 0.5 AS hydraulique, coalesce(e.bioenergies_mw, 0) * 0.5 AS bioenergies,
           (coalesce(e.fioul_mw, 0) + coalesce(e.charbon_mw, 0) + coalesce(e.gaz_mw, 0)
          + coalesce(e.nucleaire_mw, 0) + coalesce(e.eolien_mw, 0) + coalesce(e.solaire_mw, 0)
          + coalesce(e.hydraulique_mw, 0) + coalesce(e.bioenergies_mw, 0)) * 0.5 AS production
    FROM travail.electricite_france e
) x
LEFT JOIN entrepot.dim_date  d ON d.date = x.date
LEFT JOIN entrepot.dim_heure h ON h.heure = x.heure;

-- ---------------------------------------------------------------------
-- 7. fait_meteo_region
-- ---------------------------------------------------------------------
TRUNCATE entrepot.fait_meteo_region;

INSERT INTO entrepot.fait_meteo_region
SELECT coalesce(r.cle_region, -1), coalesce(d.cle_date, -1),
       t.tmin, t.tmax, t.tmoy, greatest(0, 18 - t.tmoy)
FROM travail.temperature_region t
LEFT JOIN travail.correspondance_region c ON c.source = 'temperature' AND c.identifiant = t.code_region
LEFT JOIN entrepot.dim_region r ON r.code_region = c.code_region
LEFT JOIN entrepot.dim_date   d ON d.date = t.date;

-- ---------------------------------------------------------------------
-- 8. fait_conso_annuelle : somme des opérateurs et catégories, au 31/12
-- ---------------------------------------------------------------------
TRUNCATE entrepot.fait_conso_annuelle;

INSERT INTO entrepot.fait_conso_annuelle
SELECT coalesce(dp.cle_departement, -1),
       coalesce(d.cle_date, -1),
       coalesce(s.cle_secteur, -1),
       sum(o.conso_totale_mwh),
       sum(o.nb_sites),
       count(*) FILTER (WHERE o.conso_totale_mwh IS NULL)
FROM travail.conso_departement o
LEFT JOIN travail.correspondance_departement c ON c.source = 'ore' AND c.identifiant = o.code_departement
LEFT JOIN entrepot.dim_departement dp ON dp.code_departement = c.code_departement
LEFT JOIN entrepot.dim_date        d  ON d.date = make_date(o.annee, 12, 31)
LEFT JOIN entrepot.dim_secteur     s  ON s.code_secteur = o.code_grand_secteur
GROUP BY 1, 2, 3;

-- ---------------------------------------------------------------------
-- 9. fait_population : au 1er janvier
-- ---------------------------------------------------------------------
TRUNCATE entrepot.fait_population;

INSERT INTO entrepot.fait_population
SELECT coalesce(dp.cle_departement, -1), coalesce(d.cle_date, -1), coalesce(g.cle_groupe, -1),
       p.population
FROM travail.population_departement p
LEFT JOIN travail.correspondance_departement c ON c.source = 'insee_population' AND c.identifiant = p.code_departement
LEFT JOIN entrepot.dim_departement dp ON dp.code_departement = c.code_departement
LEFT JOIN entrepot.dim_date        d  ON d.date = make_date(p.annee, 1, 1)
LEFT JOIN entrepot.dim_groupe_age  g  ON g.sexe = p.sexe AND g.classe_age = p.classe_age;

COMMIT;

-- ---------------------------------------------------------------------
-- Contrôles : l'entrepôt dit-il la même chose que la zone de travail ?
-- ---------------------------------------------------------------------
\echo
\echo '=== Contrôle : lignes et totaux, zone de travail -> entrepôt ==='
SELECT 'électricité régionale' AS fait,
       (SELECT count(*) FROM travail.electricite_region) AS lignes_travail,
       (SELECT count(*) FROM entrepot.fait_electricite_region) AS lignes_entrepot,
       (SELECT round(sum(consommation_mw) * 0.5) FROM travail.electricite_region) AS total_travail_mwh,
       (SELECT round(sum(conso_mwh)) FROM entrepot.fait_electricite_region) AS total_entrepot_mwh
UNION ALL
SELECT 'électricité France',
       (SELECT count(*) FROM travail.electricite_france),
       (SELECT count(*) FROM entrepot.fait_electricite_france),
       (SELECT round(sum(consommation_mw) * 0.5) FROM travail.electricite_france),
       (SELECT round(sum(conso_mwh)) FROM entrepot.fait_electricite_france)
UNION ALL
SELECT 'météo régionale',
       (SELECT count(*) FROM travail.temperature_region),
       (SELECT count(*) FROM entrepot.fait_meteo_region), NULL, NULL
UNION ALL
SELECT 'consommation annuelle (MWh)',
       (SELECT count(*) FROM travail.conso_departement),
       (SELECT count(*) FROM entrepot.fait_conso_annuelle),
       (SELECT round(sum(conso_totale_mwh)) FROM travail.conso_departement),
       (SELECT round(sum(conso_mwh)) FROM entrepot.fait_conso_annuelle)
UNION ALL
SELECT 'population',
       (SELECT count(*) FROM travail.population_departement),
       (SELECT count(*) FROM entrepot.fait_population),
       (SELECT sum(population) FROM travail.population_departement),
       (SELECT sum(population) FROM entrepot.fait_population);

\echo '=== Lignes de faits rattachées à un membre « inconnu » (-1) ==='
SELECT 'électricité régionale' AS fait, count(*) FILTER (WHERE cle_region = -1 OR cle_date = -1 OR cle_heure = -1) AS lignes_inconnues, count(*) AS lignes
FROM entrepot.fait_electricite_region
UNION ALL
SELECT 'météo régionale', count(*) FILTER (WHERE cle_region = -1 OR cle_date = -1), count(*)
FROM entrepot.fait_meteo_region
UNION ALL
SELECT 'consommation annuelle', count(*) FILTER (WHERE cle_departement = -1 OR cle_date = -1 OR cle_secteur = -1), count(*)
FROM entrepot.fait_conso_annuelle
UNION ALL
SELECT 'population', count(*) FILTER (WHERE cle_departement = -1 OR cle_date = -1 OR cle_groupe = -1), count(*)
FROM entrepot.fait_population;
