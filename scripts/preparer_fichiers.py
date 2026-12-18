"""
Prépare les fichiers à charger (période 2021-2025) dans donnees/, à partir des
fichiers téléchargés dans donnees/sources.

Aucune valeur n'est modifiée : on ne fait que recopier les fichiers sous le nom
attendu par la staging et, pour le classeur Excel de l'INSEE,
l'écrire en CSV tel quel, avec le nom de la feuille et le numéro de ligne Excel
(séance 10 : « exportez-le en CSV sans rien retoucher, ou lisez-le avec un programme »).

Usage : python3 scripts/preparer_fichiers.py      (depuis le dossier du projet)
Prérequis : pip3 install openpyxl
"""
import csv
import shutil
import sys
from pathlib import Path

# dossier des données : donnees/ du projet, ou celui passé en argument
RACINE = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "donnees"
SRC, SORTIE = RACINE / "sources", RACINE    # bruts dans donnees/sources, prêts dans donnees/


def recopier_ore():
    """Agence ORE : une ligne par opérateur x département x année x secteur.
    Toutes les années sont recopiées (le nettoyage écarte ensuite celles
    hors de la période 2021-2025).
    Le fichier contient des noms d'opérateur sur plusieurs lignes (entre guillemets) :
    on le lit donc enregistrement par enregistrement avec le module csv, et on
    réécrit chaque enregistrement à l'identique (mêmes valeurs, même séparateur)."""
    entree = SRC / "ore_conso_departement.csv"
    n1 = vides = 0
    with open(entree, encoding="utf-8", newline="") as f, \
         open(SORTIE / "ore_conso_departement.csv", "w", encoding="utf-8", newline="") as s1:
        lecteur = csv.reader(f)
        w1 = csv.writer(s1, lineterminator="\r\n")
        w1.writerow(next(lecteur))
        for enreg in lecteur:
            if not enreg or all(v == "" for v in enreg):
                vides += 1                    # ligne vide en fin de fichier : pas un enregistrement
                continue
            w1.writerow(enreg); n1 += 1
    print(f"  ORE : {n1} enregistrements recopiés"
          + (f" ({vides} ligne(s) vide(s) ignorée(s))" if vides else ""))


def excel_en_csv(classeur, feuilles, sortie, nb_colonnes=20):
    """Écrit les feuilles demandées en CSV (séparateur ;), toutes les lignes,
    avec feuille + num_ligne_excel + les colonnes a, b, c... telles qu'affichées."""
    from openpyxl import load_workbook
    wb = load_workbook(classeur, data_only=True)
    lettres = [chr(ord("a") + i) for i in range(nb_colonnes)]
    n = 0
    with open(sortie, "w", encoding="utf-8", newline="") as s:
        w = csv.writer(s, delimiter=";")
        w.writerow(["feuille", "num_ligne_excel"] + lettres)
        for nom in feuilles:
            ws = wb[nom]
            if ws.max_column > nb_colonnes:
                print(f"  ATTENTION : la feuille {nom} a {ws.max_column} colonnes, {nb_colonnes} attendues")
            lignes = list(ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=nb_colonnes))
            # on s'arrête à la dernière ligne qui contient quelque chose
            while lignes and all(c.value in (None, "") for c in lignes[-1]):
                lignes.pop()
            for i, cellules in enumerate(lignes, start=1):
                valeurs = []
                for c in cellules:
                    v = c.value
                    if v is None:
                        valeurs.append("")
                    elif isinstance(v, float) and v.is_integer():
                        valeurs.append(str(int(v)))
                    else:
                        valeurs.append(str(v))
                w.writerow([nom, i] + valeurs)
                n += 1
    print(f"  {sortie.name} : {n} lignes (feuilles {', '.join(feuilles)})")


def main():

    recopier_ore()

    classeur = SRC / "estim-pop-dep-sexe-gca-1975-2026.xlsx"
    excel_en_csv(classeur, ["2021", "2022", "2023", "2024", "2025"], SORTIE / "population_departement.csv")

    # Fichiers recopiés tels quels, sous le nom attendu par la staging
    shutil.copy(SRC / "DS_FILOSOFI_CC_2023_data.csv", SORTIE / "filosofi_2023.csv")
    shutil.copy(SRC / "jours_feries_metropole.csv", SORTIE / "jours_feries_metropole.csv")
    shutil.copy(SRC / "vacances_scolaires.csv", SORTIE / "vacances_scolaires.csv")
    print("  Filosofi, jours fériés et vacances : recopiés")


if __name__ == "__main__":
    main()
