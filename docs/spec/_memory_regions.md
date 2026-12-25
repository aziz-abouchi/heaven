# Régions mémoire — contrat commun des backends

**Date** : 2026-12-25  
**Statut** : contrat d'architecture ; premières implémentations en validation.  
**Décision** : Heaven n'a ni GC traçant ni heap généraliste d'objets pour les valeurs du langage.

Ce document distingue le modèle sémantique commun de ses réalisations physiques. Une région n'est pas un nouvel allocateur concurrent : c'est une durée de vie et un domaine de propriété, servis par un mécanisme de réservation propre à chaque cible.

## 1. Invariants communs

Une région expose conceptuellement :

- `reserve(size, alignment) -> pointer | exhaustion` ;
- `mark() -> checkpoint` et `rewind(checkpoint)`, lorsque la discipline de propriété l'autorise ;
- `reset()`, uniquement lorsque toutes les références de la génération courante sont mortes ;
- `used`, `capacity`, `peak`, `generation` ;
- un propriétaire et une durée de vie explicites.

Invariants :

1. Les adresses émises restent stables jusqu'à la fin de vie de leur région.
2. Toute addition, conversion de taille et opération d'alignement est contrôlée avant la réservation.
3. Un échec de réservation ne modifie pas le curseur.
4. Le dépassement est explicite : erreur, trap ou terminaison contrôlée selon le contrat du backend ; jamais un pointeur tronqué.
5. Une région ne peut être rewind/reset tant qu'une closure, thunk, continuation, acteur ou valeur externe conserve une référence vers elle.
6. La concurrence exige une propriété exclusive ou un mécanisme atomique adapté. Un bump-pointer ordinaire n'est pas implicitement thread-safe.
7. Le compilateur hôte peut utiliser ses propres allocateurs Zig pour ses métadonnées. Cela ne transforme pas les valeurs Heaven en objets d'un heap généraliste.

## 2. Réalisations actuelles

| Cible | Support physique | Allocation | Alignement | Durée de vie et limites |
|---|---|---|---:|---|
| WASM | mémoire linéaire de l'instance | `$__bump`, curseur `$region_top`, croissance par pages | 8 octets | durée de vie de l'instance ; croissance possible jusqu'à la limite wasm32 |
| QBE natif | région BSS statique de 16 MiB | bump-pointer QBE | 16 octets | durée de vie du processus ; non atomique, capacité fixe |
| Interpréteur MIR | réservation de pages via le page allocator | `DataStack` borné, sans allocateur interne | puissance de deux demandée | durée de vie d'une exécution MIR ; capacité par défaut 16 MiB |

État au 25 décembre 2026 :

- WASM : implémentation existante renforcée dans [PR #46](https://github.com/aziz-abouchi/heaven/pull/46), centralisation et contrôles de débordement.
- QBE : implémentation proposée dans [PR #45](https://github.com/aziz-abouchi/heaven/pull/45), validation CI requise.
- Interpréteur : `DataStack` et intégration dans [PR #44](https://github.com/aziz-abouchi/heaven/pull/44), validation CI requise.

Les trois mécanismes ne sont pas encore interchangeables au niveau du runtime. En particulier, QBE est actuellement une région de processus et ne permet pas encore une allocation concurrente sûre par acteur.

## 3. Hiérarchie de durées de vie cible

Les régions sont imbriquées lorsque les durées de vie l'autorisent :

1. **Programme/module** : constantes, tables immuables et données statiques.
2. **Nœud** : ressources possédées par un nœud d'exécution.
3. **Acteur/session** : état isolé et mailbox.
4. **Tâche/continuation** : ressources transférées avec une reprise.
5. **Appel/portée** : valeurs temporaires et allocations locales.
6. **Sous-région de calcul** : parsing, élaboration, unification, CAS, e-graph et preuves temporaires.

Une référence ne peut pas survivre à la région qui la possède. Une valeur qui s'échappe doit être déplacée ou copiée explicitement dans une région de durée de vie suffisante, ou sa propriété doit être transférée. Aucun déplacement silencieux d'une adresse déjà exposée n'est permis.

## 4. Relation avec QTT et l'analyse de régions

QTT et l'analyse de régions sont complémentaires, pas synonymes :

- QTT contraint la multiplicité d'utilisation d'une valeur (0, 1, ω).
- L'analyse de régions établit où une valeur vit et quand son stockage peut être réutilisé.
- L'analyse d'échappement détermine si une référence sort de sa portée.
- La preuve de propriété établit qui peut transférer, consommer ou réinitialiser une région.
- Perceus/FBIP et drop-reuse peuvent réduire les allocations ou réutiliser un bloc après preuve de consommation et compatibilité de layout.

Une valeur linéaire n'est pas automatiquement libérable : sa consommation doit également prouver qu'aucune autre référence valide ne subsiste. De même, une valeur ω ne peut pas autoriser une mutation partagée implicite.

## 5. Séquence d'intégration

- **M0** — même contrat d'allocation bornée et d'échec explicite sur les trois backends.
- **M1** — différentiel MIR interprété / QBE / WASM pour les programmes qui allouent, concatènent et manipulent des constructeurs.
- **M2** — mesures homogènes : octets réservés, octets utilisés, pic, nombre d'allocations, croissance et latence.
- **M3** — typed MIR : classe de représentation, alignement, provenance et région d'une référence.
- **M4** — analyse d'échappement et durées de vie imbriquées.
- **M5** — intégration QTT : transfert, consommation, invalidation et réutilisation vérifiables.
- **M6** — régions par tâche, acteur, continuation et nœud ; politique de concurrence explicite.
- **M7** — backends freestanding, WASM multi-instance et distribution, avec le même contrat observable.

Aucune étape ne doit annoncer une garantie statique tant que son vérificateur et ses tests négatifs ne l'établissent pas.

## 6. Garde-fous de validation

Chaque changement mémoire doit passer :

- tests unitaires des frontières, alignements, débordements et épuisements ;
- tests de parsing/validation du code backend généré ;
- tests différentiels avec valeurs allouées, chaînes, closures et constructeurs ;
- tests de durée de vie : référence survivant à un rewind, double consommation, transfert et reset prématuré ;
- mesures avant/après, séparant le stockage des valeurs des allocations de métadonnées du compilateur/runtime.

Les benchmarks historiques glibc ne décrivent pas les coûts des régions bump. Ils restent des points de comparaison, pas des résultats actuels.
