# Heaven Security Engineering

**Date : 2026-12-24**  
**Statut : cadre proposé, première revue du dépôt ; contrôles partiellement absents ou non vérifiés.**  
**Portée : langage, compilateur, runtime, backends, outils, chaîne de build et distribution.**

Ce document établit une méthode de réduction du risque. Il ne prétend ni que Heaven est sécurisé, ni qu'une suite de tests peut démontrer l'absence de vulnérabilités inconnues.

## 1. Objectif et règle de base

La sécurité doit être une propriété vérifiée à chaque frontière de confiance, pas une étape finale.

Nous poursuivons cinq objectifs :

1. empêcher les entrées non fiables de provoquer corruption mémoire, exécution non autorisée ou épuisement incontrôlé des ressources ;
2. limiter les privilèges et les capacités accessibles à chaque composant ;
3. détecter les régressions et comportements anormaux avant fusion et publication ;
4. contenir les conséquences d'une vulnérabilité inconnue ;
5. pouvoir identifier, corriger, retirer et reconstruire rapidement un artefact vulnérable.

**Règle fail-closed :** entrée invalide, certificat absent, profil sémantique inconnu, budget épuisé ou dépendance non vérifiée ne doivent jamais être interprétés comme une autorisation implicite.

## 2. Modèle de menace

### Actifs à protéger

- mémoire, Store, environnements, handles, continuations et ressources linéaires ;
- intégrité des AST/Core/MIR et des programmes émis par QBE/WASM ;
- fichiers, secrets, identifiants, accès réseau et ressources de l'hôte ;
- chaîne d'approvisionnement : Zig, QBE, Tree-sitter, TCC, wasmtime, actions CI et dépendances ;
- dépôt, workflows, artefacts et processus de publication.

### Adversaires et entrées hostiles

- programme Heaven volontairement malformé ou conçu pour épuiser le parseur, l'évaluateur ou le compilateur ;
- source C/Zig/autre langage importée ou traduite, contenant des constructions hostiles ;
- module, plugin, outil MCP ou acteur qui dépasse ses capacités ;
- dépendance compromise, action CI détournée ou artefact substitué ;
- attaquant exploitant une vulnérabilité inconnue du compilateur, du runtime, d'une dépendance ou de l'hôte.

### Frontières de confiance à traiter séparément

```text
Source non fiable
  -> parseur / désérialisation
  -> AST / Core / Store
  -> vérification / élaboration
  -> MIR / optimisations
  -> QBE ou WASM
  -> runtime / FFI / réseau / hôte
```

À chaque transition : validation des invariants, limites de ressources, erreurs explicites et absence de confiance héritée dans les données amont.

## 3. Défense en profondeur

### A. Parseur, frontends et désérialisation

- limites configurables de taille, profondeur, nombre de nœuds, longueur d'identifiant et temps CPU ;
- fuzzing des parseurs, wrappers, imports, formats sérialisés et chemins d'erreur ;
- rejets explicites des entrées ambiguës ou hors grammaire ;
- aucune hypothèse de sûreté fondée sur le fait qu'un AST provient du parseur officiel : les AST/Core construits par API ou outils doivent aussi être validés.

### B. Core, Store et MIR

- validateurs indépendants des invariants structurels avant exécution et avant chaque backend ;
- handles vérifiés contre génération/liveness ; aucun pointeur brut conservé au-delà d'une frontière de durée de vie ;
- contrôles de débordement, bornes, tailles, index et arithmétique ;
- passes pures autant que possible, préconditions/postconditions explicites ;
- fuzzing différentiel AST/Core/MIR/QBE/WASM et minimisation automatique des contre-exemples ;
- toute divergence ou panic sur entrée non fiable devient un cas de régression.

### C. Mémoire, continuations et QTT

- capture, reprise, annulation, erreur et drop traités comme des transitions de propriété ;
- continuation one-shot consommée exactement une fois ; double reprise et double libération rejetées ;
- aucun redémarrage d'une tâche qui pourrait rejouer des effets ;
- tests de use-after-free, stale handles, double free, fuite et rétention excessive ;
- QTT ne sera considéré comme contrôle de sécurité qu'après vérification effective du checker et tests négatifs. Une annotation `linear` seule n'est pas une garantie.

### D. Runtime et capacités

- capacités explicites pour fichiers, réseau, processus, horloge, environnement et FFI ;
- accès réseau désactivé par défaut dans les contextes non fiables ;
- séparation entre code compilé et privilèges de l'hôte ;
- quotas CPU/fuel, mémoire, profondeur, fichiers, sockets et durée ;
- annulation et timeouts effectifs, y compris pour les opérations natives interruptibles ;
- processus isolé ou sandbox système pour exécuter du code natif non fiable ;
- WASM avec limites de mémoire/fuel et hôte à capacités minimales. WASM n'est pas une sandbox suffisante si l'hôte expose trop de privilèges.

### E. Compilation certifiée

La compilation certifiée renforce l'intégrité sémantique, mais ne remplace pas la sécurité opérationnelle.

- chaque passe produit un certificat lié aux empreintes canoniques de son entrée, sa sortie, sa version et son profil sémantique ;
- un validateur indépendant, plus petit que la passe, vérifie le certificat ;
- refus si certificat, version ou profil manque ;
- les preuves ne couvrent que les propriétés explicitement énoncées ; elles ne prouvent pas l'absence de side-channel, de déni de service, de défaut du validateur ou de vulnérabilité de l'hôte.

## 4. Chaîne d'approvisionnement et CI

Mesures à mettre en place progressivement :

- dépendances épinglées par commit et empreinte cryptographique ; aucune branche flottante ;
- actions GitHub épinglées par SHA complet, permissions minimales et secrets absents des jobs de test non fiables ;
- éviter les installations par `curl | bash` sans version et empreinte vérifiées ;
- SBOM par version publiée, inventaire des licences et suivi des CVE ;
- analyse des secrets, dépendances, configurations GitHub Actions et code ;
- builds reproductibles autant que possible, provenance des artefacts et signature des releases ;
- séparer les workflows de PR, nightly, publication et déploiement ; ne pas exposer de secrets aux PR provenant de forks ;
- artefacts produits par CI associés au commit exact et non réutilisables depuis une autre révision.

### Constat initial sur la CI actuelle

La revue du 2026-12-24 a relevé des points à traiter, sans les qualifier à tort de vulnérabilités exploitées :

- `.github/workflows/ci.yml` définit globalement `HEAVEN_NO_LEAK_CHECK: "1"` pour le mode rapide ; les campagnes générales utilisent donc `page_allocator`. `tests/leak_guard.sh` réactive explicitement le GPA pour ses scénarios ciblés. Le panic historique du DebugAllocator a été évité par `retain_metadata=false`, mais le contrôle GPA complet doit encore être étendu à une campagne dédiée.
- `src/main.zig` testait historiquement seulement la présence de `HEAVEN_NO_LEAK_CHECK` : la valeur `0`, pourtant documentée comme réactivation du contrôle, sélectionnait encore `page_allocator`. PR #31 corrige cette sémantique et ajoute un test explicite ; le contournement par défaut reste actif tant que le défaut DebugAllocator n'est pas résolu.
- `.github/workflows/ci.yml` installe Wasmtime via `curl https://wasmtime.dev/install.sh | bash` ; au moment de l'audit, la release n'était pas épinglée et l'installateur n'était pas vérifié. Le correctif S1 en cours épingle `v52.0.1` et vérifie la version du binaire ; le script d'installation lui-même reste à authentifier par empreinte ou provenance.
- le workflow utilise des références d'actions de forme `@v4` ; elles ne sont pas immuables comme un SHA complet.
- les téléchargements Zig 0.15.2, QBE 1.3 et mdBook 0.4.40 étaient versionnés mais sans vérification SHA256. PR #26 ajoute des empreintes pour les archives Zig et QBE et mdBook, ainsi qu'un contrôle automatique.
- les workflows utilisaient `ubuntu-latest` ; PR #26 fixe l'image sur `ubuntu-24.04` et épingle les actions actives sur des SHA complets.
- l'ancienne clé de cache Zig omettait `lib/**/*.hvn`, les tests, le script de build et le manifeste vendor ; elle pouvait donc restaurer un cache non invalidé par des changements Heaven. PR #26 étend la clé à ces entrées.
- Wasmtime, utilisé comme oracle d'exécution WASM dans la suite différentielle, a publié `v52.0.1` le 2026-12-22 avec des correctifs pour [GHSA-2fwf-9c8x-wc25](https://github.com/bytecodealliance/wasmtime/security/advisories/GHSA-2fwf-9c8x-wc25), [GHSA-pjcp-54pf-p75p](https://github.com/bytecodealliance/wasmtime/security/advisories/GHSA-pjcp-54pf-p75p) et [GHSA-gcf4-4grr-pjg8](https://github.com/bytecodealliance/wasmtime/security/advisories/GHSA-gcf4-4grr-pjg8). La CI doit donc fixer une version connue et vérifier l'installation, au lieu de demander silencieusement « latest ».
- les dépendances TCC et Tree-sitter sont partiellement épinglées et les parsers ont des empreintes contrôlées : c'est une bonne base à étendre.
- la CI contient déjà tests différentiels, fuzz smoke, depth guard, leak guard, tests de soundness et contrôles MCP. Il faut vérifier leur portée réelle et leurs déclenchements, pas seulement compter leur présence.

## 5. Portes de sécurité obligatoires

### Pour chaque pull request

- compilation et tests unitaires ;
- suites de rejet négatif : malformed input, limites, erreurs et permissions ;
- tests différentiels et fuzzing déterministe reproductible ;
- vérification des invariants Core/MIR et tests de soundness ;
- analyse de dépendances, secrets et workflow ;
- aucune régression de sécurité connue non documentée ;
- revue spécifique des changements touchant mémoire, parsing, FFI, réseau, permissions ou CI.

Un échec de sécurité est bloquant. Une exception doit être documentée, limitée dans le temps, attribuée et assortie d'une mesure compensatoire.

### Nightly et pré-release

- fuzzing prolongé avec corpus conservé et seeds publiés ;
- campagnes de stress et de ressources ;
- vérification mémoire et allocateur sur environnement stable ;
- tests multi-plateformes et backends ;
- audit des dépendances et comparaison SBOM/CVE ;
- tests de restauration et retrait d'un artefact.

Les tests non déterministes doivent enregistrer seed, commit, configuration et contre-exemple minimisé.

## 6. Processus de gestion des vulnérabilités

Chaque constat reçoit un identifiant et un dossier avec :

- composant et versions affectés ;
- préconditions, impact, exploitabilité et privilèges nécessaires ;
- preuve de reproduction minimale, conservée de manière privée si elle est exploitable ;
- sévérité, propriétaire et échéance ;
- correction, test de non-régression et versions corrigées ;
- décision de divulgation et éventuels avis utilisateurs.

Priorisation proposée : critique = traitement immédiat et gel des releases ; élevée = correction prioritaire avant prochaine release ; moyenne = planifiée et suivie ; faible = backlog documenté. Les délais précis seront fixés dans la politique de divulgation.

Ne pas publier d'exploit fonctionnel ni de détail permettant une exploitation avant qu'une correction ou une mesure d'atténuation soit disponible. Prévoir un canal privé de signalement dans `.github/SECURITY.md`.

## 7. Résilience face aux zero-day

On ne peut pas détecter à l'avance toutes les vulnérabilités inconnues. Il faut donc supposer qu'un composant peut être compromis :

1. **Réduire l'exposition** : capacités minimales, réseau fermé par défaut, FFI restreinte.
2. **Limiter le rayon d'impact** : processus isolés, mémoire et CPU bornés, aucun secret dans le bac à sable.
3. **Détecter** : journaux structurés, crash reports, compteurs de ressources, alertes d'anomalies, sans secrets dans les logs.
4. **Révoquer** : désactivation d'un backend, outil, plugin ou dépendance vulnérable par configuration/version.
5. **Récupérer** : rollback, reconstruction depuis source connue, rotation des secrets potentiellement exposés et publication d'un avis.

Le compilateur ne doit jamais être considéré comme un bac à sable pour le programme qu'il compile. La frontière de sécurité doit être imposée par l'OS ou un hôte sandboxé.

## 8. Priorités de mise en œuvre

| Phase | Livrable | Critère de sortie |
|---|---|---|
| S0 | Inventaire des actifs, frontières et menaces | Chaque composant critique a un propriétaire et un risque documenté |
| S1 | CI durcie et contrôle mémoire fiable | Leak check dédié stable, actions immuables, installateurs vérifiés |
| S2 | Fuzzing et validation des frontières | Corpus durable, seeds reproductibles, limites de ressources testées |
| S3 | Runtime à capacités minimales | Exécution non fiable isolée et quotas effectifs |
| S4 | Intégrité de compilation | Validateur indépendant et certificats liés aux artefacts |
| S5 | Supply chain et réponse incident | SBOM, provenance, signature, canal privé, procédure de révocation |

**Ordre immédiat recommandé : S0 + S1**, en parallèle du chantier continuations. La sécurité mémoire de P1/P3 doit rester un critère bloquant du runtime, mais ne doit pas attendre que QTT soit achevé.

## 9. Ce que nous ne prétendrons pas

- fuzzing réussi ≠ absence de bug ;
- tests différentiels ≠ équivalence générale ;
- WASM ≠ sandbox automatiquement sûre ;
- QTT syntaxique ≠ propriété mémoire démontrée ;
- certificat de compilation ≠ absence de vulnérabilité d'exécution ;
- dépendances épinglées ≠ dépendances saines ;
- CI verte ≠ logiciel sûr.

La maturité de sécurité sera mesurée par les invariants effectivement testés, les surfaces isolées, le temps de détection/correction et la capacité de retrait, non par le nombre d'outils installés.

## S0: Store slice lifetime

The Core Store currently uses reallocating ArrayListUnmanaged backing storage.
Store.init attempts large preallocations but swallows allocation failures, so
this is a mitigation rather than a memory-stability guarantee. spanSliceConst
returns borrowed views into pool.items; retaining them across a mutating
operation can cause use-after-reallocation. snapshotArgs protects selected
paths only. A complete borrow-lifetime audit and explicit capacity/error
semantics are required before claiming Store memory safety. Tracking: https://github.com/aziz-abouchi/heaven/issues/38.
