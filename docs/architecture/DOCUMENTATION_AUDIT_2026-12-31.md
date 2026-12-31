# Audit de cohérence documentaire — 2026-12-31

## Conclusion

La documentation est structurée et les deux livres sont constructibles, mais elle n'est pas encore uniformément à jour. Il faut distinguer quatre niveaux : état vérifié du code, spécification cible, photographie datée et historique de diagnostic. Une page ancienne ne devient pas normative parce qu'elle reste dans le dépôt.

## Vérifications effectuées

- Le livre v1 et le livre v2 ont chacun un `SUMMARY.md` dédié et une configuration mdBook distincte.
- Le sommaire v1 présente explicitement l'édition comme historique.
- Le sommaire v2 présente explicitement la bêta, distingue les 36 entrées de chapitre du manuscrit cible 37 et des interludes.
- `OUTLINE.md` reprend le décompte de 36 entrées et désigne `SUMMARY.md` comme source de vérité pour la navigation.
- Sur `main` au commit `12bad348bfc7baecb69e629aa09fda968054b697`, le workflow « Book link integrity » a réussi : les deux livres se construisent et les liens locaux passent.
- Les illustrations SVG sont organisées dans les répertoires propres à chaque édition. La réussite du contrôle de liens valide les références locales couvertes par ce workflow, pas la justesse sémantique de chaque dessin, son accessibilité ni l'absence d'illustrations orphelines.
- L'arbre Git de `main` contient **172 fichiers SVG au total**, dont **171 dans les livres** (**92 pour v1, 79 pour v2**) et un SVG hors des livres. L'analyse des identifiants de blobs révèle **57 groupes de copies binaires exactes** entre les éditions v1/v2 (et quelques noms différents). Ce constat n'est pas une anomalie en soi : les éditions sont publiées indépendamment. Il justifie toutefois de vérifier la pertinence éditoriale de chaque copie et d'éviter une synchronisation automatique qui écraserait une divergence intentionnelle.

## Écarts et risques identifiés

1. **Photographie de statut en retard.** `docs/status.json` et le `STATUS.md` généré étaient datés du 2026-12-25 alors que plusieurs changements ont été intégrés à `main` le 2026-12-31. La photographie de progrès a été rafraîchie avec les PR fusionnées et leurs limites explicites. Les tableaux détaillés restent à auditer fonctionnalité par fonctionnalité ; la nouvelle date ne certifie pas automatiquement chaque ligne.
2. **Registre affirmations/réalité ancien.** `docs/spec/_claims_vs_reality.md` porte une photographie du 2026-12-24 et contient des états datés. Il ne doit pas être utilisé seul comme état courant. Les changements récents d'observabilité, de mesure et de génération WAT doivent être répercutés dans une révision ciblée, sans effacer l'historique.
3. **Journal de gaps historique.** `docs/spec/_runtime_gaps.md` annonce lui-même que certaines sections sont obsolètes et se contredisent parfois avec des correctifs décrits plus loin. Il est utile comme journal d'incidents, mais dangereux comme guide d'état. Toute réutilisation doit commencer par les notes de résolution et les contrats actuels.
4. **Roadmap à plusieurs temporalités.** `docs/ROADMAP.md` conserve des décisions et plans datés. Son en-tête indique que les entrées historiques ne sont pas automatiquement l'état courant ; cette règle doit rester visible lors des lectures et des mises à jour.
5. **Illustrations.** L'existence et les liens sont partiellement couverts par la CI, mais la fidélité des diagrammes aux contrats actuels, leur légende, leur accessibilité et les doublons entre v1/v2 demandent une revue visuelle dédiée. Aucune conclusion de conformité sémantique globale n'est revendiquée ici.

## Mainline confirmée dans cette photographie

- PR #977 — les métriques benchmark non instrumentées restent nulles et reçoivent une raison explicite ; aucune estimation RSS/wall n'est substituée.
- PR #980 — attente des processus benchmark via pidfd/poll sous Linux, avec fallback portable borné.
- PR #979 — contrat de self-tail-call WAT testé avec `return_call`, et suppression de huit locals i64 mortes par fonction WAT.
- PR #981 — compteurs d'allocations du processus opt-in via `HEAVEN_ALLOC_STATS=1`. Ils ne constituent pas une mesure des allocations du programme benchmarké, du RSS OS ou des copies sémantiques.
- La CI principale était encore en cours lors de l'audit ; les changements récents ne sont donc pas déclarés intégralement revalidés par la CI de main dans cette photographie.

## Règles éditoriales à appliquer

- `docs/STATUS.md` est généré depuis `docs/status.json` : modifier la source, puis vérifier la génération.
- `docs/spec/_claims_vs_reality.md` doit citer un commit/test actif ou qualifier explicitement la ligne d'historique/à revalider.
- Les documents de gaps doivent être marqués « journal historique » lorsqu'ils ne sont plus fiables comme état courant.
- Les objectifs FAST/GREEN, preuves formelles, OTP, QTT, HoTT, auto-optimisation et backends prospectifs doivent rester distingués des implémentations partielles et des tests de sous-ensemble.
- Les deux livres doivent conserver leurs propres sommaires et configurations ; toute nouvelle illustration doit être liée depuis un chapitre, porter une légende explicite et être validée par les contrôles de liens.
- Une CI verte sur un HEAD ne valide que ce HEAD ; ne pas recopier une validation d'une branche dans la documentation de `main`.

## Nouveaux chantiers documentaires

| ID | Chantier | Critère de sortie |
|---|---|---|
| DOC-01 | Registre unique des affirmations publiques | Chaque promesse du README, livres, specs et roadmap pointe vers statut, test et limitation. |
| DOC-02 | Audit visuel SVG v1/v2 | Chaque diagramme est relu contre le code/spec, légendé, accessible et classé utilisé/historique/orphelin. |
| DOC-03 | Détection automatique du drift | CI détecte liens manquants, images orphelines, chapitres absents du sommaire, dates générées obsolètes et références de commits inconnues. |
| DOC-04 | Dépréciation des journaux obsolètes | Chaque document historique expose en tête sa date, son statut et le document normatif qui le remplace. |

## Limites de cet audit

Cet audit est un triage documentaire basé sur l'arborescence, les sommaires, les index et les contrôles CI disponibles. Il ne prétend pas avoir relu visuellement chaque SVG ni vérifié chaque affirmation de chaque chapitre contre le code. Les points non vérifiés restent explicitement ouverts.


## Contradictions détectées après le premier triage

La lecture ciblée du registre `_claims_vs_reality.md` confirme qu'une date globale récente ne suffit pas à garantir l'exactitude de chaque ligne. En particulier, la ligne TCO ne récapitule pas encore le contrat WAT `return_call` validé dans la PR #979 ; la ligne sur `run` / `run-mir` a été confrontée au code de `main` (`4fe87c9`) : `run` reste sur AST, `--mir-interp` et `run-mir` exécutent MIR ; le chemin MIR par défaut n'est pas livré. La migration est suivie dans [#1013](https://github.com/aziz-abouchi/heaven/issues/1013). D'autres lignes reposent sur des commits et comptages anciens sans preuve active clairement rattachée.

Ces points ne sont pas corrigés par simple réécriture éditoriale : ils exigent une vérification source/tests/backend par affirmation. Le chantier dédié est suivi dans [issue #988](https://github.com/aziz-abouchi/heaven/issues/988). Jusqu'à cette revue, le tableau historique ne doit pas être interprété comme un inventaire exhaustif et courant du binaire. Les addenda datés et les statuts vérifiés doivent rester séparés.

## Statut de complétude

Cet audit reste un triage, pas une certification intégrale. Les contrôles de construction et de liens valident la structure publiée ; ils ne prouvent ni l'exactitude de chaque affirmation technique, ni la fidélité visuelle des 171 SVG des livres (172 SVG dans tout le dépôt). Les issues #984, #986 et #988 portent respectivement la revue sémantique/accessibilité des illustrations, les contrôles automatiques de dérive et la réconciliation du registre des affirmations.


## Désengagement de Zig — chantier P0

Les documents `_zig_independence_roadmap.md`, `_zig_bootstrap_boundary.md` et `_self_hosted_toolchain.md` décrivaient déjà l'objectif, mais son importance opérationnelle n'était pas assez visible dans le statut et les livres. L'issue [#992](https://github.com/aziz-abouchi/heaven/issues/992) le rend explicite avec les jalons Z0–Z5 : inventaire exhaustif, contrats indépendants de Zig, migration Heaven-native, bootstrap Stage0/1/2, CI sans Zig, puis retrait conditionné. La spec d'indépendance comporte maintenant un état vérifié au 2026-12-31 : Zig reste requis ; Z3/Z4 ne sont pas démontrés. Le livre v1 et le chapitre 27 du livre v2 distinguent désormais « exécution sans runtime Zig » d'un compilateur/build/test indépendants. `docs/status.json` a été actualisé puis `docs/STATUS.md` régénéré depuis cette source ; la CI doit encore vérifier que le générateur reproduit exactement le résultat.

## Préférence de conception : pattern matching

La règle demandée de préférer le pattern matching aux cascades conditionnelles structurelles est suivie dans [issue #991](https://github.com/aziz-abouchi/heaven/issues/991). Les chapitres historiques peuvent conserver leurs exemples `if` pour expliquer l'état ancien, mais doivent les identifier comme tels et présenter le pattern matching comme idiome cible lorsque les branches représentent des constructeurs, variantes ou états. Les conditions booléennes simples, gardes, early exits et boucles ne doivent pas être convertis artificiellement. Les performances des lowerings doivent être mesurées, pas présumées.


## Compléments vérifiés sur la branche d'audit — 2026-12-31

- Le README affiche la date éditoriale du 2026-12-31 et présente explicitement Zig comme bootstrap transitoire ; l'indépendance reste non atteinte.
- La roadmap technique et le document des six axes exposent l'ordre des priorités transversales : Zig P0, chemin MIR unique, FAST/GREEN, auto-optimisation vérifiable, style de pattern matching et vérité documentaire.
- Le statut JSON référence les chantiers #1010 (inventaire Z0), #1011 (optimiseur récursif), #1012 (métrologie GREEN) et #1013 (chemin MIR unique) ; le Markdown généré a été comparé exactement au résultat du générateur.
- Le chapitre 4 v2, la spec de style et le contrat de pattern dispatch distinguent désormais motifs structurels et prédicats booléens. Le journal `HEAVEN_DESIGN_PATTERNS.md` est explicitement historique, non normatif.
- Trois SVG du chapitre 4 v2 (`03-shapes.svg`, `03-duck-rabbit.svg`, `03-guards.svg`) possèdent maintenant `title`, `desc`, `role="img"` et `aria-labelledby`. Cette première tranche n'est pas une validation complète des 171 SVG des livres.
- Le chapitre 39 v1 et le chapitre 27 v2 distinguent le prototype sans runtime Zig de l'indépendance du compilateur/build/tests. La feuille de route Z0–Z5 reste le contrat d'acceptation.

Ces modifications sont portées par la PR #983 ; les contrôles de construction des deux livres et les liens ont réussi sur son HEAD courant au moment de la photographie, tandis que le job principal build-and-test était encore en cours. Aucun merge n'est revendiqué.
