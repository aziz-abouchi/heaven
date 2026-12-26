# Chapitre 41 — Sémantique formelle de Heaven

> **Statut :** plan de formalisation. Les sections et théorèmes ci-dessous décrivent une trajectoire ; ils ne sont pas des garanties déjà établies.

Heaven doit pouvoir être à la fois le langage dans lequel on écrit des programmes et celui dans lequel on spécifie précisément ce qu'est un programme correct. La spécification doit être mécanisée progressivement et le vérificateur doit avoir une base de confiance explicite.

## 41.1 Trois niveaux de formalisation

1. **Le langage** : syntaxe abstraite, typage, conversion, réduction, effets, QTT et protocoles.
2. **Les programmes** : préconditions, postconditions, invariants, propriétés temporelles, budgets et contrats de ressources.
3. **L'implémentation** : correction du compilateur, préservation des jugements, simulation des backends et propriétés du runtime.

Aucune preuve ne traverse automatiquement ces frontières. Un programme bien typé ne prouve pas sa conformité au besoin métier ; une preuve du source ne prouve pas le compilateur ; des tests verts ne prouvent pas la soundness du kernel.

## 41.2 Noyau formel

La référence de départ est le Core réellement accepté par le noyau, et non une grammaire idéale. Il faut spécifier les termes, substitutions, contextes, univers, types dépendants, conversion et règles de réduction avant d'étendre le périmètre. Les clauses équationnelles, motifs, gardes et leur ordre constituent également une partie normative de la sémantique.

Voir docs/spec/_core_syntax.md et docs/spec/_formal_specification.md.

## 41.3 Programmes spécifiés en Heaven

Une spécification de programme doit être un objet Heaven typé : contrat d'entrée/sortie, invariant, propriété de protocole, budget ou relation de raffinement. La syntaxe de contrats présentée dans la spécification est illustrative et ne doit pas être utilisée comme syntaxe implémentée tant que parser et checker ne l'acceptent pas.

Le noyau doit vérifier les preuves finales ; tactiques, solveurs CAS, e-graphs, LLM et agents ne font que proposer des candidats. Les preuves déclarent leurs hypothèses et leur périmètre.

## 41.4 De la spécification à l'auto-hébergement

La spécification normative sera écrite en modules Heaven. La documentation Markdown restera la vue pédagogique. Le bootstrap commence par un checker petit et indépendant, puis ajoute une spécification Heaven du noyau, une validation croisée et une auto-vérification subordonnée au TCB externe. Un vérificateur ne peut pas établir seul sa propre fiabilité.

Cubical Agda est la référence de mécanisation externe pour la trajectoire vers une théorie des types dépendants cubique. La cible HoTT reste distincte de l'état actuel du kernel.

## 41.5 État réel et limites

Le noyau Peano (src/kernel/peano.zig) vérifie un fragment de termes et possède des tests ; son implémentation Zig n'est pas formellement vérifiée. La formation de Eq A x y et refl est universe-polymorphe, mais l'élimination disponible (eq_rect_nat) reste limitée à Nat. La signature Peano, les axiomes admis et les règles de réduction appartiennent au TCB.

Le pont Core → Peano ne couvre qu'un sous-ensemble et ne lie pas encore chaque théorème .hvn au type vérifié. Le prototype verifyByInduction a été désactivé ; il ne certifie aucun théorème courant. Seul un terme accepté par le noyau pour son type exact peut recevoir un statut de vérification correspondant au périmètre du noyau.

La soundness démontrée du noyau, la canonicité, la normalisation, les chemins cubiques, l'univalence et les HITs restent des objectifs. Le runtime, les I/O, MIR, QBE et WASM ne sont pas certifiés par ce noyau. Voir docs/spec/_trust_base.md, docs/spec/_peano_kernel_semantics.md et docs/spec/_cubical_foundations_roadmap.md.

## 41.6 Critère de progrès

Chaque étape ajoute une définition Heaven vérifiable, un corpus positif/négatif, une preuve ou un statut d'évidence explicite, et une correspondance avec le comportement réel du code. La présence d'un fichier de spécification ne suffit jamais à déclarer une fonctionnalité mécanisée.
