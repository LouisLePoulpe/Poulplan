# PoulPlan

Calendrier personnel **local d'abord** de la famille **PoulApp**, pour
Android et Linux (KDE Plasma). Logiciel libre (GPL-3.0), utilisable sans
compte ni connexion ; la synchronisation entre appareils est facultative.

![Vue mois](docs/screenshots/month.png)

| Semaine | Agenda |
|---|---|
| ![Vue semaine](docs/screenshots/week.png) | ![Agenda](docs/screenshots/agenda.png) |

## Fonctions

- **Calendrier** : vues jour, semaine, mois, année et agenda ; événements sur
  la journée ou plusieurs jours, fuseaux horaires, glisser-déposer,
  chevauchements signalés.
- **Répétitions** : quotidiennes à annuelles, règles personnalisées (chaque
  lundi et jeudi, dernier vendredi du mois…), dates de début et de fin,
  modification d'une occurrence, de la série ou des suivantes, règle pour les
  jours fériés.
- **Rappels** multiples et reportables, même application fermée (alarmes
  exactes sur Android, icône de la zone de notification sous Linux).
- Jours fériés français (dont Alsace-Moselle), **vacances scolaires**,
  anniversaires (saisie, import VCF ou contacts Android), recherche avec
  filtres enregistrables, catégories et couleurs.
- **Pièces jointes**, **lieux sur la carte** (OpenStreetMap), temps de trajet
  en voiture, vélo ou à pied, cartes hors ligne ; recalcul hors ligne sur
  Android avec l'application libre [BRouter](https://f-droid.org/packages/btools.routingapp/).
- **Widgets** Android (Journée, À venir, Mois, thème clair et sombre) et KDE
  Plasma (Journée, À venir, Mois).
- **Sauvegardes** automatiques locales et cloud, restauration, export ICS ;
  **verrouillage** par code ou biométrie ; espace de stockage et nettoyage.
- **Avec les autres applis PoulApp** (facultatif) : les tâches datées de
  PoulPoints et les repas de PoulPitance s'affichent dans le calendrier ; les
  catégories sont les mêmes que dans PoulPoints.
- **Synchronisation facultative** (compte PoulApp, chiffré sur l'appareil avant
  l'envoi, ou serveur Supabase) : modifications enregistrées localement d'abord, fusion champ par champ, conflits soumis à
  l'utilisateur seulement quand ils sont réels.

## Installation

- **Android** : APK dans les
  [versions publiées](https://github.com/LouisLePoulpe/Poulplan/releases)
  (arm64). Bientôt sur F-Droid (fiche dans `fastlane/`, recette dans
  [`docs/PUBLICATION.md`](docs/PUBLICATION.md)).
- **Linux** : Flatpak (`linux/packaging/org.poulapp.poulplan.yml`), ou pour le
  développement `tool/install_linux_dev.sh` après `flutter build linux --release`.

## Développement

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # code généré Drift (commité)
flutter analyze
flutter test
flutter run -d linux                                   # sans cloud
flutter run -d linux --dart-define-from-file=.env      # avec un serveur Supabase (.env local, voir .env.example)
flutter run -d linux --dart-define=POUL_URL=… --dart-define=POUL_KEY=eb_pk_…   # avec le compte PoulApp
```

- Calendrier de démonstration (captures, essais) sans toucher au vrai :
  `dart run tool/demo_data.dart /tmp/poulplan-demo` puis
  `POULPLAN_DATA_DIR=/tmp/poulplan-demo flutter run -d linux`.
- Code commun à la famille : `poulapp/` (licence MIT), une copie ; il se modifie
  dans le dossier commun PoulApp.
- Cloud Supabase : scripts SQL et mise en place dans [`supabase/`](supabase/README.md).
- Documents : [cahier des charges](docs/SPEC.md),
  [feuille de route](docs/ROADMAP.md), [avancement](docs/PROGRESS.md),
  [décisions](docs/DECISIONS.md), [tests manuels](docs/TESTS_MANUELS.md),
  [licences des dépendances](docs/LICENSES.md).

## Données et services

Tout est stocké sur l'appareil (SQLite). Avec un compte PoulApp, facultatif, le
serveur commun (privé, pour un petit cercle) ne garde que des données chiffrées et
l'adresse e-mail du compte. Services réseau utilisés seulement
à la demande : recherche d'adresse [Nominatim](https://nominatim.org/),
trajets [OSRM de FOSSGIS](https://routing.openstreetmap.de/), fond de carte
[OpenFreeMap](https://openfreemap.org/) — données © contributeurs
OpenStreetMap. La liste des versions publiées des applis PoulApp est lue sur
GitHub en ouvrant « La famille Poulp » et, avec un compte PoulApp, à l'ouverture
de l'appli (au plus toutes les six heures) ; rien ne s'installe sans accord.
Aucune publicité, aucun pistage.

## Licence

GPL-3.0-or-later — voir [`LICENSE`](LICENSE).
