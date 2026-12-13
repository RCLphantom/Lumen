# Installer LUMEN depuis Safari, sans Sideloadly : ce qui est possible

Sur un iPhone non jailbreaké, **une app ne peut s'installer qu'avec une signature reconnue par Apple**. Il n'existe donc
pas d'installation « un simple lien dans Safari » à la fois gratuite, sans compte développeur et sans réglage particulier,
qui soit propre. Voici les vraies options.

| Option | Coût | Depuis Safari | Mode développeur | Durée | Verdict |
|---|---|---|---|---|---|
| **TestFlight** (lien public) | 99 $/an (programme Apple Developer) | Oui : lien → app TestFlight | Non | 90 jours par build, renouvelable | **La solution propre**. Le build est signé par Apple. |
| **Sideloadly / AltStore** (ce que tu fais) | Gratuit | Non (PC requis) | Oui | 7 jours, renouvelable | Gratuit et sûr. AltStore peut renouveler tout seul chaque semaine. |
| **Diffusion web UE** (Web Distribution) | Très élevé | Oui | Non | — | Réservée aux organisations établies dans l'UE avec garantie bancaire ou audit ; inaccessible à un particulier. |
| **Certificat entreprise détourné** (ce que font en général les sites de téléchargement direct) | « Gratuit » | Oui | Non | Révoqué régulièrement | **À éviter** : contraire aux règles d'Apple, révocations, et tu installes un profil de confiance d'un inconnu. Je ne le prépare pas. |

## Ce qui est prêt dans ce dépôt

* `.github/workflows/build.yml` : compilation + IPA non signé (ce que tu utilises déjà avec Sideloadly).
* `.github/workflows/testflight.yml` : envoi automatique vers TestFlight dès que tu as un compte développeur
  (secrets à créer, voir l'en-tête du fichier). **Non testé.**

## Mise en place TestFlight (le jour où tu prends le compte payant)

1. developer.apple.com/programs → **Enroll** (99 $/an, vérification d'identité).
2. App Store Connect → **Apps → +** : crée l'app LUMEN avec un identifiant unique (Bundle ID).
3. App Store Connect → Utilisateurs et accès → **Intégrations → Clés API** : crée une clé (rôle App Manager), télécharge le `.p8`.
4. Dans GitHub, crée les 5 secrets listés dans `testflight.yml`.
5. Onglet Actions → **Envoyer vers TestFlight** → Run workflow.
6. App Store Connect → TestFlight → **Groupe externe** → active **Lien public** (la première version passe une courte revue Apple).
7. Sur l'iPhone : ouvre le lien dans Safari → installe l'app **TestFlight** (gratuite) → **Installer** LUMEN.

## Garder la version gratuite sans y penser (AltStore)

AltStore + AltServer pour Windows réinstalle automatiquement l'app chaque semaine quand le PC allumé et l'iPhone sont sur le même Wi-Fi.
Il faut toujours le mode développeur sur l'iPhone, mais plus d'ouverture de Sideloadly toutes les semaines.
