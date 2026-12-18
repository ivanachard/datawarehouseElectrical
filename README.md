
# Projet BI : consommation et production d'électricité en France métropolitaine

Groupe de Télécom Saint Etienne : Enzo GARBI, Ibrahima TALLA, Ivan ACHARD
Projet BI créer en cours de gestion de donnée sur 20 heures

Le flux ETL suit la méthode du cours (L'Atelier Vert) : **sources → staging → zone de travail → entrepôt**, sous PostgreSQL dans Docker.

## 1. Le dossier

```
projet_conso_elec/
├── docker-compose.yml            serveur PostgreSQL 16 du projet (port 5433)
├── scripts/
│   ├── telecharger_sources.sh    télécharge toutes les sources et prépare les fichiers
│   ├── preparer_fichiers.py      prépare les fichiers à charger, lit l'Excel INSEE
│   ├── initialiser_base.sh       crée les schémas et les tables (efface tout)
│   └── charger.sh                fait passer toutes les données par la chaîne
├── sql/
│   ├── 00_initialiser.sql        schémas staging, travail, entrepot
│   ├── 10_staging.sql            tables brutes, colonnes techniques, procédure de chargement
│   ├── 11_charger_staging.sql    charge tous les fichiers + contrôle des nombres de lignes
│   ├── 20_travail.sql            fonctions de typage, tables typées, table de rejets
│   ├── 21_nettoyer.sql           typer, écarter, signaler + contrôle staging = travail + rejets
│   ├── 22_dedoublonner.sql       règle, paires, décisions, correspondance (régions, départements)
│   ├── 23_relier.sql             taux de rapprochement et taux d'identification
│   ├── 30_entrepot.sql           dimensions et faits (étoile)
│   └── 31_charger_entrepot.sql   remplit l'entrepôt + contrôles
└── donnees/
    ├── sources/                  fichiers téléchargés, tels quels
    └── *.csv                     fichiers prêts à charger (2021 → 2025)
```

## 2. Lancer le projet

Prérequis : Docker Desktop, `python3` et `pip3 install openpyxl`.

```bash
# 1. télécharger les sources et préparer les fichiers (quelques minutes)
bash scripts/telecharger_sources.sh

# 2. démarrer PostgreSQL
docker compose up -d

# 3. créer les schémas et les tables
bash scripts/initialiser_base.sh

# 4. charger toutes les données (2021 à 2025)
bash scripts/charger.sh
# la commande peut être relancée : elle ne duplique rien
```

Pour ouvrir une console SQL : `docker compose exec db psql -U projet -d conso_elec`.
Depuis DBeaver ou pgAdmin : hôte `localhost`, port `5433`, base `conso_elec`, utilisateur et mot de passe `projet`.

## 3. Les sources

| Table de staging | Source | Contenu chargé |
|---|---|---|
| `eco2mix_regional` | RTE éCO2mix régional consolidé (ODRÉ) | 2021-2025 |
| `eco2mix_national` | RTE éCO2mix national consolidé (ODRÉ) | 2021-2025 |
| `temperature_regionale` | Températures quotidiennes régionales (ODRÉ) | 2021-2025 |
| `ore_conso_departement` | Agence ORE, consommation annuelle par département | toutes les années (hors 2021-2025 écartées au nettoyage) |
| `population_departement` | INSEE, estimations de population (Excel) | feuilles 2021 à 2025 |
| `filosofi` | INSEE Filosofi 2023 (revenus) | 2023 |
| `jours_feries` | Etalab, jours fériés | référentiel complet |
| `vacances_scolaires` | Vacances scolaires par zone | référentiel complet |

**Toutes les données sont chargées en une seule fois (2021 → 2025).** Le projet n'utilise pas de lots : chaque chargement vide les tables puis recharge tout. Pour les sources ODRÉ, le fichier est un appel d'API filtré sur la période. Pour les autres sources, `preparer_fichiers.py` recopie les lignes sans les modifier.

## 4. Ce qu'on montre

| Critère | Où le voir |
|---|---|
| **1. La staging chargée, ses nombres de lignes vérifiés** | `SELECT * FROM staging.v_controle_chargement;` (fichier = staging pour chaque source) |
| **2. Nettoyage, rejets** | `SELECT * FROM travail.v_controle_nettoyage;` (staging = travail + écartées) et `travail.rejet` (source, ligne, motif, gravité) |
| **2. Dédoublonnage** | `travail.paire_region`, `travail.paire_departement` (score, règle, statut), `travail.decision`, `travail.correspondance_*` |
| **4. Liens entre sources, taux de rapprochement** | `SELECT * FROM travail.v_taux_rapprochement;` et `SELECT * FROM travail.v_taux_identification;` |

### Les règles de la staging (séance 10)
1. **Une table par source**, avec les colonnes du fichier sous leur nom. Pour l'Agence ORE, dont les en-têtes contiennent espaces et parenthèses, on a repris le nom officiel du champ dans l'API. Pour le tableur INSEE, les colonnes portent leur lettre Excel (`a` à `t`), parce que les en-têtes tiennent sur deux lignes fusionnées.
2. **Le format d'origine** : tout est en `text`, sans aucune conversion.
3. **Rien n'est rejeté** : les lignes de titre et de total de l'Excel, les quarts d'heure vides d'éCO2mix et les lignes de gaz entrent toutes en staging.
4. **Les colonnes techniques** `_source`, `_charge_le` et `_charge_par` sont remplies par leur `DEFAULT`. Une quatrième, `_id`, numérote les lignes dans l'ordre du fichier pour que la table de rejets puisse désigner une ligne précise.

Rejouer le chargement vide chaque table de staging, puis la recharge : rien n'est dupliqué.

### Le nettoyage (séance 11)
Chaque ligne reçoit **au plus un motif d'écart**. Une ligne **écartée** part dans `travail.rejet` et n'entre pas en zone de travail. Une ligne **signalée** reste en zone de travail, mais elle est notée dans `travail.rejet`.

Exemples de motifs :
- **Écartées** : quart d'heure sans mesure (éCO2mix national), filière gaz, outre-mer, années avant 2021, lignes de titre ou de total du tableur, niveaux géographiques Filosofi autres que le département, doublons.
- **Signalées** : consommation secrétisée (ORE), millésime 2021 de l'ORE calculé avec l'ancienne méthodologie, production illisible mise à vide.

### Dédoublonner et relier (séances 11 et 12)
**Les entités partagées** : la région (éCO2mix, températures, ORE) et le département (ORE, INSEE population, Filosofi).

**La règle** : même code INSEE, et un libellé proche une fois normalisé (`lower(unaccent(...))`), avec un score `similarity()` d'au moins 0,6. Une paire au même libellé mais à un code différent est toujours « à valider ».

**Les décisions humaines** se rangent dans `travail.decision` et sont rejouées à chaque chargement. **La règle de survie** : le libellé d'éCO2mix pour la région, celui de l'INSEE pour le département.

## 5. Le modèle (jalon 1, rappel)

| Fait | Grain (« une ligne par… ») | Type | Mesures |
|---|---|---|---|
| `fait_electricite_region` | région, jour et demi-heure | transaction (mesure par pas de temps) | conso, production par filière, pompage, échanges (MWh, additives) |
| `fait_electricite_france` | jour et demi-heure | idem | conso, production par filière, émissions tCO2 (additives) |
| `fait_meteo_region` | région et jour | instantané | tmin, tmax, tmoy (non additives), DJU (additive) |
| `fait_conso_annuelle` | département, année (31/12) et secteur | instantané périodique | conso MWh, nb de sites (additives) |
| `fait_population` | département, 1er janvier, sexe et classe d'âge | instantané périodique | population (semi-additive) |

**Les dimensions** : `dim_date` (cle_date AAAAMMJJ, fériés, vacances par zone, saison, type de jour), `dim_heure`, `dim_region`, `dim_departement` (en flocon vers `dim_region`, avec le niveau de vie médian et le taux de pauvreté en SCD 1), `dim_secteur` et `dim_groupe_age`.

Chaque dimension a une clé de substitution `cle_*`, sa clé naturelle (code INSEE) et un membre spécial `-1` (« inconnu »). Aucun taux n'est stocké dans un fait : l'intensité carbone se recalcule à la lecture (émissions ÷ production).

Le projet s'arrête à la construction de l'entrepôt : il n'y a pas de couche de restitution (KPI, tableau de bord).
