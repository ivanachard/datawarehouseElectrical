-- =====================================================================
-- 00_initialiser.sql : les trois zones du flux ETL (séance 10)
--   staging   : une copie brute des sources. On n'y fait rien.
--   travail   : typer, nettoyer, dédoublonner, relier (séances 11 et 12)
--   entrepot  : dimensions et faits (séances 13 et 14)
-- À lancer une seule fois. ATTENTION : efface tout ce qui existe.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS unaccent;   -- lower(unaccent(libelle))
CREATE EXTENSION IF NOT EXISTS pg_trgm;    -- similarity(a, b), de 0 à 1

DROP SCHEMA IF EXISTS restitution CASCADE;   -- ancien schéma des KPI, retiré du projet
DROP SCHEMA IF EXISTS entrepot    CASCADE;
DROP SCHEMA IF EXISTS travail     CASCADE;
DROP SCHEMA IF EXISTS staging     CASCADE;

CREATE SCHEMA staging;
CREATE SCHEMA travail;
CREATE SCHEMA entrepot;
