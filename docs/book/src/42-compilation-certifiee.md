# Chapitre 42 — Compilation certifiée : ce qu'un compilateur peut réellement prouver

> **Statut : proposition d'architecture.** Ce chapitre décrit une trajectoire de conception, pas une capacité déjà livrée dans le binaire Heaven. La spécification de référence est `docs/spec/_proof_carrying_compilation.md`.

![Pipeline de compilation avec certificats vérifiés indépendamment](images/42-proof-carrying-compilation.svg)

## 42.1 Le problème : faire confiance à une chaîne de transformations

Un compilateur transforme un programme plusieurs fois. Une erreur dans une seule étape peut changer le comportement du programme final. Les tests différentiels et le fuzzing détectent des contre-exemples, mais ils ne démontrent pas que toutes les entrées sont correctes.

La compilation certifiée cherche une garantie plus précise : chaque transformation fournit une justification que du code indépendant peut vérifier.

~~~text
Source → Frontend → Core → Lowering → MIR → Backend → Cible
                         ↘ certificat ↙
                         Validateur indépendant
~~~

Le compilateur produit les artefacts et les certificats. Le validateur décide si les certificats sont acceptables. Il ne doit pas réutiliser aveuglément le code de réécriture qu'il contrôle.

## 42.2 Trois niveaux de confiance

| Mécanisme | Résultat honnête |
|---|---|
| Tests et fuzzing | Aucun écart observé dans les cas exécutés |
| Validation de traduction | Une obligation de correspondance est vérifiée pour un artefact et un périmètre définis |
| Preuve locale | Une règle de transformation est démontrée sous des hypothèses explicites |

Un résultat de fuzzing vert n'est pas une preuve. Un hash n'est pas une preuve. Un historique de transformations n'est pas un certificat. Ces objets ont des rôles utiles, mais différents.

## 42.3 Un exemple : calculer une constante

Considérons une instruction MIR :

~~~text
r2 = const 2
r3 = const 3
r4 = add r2, r3
ret r4
~~~

Une passe de simplification produit :

~~~text
r4 = const 5
ret r4
~~~

Un certificat associe à cette transformation :
- l'identité canonique de l'entrée et de la sortie ;
- la règle fold.add.i64 ;
- le profil arithmétique applicable ;
- les opérandes et le résultat attendus.

Le validateur relit l'instruction, vérifie que les opérandes sont constantes, recalcule l'opération avec la sémantique du profil, puis compare le résultat.

La garantie porte uniquement sur cette règle et ses hypothèses. Elle ne prouve ni que le source a été correctement analysé, ni que les autres passes sont correctes, ni que le backend exécute fidèlement le MIR.

## 42.4 Pourquoi les profils sémantiques sont indispensables

Une représentation intermédiaire commune ne rend pas les langages équivalents. Python, C, Rust et Heaven diffèrent notamment sur les entiers, les débordements, les exceptions, l'ordre d'évaluation, les alias, les effets et la mémoire.

Le profil sémantique doit donc accompagner chaque obligation. Une transformation qui n'est pas valide dans le profil choisi doit être rejetée ou représentée autrement. La conversion ne doit jamais effacer silencieusement une propriété du langage source.

## 42.5 Le validateur et son noyau de confiance

Le validateur doit être petit, déterministe, sans chargement de code depuis les certificats et capable de refuser toute règle inconnue. Les certificats sont des données, pas des programmes exécutables.

Le noyau de confiance dépend du point de départ de la garantie. Une preuve Core → MIR ne certifie pas le frontend. Une validation MIR → QBE ne certifie pas à elle seule le chargeur, l'ABI, les fonctions externes ou le processeur.

## 42.6 Trajectoire proposée pour Heaven

1. Inventorier les passes et leurs préconditions.
2. Définir des empreintes canoniques Core et MIR.
3. Vérifier structurellement le MIR.
4. Certifier une première règle simple, le constant folding.
5. Étendre aux substitutions, réductions bêta et transformations CFG.
6. Valider progressivement des sous-ensembles MIR → QBE puis WASM.

Le TraceStep existant reste une trace de provenance tant qu'un validateur indépendant ne sait pas contrôler une dérivation. Le vocabulaire proved doit être réservé aux obligations réellement vérifiées.

**À retenir :** la compilation certifiée ne rend pas magiquement tout le compilateur correct. Elle découpe une affirmation trop vaste en obligations locales, vérifiables et composables.
