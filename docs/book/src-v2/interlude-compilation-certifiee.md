# Interlude — Compilation certifiée et validation indépendante

> **Statut : proposition.** Les mécanismes de certificats et de validation indépendante décrits ici ne sont pas encore implémentés dans le compilateur Heaven. Un prototype distinct de typage dépendant existe dans `src/kernel/typechecker.zig`, mais il ne certifie pas les passes et n'est pas relié au statut `kernel_certified`. Voir la spécification détaillée `docs/spec/_proof_carrying_compilation.md`.

![Pipeline de compilation avec certificats vérifiés indépendamment](images/interlude-compilation-certifiee.svg)

## De la confiance implicite aux obligations vérifiables

Une chaîne de compilation contient plusieurs transformations : frontend, élaboration, Core, MIR, backend. Les tests peuvent révéler une divergence, mais une campagne finie ne prouve pas l'équivalence de tous les programmes.

La compilation certifiée associe à chaque transformation un certificat vérifié par un composant indépendant. Le certificat lie l'entrée, la sortie, la règle utilisée et le profil sémantique. Il ne contient pas de code exécutable.

## Ce que les garanties signifient

- **Testé différentiellement** : les cas exécutés n'ont pas révélé d'écart.
- **Validé par traduction** : une obligation précise entre deux représentations a été vérifiée dans un périmètre défini.
- **Preuve locale vérifiée** : une règle formalisée est correcte sous ses préconditions.

Ces niveaux ne sont pas interchangeables. Un hash assure l'identité d'un artefact selon une convention ; il ne démontre pas la correction d'une transformation. Une trace explique ce qui s'est passé ; elle ne constitue pas nécessairement une preuve.

## Certifier une réécriture

Prenons le calcul de constantes :

~~~text
Entrée MIR :  r4 = add (const 2) (const 3)
Sortie MIR :  r4 = const 5
Règle      :  fold.add.i64
~~~

Le validateur vérifie les deux opérandes, recalcule l'addition selon le profil arithmétique, puis contrôle la sortie. Si le profil rend l'overflow observable ou définit une autre sémantique, la règle doit être adaptée ou refusée.

La garantie ne s'étend pas aux autres instructions ni à l'ensemble du programme.

## Les profils sémantiques empêchent les fausses équivalences

Le Store Core peut mutualiser la structure des expressions, mais il ne doit pas gommer les sémantiques propres aux langages. Python, C, Rust et Heaven ne partagent pas nécessairement les mêmes règles d'entiers, d'exceptions, d'effets, d'ordre d'évaluation ou de mémoire.

Chaque certificat doit donc être attaché à un profil explicite. Une passe qui ne sait pas préserver une propriété doit échouer explicitement plutôt que la supprimer.

## Un validateur volontairement petit

Le validateur indépendant doit vérifier les empreintes, les versions, les invariants d'IR, les préconditions et la règle de transformation. Il rejette les règles inconnues. Il ne charge aucun code depuis le certificat et ne délègue pas sa décision au moteur de réécriture.

Le périmètre de la preuve doit toujours être annoncé. Core → MIR ne prouve pas le frontend. MIR → QBE ne prouve pas automatiquement l'ABI, les fonctions externes ou le processeur.

## Étapes proposées

1. Inventaire des passes et de leurs contrats.
2. Hash canonique des IR Core et MIR.
3. Vérificateur structurel MIR.
4. Premier certificat pour le constant folding.
5. Extension aux substitutions et transformations CFG.
6. Validation graduelle des sous-ensembles QBE et WASM.

Le fuzzing, les tests différentiels et les tests de mutation restent indispensables : ils testent le compilateur, mais aussi le validateur et ses refus. La compilation certifiée ajoute une couche de justification ; elle ne remplace pas l'ingénierie de tests.

**Principe :** une garantie n'est aussi forte que son obligation formalisée, son validateur et les hypothèses explicites qui l'accompagnent.
