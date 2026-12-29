# Kernel dépendant, QTT et Cubical HoTT

**Nature :** chantier de spécification et d'implémentation incrémentale. **Cible finale :** Cubical HoTT avec HIT et QTT intégrés, pas un noyau CIC classique présenté comme destination.

## Invariants
- Le noyau reste petit, canonique, déterministe et indépendant du compilateur/runtime.
- Distinguer syntaxe, termes élaborés, règles de typage, conversion définitionnelle et preuves.
- Univers hiérarchisés, Π/Σ, inductifs, substitution et réduction constituent le socle initial.
- QTT 0/1/ω doit contraindre usage, ownership et effacement, sans confondre multiplicité et preuve de sûreté.
- Cubical : dimensions, types de chemins, composition, transport, Glue/univalence et HIT sont introduits par étapes avec règles de calcul explicites.

## Phases
1. Auditer le noyau existant : AST/Core, univers, substitution, conversion, ownership et trusted computing base.
2. Stabiliser les règles dépendantes et leurs tests de propriétés (liens #469, #493).
3. Définir les interfaces QTT/Core/MIR et les invariants d'effacement ( #681 ).
4. Spécifier les primitives cubical, leur normalisation et leur vérification indépendante.
5. Introduire chemins, composition, Glue/univalence, puis HIT avec exemples calculatoires.
6. Produire preuves de cohérence ciblées et tests différentiels du checker.

## Gates
Aucun nouveau constructeur n'est activé par simple parsing. Chaque règle doit avoir des jugements formels, des règles de réduction, des cas positifs/négatifs et un test de non-régression. Les tests ne sont pas des preuves du métathéorème. Le statut « prouvé » exige un objet de preuve accepté par le kernel indépendant.

## Risques
Explosion de complexité de conversion, interaction QTT/chemins, fuite de termes générés, univers incohérents, performances de normalisation. Mesurer coût et mémoire avant d'élargir le noyau.
