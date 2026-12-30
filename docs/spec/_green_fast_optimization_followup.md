# Contrat de suivi GREEN & FAST et d'optimisation

**Statut :** décision de méthode / protocole, pas preuve de performance.

## 1. Séparer les questions

Chaque campagne doit répondre séparément à :
- correction : les sorties et effets observables sont-ils équivalents ?
- complexité : la transformation réduit-elle une borne asymptotique ou un volume de travail ?
- performance : les mesures appariées montrent-elles un effet sur la machine ciblée ?
- frugalité : CPU, mémoire, allocations, copies, I/O, réseau et énergie attribuable évoluent-ils ?
- compilation : coût de build, taille de code, temps d'élaboration et temps d'optimisation évoluent-ils ?

Un résultat positif sur une dimension ne prouve pas les autres.

## 2. Contrat de provenance

Une baseline publiable exige un HEAD et tree identifiés, un arbre propre avant/après, des hashes de fixtures, versions et options des outils, description de la machine, répétitions et échantillons bruts. Les fichiers générés sont classés et placés hors de l'arbre suivi lorsque possible. Toute source modifiée ou fichier non classé rend l'artefact non publiable. Les runs dirty peuvent rester utiles au diagnostic, sous étiquette explicite.

## 3. Contrat d'une passe d'optimisation

Chaque passe déclare : identifiant/version, IR accepté, analyses requises, préconditions, postconditions, effets, aliasing/ownership, budgets, échecs, invalidations d'analyses, provenance et méthode de vérification. Si une précondition ne peut être établie, la passe décline. Si la validation échoue, l'IR initial est conservé. Dry-run ne mute pas l'entrée.

La préservation sémantique est classée comme preuve formelle, témoin de réécriture vérifié, ou évidence différentielle bornée. Ces statuts ne sont pas interchangeables.

## 4. Priorités d'optimisation

1. TCO direct admissible : lowering en boucle, avec préservation des effets, continuations et ordre d'évaluation.
2. SCC : graphe clairsemé et algorithme itératif linéaire en V+E, avec comparaison à l'oracle dense.
3. Mémoire : instrumenter et comparer variantes récursive/itérative avant de modifier le chemin critique.
4. Constant folding : opt-in jusqu'à campagne appariée et validation complète.
5. Profiling : distinguer compilation, startup, CPU, wall, RSS, allocations, copies et énergie.

## 5. Règle de publication

Aucun gain FAST/GREEN ne peut être annoncé sans données appariées et incertitude. Les valeurs non mesurées sont null, jamais zéro. Les comparaisons entre langages doivent déclarer les différences d'algorithme, de runtime, de représentation numérique et de modèle mémoire.
