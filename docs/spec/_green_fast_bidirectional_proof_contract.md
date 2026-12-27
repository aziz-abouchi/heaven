# Contrat Green & Fast pour compilation bidirectionnelle et preuves

**Date :** 2026-12-27  
**Statut :** décision d'architecture normative proposée ; mécanisation et implémentation incrémentales requises.  
**Périmètre :** Heaven, River, Hab, Core/MIR, tous les backends et tous les adaptateurs de langages.

## 1. Invariant directeur

La bidirectionnalité, la dualité et la preuve formelle sont des propriétés de correction, pas des prétextes à ajouter des couches coûteuses au chemin critique.

Heaven doit conserver simultanément :

- **Green** : travail évité, allocations bornées et explicites, artefacts compacts, cache déterministe, consommation mesurée ;
- **Fast** : démarrage, parsing, élaboration, compilation incrémentale et exécution rapides ;
- **Sound** : aucune transformation silencieusement non préservatrice ; aucune preuve revendiquée sans certificat lié au théorème exact ;
- **Dual** : les correspondances entre deux représentations ou deux mondes d'exécution ont des lois explicites et testables ;
- **Reversible where possible** : la provenance et les informations nécessaires au retour sont conservées sans gonfler systématiquement l'IR d'exécution.

La correction prime sur la vitesse. La vitesse doit être obtenue par conception du vérificateur, incrémentalité, spécialisation et réutilisation des certificats, jamais en affaiblissant une obligation.

## 2. Séparer trois chemins

Le système distingue trois chemins, partageant des formats stables mais pas nécessairement leur coût :

1. **Chemin d'exécution** : IR compact, code spécialisé, aucune recherche de preuve à l'exécution sauf demande explicite du programme.
2. **Chemin de certification** : certificats de passes, vérificateur petit et indépendant, obligations locales composables.
3. **Chemin de recherche** : SMT/SAT, e-graphs, CAS, induction, synthèse et tactiques. Ces moteurs proposent des témoins ; ils ne sont jamais dans le TCB simplement parce qu'ils ont trouvé une solution.

Le chemin rapide ne doit pas embarquer les moteurs de recherche. Il consomme des preuves déjà produites, ou des règles locales triviales vérifiables rapidement. La vérification des certificats reste obligatoire pour toute sortie portant le statut formel correspondant.

## 3. Niveaux de compilation et politique de confiance

Les modes sont explicites et ne doivent jamais être confondus :

| Mode | Travail autorisé | Résultat |
|---|---|---|
| `dev` | compilation rapide, diagnostics et tests ciblés | artefact marqué non certifié |
| `incremental-check` | réutilisation des certificats valides, vérification des dépendances modifiées | artefact certifié uniquement sur le périmètre couvert |
| `certified` | toutes les obligations requises par le profil sont vérifiées | artefact refusé si une obligation manque |
| `research` | recherche de témoins et exploration | aucune certification implicite |

Un mode ne peut pas promouvoir un résultat d'un niveau inférieur. Un artefact certifié enregistre le profil, le périmètre, le vérificateur, les axiomes, les hypothèses externes et les obligations non couvertes. Une compilation partiellement certifiée doit rester explicitement partielle.

Le profil de production doit choisir `certified` pour les composants dont la garantie formelle est exigée. Le mode `dev` préserve la boucle rapide mais ne doit jamais afficher [PROVED].

## 4. Certificats incrémentaux sans dette cachée

Un certificat de transformation est une donnée compacte et non exécutable. Il est lié à :

- l'identité canonique de l'entrée et de la sortie ;
- la règle et la version de passe ;
- le profil sémantique ;
- les types, effets, quantités et capacités concernés ;
- les dépendances exactes de l'obligation ;
- la version du vérificateur et du format ;
- les hypothèses et axiomes explicitement admis.

Le hash identifie un artefact ; il ne prouve pas sa correction.

### Cache sûr

Une entrée de cache n'est réutilisable que si toutes ses clés sémantiques correspondent. Une modification de source, de type, d'effet, de quantité, de profil, de règle, d'ABI ou de vérificateur invalide les certificats dépendants.

Le cache stocke les certificats et leurs dépendances, pas une simple réponse « déjà prouvé ». La vérification du certificat réutilisé reste nécessaire, sauf si l'artefact vérifié et son environnement de confiance sont eux-mêmes immuables et authentifiés selon un contrat explicite.

### Granularité

Préférer des obligations locales, composables et indexées par nœud/passe plutôt qu'une preuve monolithique du programme. Une preuve globale est construite comme composition des obligations locales et des hypothèses de frontière. Les preuves de fonctions indépendantes peuvent être vérifiées en parallèle.

Aucun certificat ne doit contenir de code exécutable fourni par le compilateur. Le vérificateur rejette les versions, règles, opcodes et hypothèses inconnus.

## 5. Compilation bidirectionnelle : relation avant fonction inverse

Une traduction entre Heaven et une cible n'est pas nécessairement une fonction bijective. Elle est définie par une relation versionnée :

`R_{A,B}(a,b; p)`

où `p` est le profil sémantique et le contrat de représentation. Chaque direction peut être une fonction partielle, une relation à plusieurs résultats ou un rejet explicite.

Quatre classes sont obligatoires :

1. **Exactement réversible** : aller-retour conserve l'identité sémantique et les annotations pertinentes.
2. **Réversible modulo normalisation** : le round-trip conserve la sémantique mais peut changer la forme canonique.
3. **Partiel** : seules les valeurs satisfaisant des préconditions explicites sont traduisibles.
4. **Avec perte** : certaines informations ne sont pas représentables ; la perte est nommée, quantifiée autant que possible et conservée dans la provenance.

Les traductions silencieusement avec perte sont interdites.

### Lois de round-trip

Pour les sous-domaines déclarés réversibles, vérifier :

- `decode(encode(a)) ≡ normalize_A(a)` ;
- `encode(decode(b)) ≡ normalize_B(b)` ;
- préservation du type, des effets, des quantités, des capacités et des comportements observables ;
- conservation de la provenance et des informations non sémantiques exigées par l'outil.

Ces lois sont des obligations distinctes. Elles ne sont pas présumées vraies parce que deux fonctions existent.

Pour une traduction partielle, les préconditions sont vérifiées avant conversion. Pour une traduction avec perte, le résultat porte un diagnostic structuré et ne peut pas prétendre à un round-trip exact.

## 6. Dualité : objets et lois explicitement typés

Le mot « dual » ne désigne pas une simple inversion syntaxique. Chaque dualité doit déclarer :

- les deux catégories/structures concernées ;
- la correspondance des objets et morphismes ;
- les lois attendues (involution, adjonction, opposition, simulation ou autre) ;
- les conditions de validité ;
- les éléments non duaux et les asymétries assumées ;
- les preuves ou tests associés.

Exemples de familles à traiter séparément :

- MPST : dualité des rôles et des choix select/offer, avec récursion et projection ;
- fonctions et continuations : CPS, réponse et reprise, sans confondre équivalence contextuelle et égalité de représentation ;
- acteurs et protocoles : émission/réception, supervision et cycle de vie ;
- frontend/backend : encode/decode, profils ABI et simulation ;
- réactivité Hab : source/dépendance et propagation, sans supposer que toute dépendance est inversible ;
- représentations mathématiques/scientifiques : unités, dimensions, incertitudes et conversions, en préservant les hypothèses.

Une loi d'involution telle que `D(D(x)) = x` doit être prouvée sur le domaine annoncé. Si la normalisation est nécessaire, la loi doit être écrite modulo cette normalisation.

## 7. Preuve de préservation par simulation

Pour chaque passe `P : A -> B`, définir une relation de représentation `≈_P` et démontrer la préservation des étapes :

- si `a ->_A a'` et `a ≈_P b`, alors il existe `b'` tel que `b ->*_B b'` et `a' ≈_P b'` ;
- préciser si la simulation est forte/faible, déterministe/non déterministe et si elle préserve terminaison, divergence, exceptions, effets et traces ;
- préciser les hypothèses de fairness et d'ordonnancement pour River ;
- préciser le modèle mémoire et les hypothèses ABI pour les backends.

Une simulation de correction ne démontre pas automatiquement la complétude, l'équivalence contextuelle ou la préservation de performances. Chaque propriété possède son propre théorème.

## 8. TCB minimal et bootstrap non circulaire

Le noyau de confiance est limité au vérificateur de certificats, au calcul canonique des identités, aux règles sémantiques formalisées et au mécanisme de chargement des profils. Les moteurs de recherche, optimiseurs et générateurs ne sont pas dans le TCB.

La trajectoire est :

1. spécifier les règles en langage mathématique et dans une notation Heaven contrôlée ;
2. mécaniser les règles dans un assistant indépendant (Cubical Agda comme référence pour le noyau cubique) ;
3. dériver ou implémenter un checker minimal ;
4. vérifier le checker par une implémentation indépendante et des tests de mutation ;
5. faire produire des certificats par les passes ;
6. étendre progressivement le périmètre, sans promouvoir les zones non couvertes.

L'auto-hébergement ne peut pas être son propre argument de confiance. La preuve du compilateur Heaven exige une chaîne de bootstrap explicitement auditée.

## 9. Contrat Green & Fast

Les coûts de certification doivent être mesurés séparément des coûts de compilation et d'exécution :

- temps de production du certificat ;
- temps de vérification à froid et à chaud ;
- taux de réutilisation du cache ;
- nombre et taille des certificats ;
- allocations et pic mémoire ;
- parallélisme effectif ;
- énergie si une mesure instrumentée fiable est disponible.

Optimisations autorisées :

- vérification incrémentale sur le graphe exact des dépendances ;
- certificats locaux petits et composables ;
- vérification parallèle des obligations indépendantes ;
- effacement QTT des preuves à quantité zéro après vérification ;
- spécialisation et fusion des passes lorsque le certificat couvre la passe composée ;
- cache de certificats avec invalidation sémantique stricte.

Optimisations interdites :

- sauter la vérification d'un certificat non authentifié ;
- réutiliser un certificat après changement de profil ou de règle ;
- convertir un résultat empirique en preuve ;
- accepter une obligation inconnue ;
- supprimer une annotation de sémantique, d'effet ou d'ownership pour gagner du temps ;
- laisser un mode rapide produire un artefact présenté comme certifié.

## 10. Tranches d'implémentation et critères de sortie

| Tranche | Livrable | Critère d'acceptation |
|---|---|---|
| GFB-0 | Inventaire des profils, dualités et transformations | chaque correspondance a un domaine, un statut et des rejets explicites |
| GFB-1 | Manifeste compact de certificat | sérialisation canonique, version et dépendances stables |
| GFB-2 | Vérificateur MIR structurel | rejette les MIR invalides sans appeler le compilateur |
| GFB-3 | Certificat de constant folding | accepte les cas valides et rejette chaque mutation de sortie/profil |
| GFB-4 | Round-trip AST/Core d'un sous-ensemble | lois testées puis mécanisées pour le domaine exact |
| GFB-5 | Simulation MIR/QBE d'un sous-ensemble | théorème ou certificat accepté par checker indépendant |
| GFB-6 | Dualité MPST et CPS | domaines, lois et preuves d'involution/simulation explicites |
| GFB-7 | Preuves River/Hab | contrats de scheduler, cellules, propagateurs et effets avec hypothèses d'exécution |

Chaque tranche livre code, tests positifs/négatifs, documentation et mesures. Aucun statut `formally_proven` n'est attribué avant qu'un checker indépendant n'accepte un témoin lié à l'énoncé exact.

## 11. État de départ et limites

Au 2026-12-27, le dépôt possède déjà une base de confiance documentée, un noyau Peano limité, des statuts de preuve distincts, un validateur MIR structurel incomplet, des tests différentiels et une proposition de compilation certifiée. Cela ne constitue pas encore une chaîne de compilation formellement prouvée de bout en bout.

En particulier :

- le noyau Peano n'est pas un CIC complet ni un noyau HoTT cubique ;
- la liaison entre théorèmes Heaven et certificats noyau reste incomplète ;
- le validateur MIR ne prouve pas encore dominance SSA complète ni sûreté typée/QTT ;
- les backends ne disposent pas encore de preuves de simulation générales ;
- la bidirectionnalité inter-langages reste à établir par profils et domaines ;
- les preuves River/Hab doivent inclure ordonnancement, annulation et effets observables.

La cible est une preuve de bout en bout par composition de théorèmes locaux, avec hypothèses explicites. Elle n'est pas revendiquée comme atteinte.
