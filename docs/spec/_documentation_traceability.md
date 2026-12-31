# Contrat de traçabilité documentaire

**Statut au 2026-12-31 :** contrat de gouvernance partiellement outillé.
Les contrôles de liens, de build des deux livres, de rendu Mermaid/MathJax,
de numérotation et de structure XML SVG sont exécutés en CI via
`.github/workflows/book-links.yml`, `check_book_links.py` et
`check_book_render.py`. Sur 173 SVG inventoriés, 30 ont désormais reçu title/desc/accessible-name, dont 10 nouveaux dans cette révision. Le build du HEAD précédent avait compté 90 SVG incomplets ; le budget est abaissé à 80 après cette tranche. Le nouveau compte doit être confirmé par le build CI du HEAD courant.
La provenance des affirmations, l'exécutabilité de tous les exemples, la
fidélité sémantique des diagrammes et la fraîcheur des statuts ne sont pas
encore garanties automatiquement. Ce contrat ne certifie ni la vérité des
contenus ni la correction sémantique des illustrations.

## 1. Objectif

Maintenir une chaîne de traçabilité entre :

- exigences et décisions d'architecture ;
- spécifications normatives et descriptives ;
- code source et composants générés ;
- tests, doctests, benchmarks et preuves formelles ;
- documentation technique, livre, exemples et illustrations.

Un document peut expliquer une fonctionnalité sans qu'elle soit implémentée. Toute affirmation de maturité doit donc être reliée à une preuve du niveau approprié.

## 2. Sources de vérité

Chaque sujet doit désigner explicitement sa source de vérité. Les documents dérivés doivent pointer vers elle plutôt que recopier des contrats susceptibles de diverger. Pour les statuts courants, le code/tests/CI du commit visé font foi ; les snapshots historiques restent consultables mais ne sont pas promus en état actuel par une simple date de génération.

Ordre de référence :

1. sémantique normative versionnée et décisions acceptées ;
2. code et tests observables pour décrire l'état implémenté ;
3. résultats de validation reproductibles pour décrire ce qui a été testé ;
4. livre, guides et illustrations pour expliquer ces éléments.

En cas de contradiction, ne pas choisir silencieusement une version : ouvrir un écart, identifier le propriétaire du contrat et corriger les références dérivées.

## 3. Statuts épistémiques

Utiliser des statuts explicites et ne pas les assimiler :

- **planned** : intention ou travail futur ;
- **proposed** : proposition non acceptée ;
- **experimental** : prototype ou comportement à couverture limitée ;
- **implemented** : code présent, sans implication automatique de validation ;
- **tested** : test identifié exécuté avec résultat et environnement consignés ;
- **verified** : propriété contrôlée par une procédure identifiée et reproductible ;
- **formally-proved** : preuve acceptée par le vérificateur de confiance identifié ;
- **deprecated** : élément retiré ou remplacé, avec pointeur de migration.

Un statut doit préciser son périmètre. « Tested » ne signifie pas « verified » au-delà de l'assertion effectivement testée ; « verified » ne signifie pas « formally-proved ».

## 4. Fiche de traçabilité minimale

Pour chaque contrat ou exemple important, consigner lorsque pertinent :

- identifiant stable ;
- chemin et version/commit source ;
- exigences ou décisions couvertes ;
- composants et tests associés ;
- documents, chapitres et illustrations consommateurs ;
- statut et date de dernière vérification ;
- commande exacte, version des outils, entrées, sorties, stderr et code de sortie pour un exemple exécutable ;
- limites, exceptions connues et liens vers les issues ouvertes.

Les champs inconnus restent explicitement inconnus. Ne pas inventer une validation ou une provenance manquante.

## 5. Exemples et livre

Un exemple exécutable doit être testable indépendamment de sa mise en page. Le doctest compare au minimum la sortie standard et le code de sortie ; stderr est contrôlé lorsqu'il fait partie du contrat.

Le résultat doit être rattaché à un commit Heaven et à la toolchain utilisée. Les exemples non exécutables doivent être étiquetés comme pseudocode, notation conceptuelle ou extrait incomplet.

La progression pédagogique doit distinguer syntaxe du langage, couverture de l'interpréteur, couverture MIR, couverture des backends et fonctionnalités prospectives. Une illustration ne doit pas laisser entendre qu'un chemin est opérationnel lorsque le texte le qualifie de cible.

## 6. Illustrations et assets

Chaque illustration doit être classée comme :

- **normative** : exprime un contrat ou une relation qui doit correspondre à une spec versionnée ;
- **explicative** : aide à comprendre une notion sans ajouter de garantie ;
- **conceptuelle** : représente une direction ou une hypothèse, clairement signalée.

Pour chaque asset, conserver autant que possible : chemin, format, rôle, document consommateur, provenance/licence, texte alternatif ou description accessible, et statut de vérification.

Les contrôles automatisés vérifient actuellement le parsing XML, le viewBox, la présence conjointe de title/desc/accessible-name sous un budget de dette, ainsi que les liens et le rendu des livres. Le budget de 80 SVG incomplets est une dette mesurée, pas une conformité d'accessibilité. Ils ne démontrent pas à eux seuls que le dessin est sémantiquement fidèle. Les diagrammes normatifs nécessitent une revue par rapport au contrat source.

## 7. Contrôles automatisés

La CI doit progresser par contrôles déterministes et bornés :

1. liens internes et références de fichiers — contrôlés en CI ;
2. index et chemins d'assets — couverture partielle ;
3. SVG valides/viewBox et budget de métadonnées accessibles — contrôlés en CI ; budget abaissé de 90 à 80 après dix nouvelles descriptions ; détection d'orphelins et audit sémantique à compléter ;
4. fraîcheur des contenus générés ;
5. doctests et exemples exécutables ;
6. cohérence des statuts et des identifiants de traçabilité.

Le rapport doit fournir chemin, règle, sévérité, statut, et contexte utile. Les exceptions doivent être motivées, localisées, attribuées et, si possible, munies d'une date d'expiration. Les contrôles doivent être idempotents et ne pas modifier silencieusement les sources.

## 8. Mesure et validation

Avant d'ajouter un contrôle CI, établir une baseline reproductible : nombre de fichiers/liens/assets/exemples analysés, faux positifs connus, durée, CPU et mémoire lorsque disponibles.

Comparer les changements sur le même environnement et le même corpus. Une métrique non mesurée est absente, pas égale à zéro. Éviter les doublons entre contrôles existants et nouveaux.

Les validations doivent préciser le commit exact, les commandes, les versions, les résultats et les limites. Un passage CI valide uniquement les contrôles effectivement exécutés.

## 9. Limites et responsabilités

Les outils de documentation ne peuvent pas certifier automatiquement l'exactitude scientifique, la vérité d'une affirmation, la fidélité sémantique d'un diagramme ou la soundness d'une preuve. Ces propriétés nécessitent des revues, des tests ou un vérificateur formel adaptés.

Toute correction documentaire doit indiquer si elle corrige une erreur factuelle, une ambiguïté, un lien, un statut, une illustration ou une divergence de version. Les modifications doivent rester traçables avec leur justification et leurs validations.

## 10. Déploiement progressif

- **D0** : inventaire et baseline — engagé ; le livre v2 possède une carte éditoriale, la stdlib un inventaire machine-readable.
- **D1** : liens, index et existence des assets — contrôles CI actifs.
- **D2** : validation structurelle SVG et budget de métadonnées accessibles — contrôle CI actif, budget 80 après 30 remédiations sur 173 assets ; compte final en attente du nouveau build ; détection d'orphelins à compléter.
- **D3** : métadonnées et traçabilité des exemples — partiel ; #935 suit la référence stdlib et les exemples.
- **D4** : doctests, fraîcheur et rapports machine-readable.
- **D5** : revue de fidélité des diagrammes normatifs et mesure continue des coûts.

Chaque palier doit apporter fixtures positives/négatives, rapport reproductible et justification de son coût avant activation bloquante.
