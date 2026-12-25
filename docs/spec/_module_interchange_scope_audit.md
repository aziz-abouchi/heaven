# Audit de portée du module interchange

Date : 2026-12-25  
Base auditée : `main` à `c5c2a2bff9eedc60e9490b8bbeaf250c30b288b0`

## Constat

`src/core/module_dump.zig::formatModule` reçoit un nom de module, le registre global `Engine.fns` et le `TypeRegistry` global. Son implémentation itère toutes les clés de `registry.types` et toutes les clés de `fns`. Le nom de module fourni sert à construire une variante qualifiée du nom de constructeur pendant la recherche des métadonnées runtime ; il ne filtre pas les déclarations sérialisées.

Conséquence : l'enveloppe `(module <nom> 1 ...)` n'établit pas à elle seule que son contenu constitue un snapshot isolé du module nommé. Si les registres contiennent plusieurs modules ou des noms qualifiés, une sortie peut agréger des déclarations étrangères. Le format actuel ne porte pas non plus une identité d'origine distincte pour chaque type.

## Résolution des métadonnées constructeur

Pour chaque constructeur, le writer tente `<module_name>.<ctor_name>`, puis retombe sur `<ctor_name>`. Le fallback non qualifié peut être ambigu si plusieurs modules exposent le même nom. Le registre de types indexe actuellement les types par `TypeInfo.name` et remplace une entrée de même nom ; `TypeInfo` ne conserve pas de propriétaire de module. Le registre runtime des fonctions, lui, peut contenir des noms qualifiés.

Le writer rejette certaines incohérences, mais il ne peut pas prouver que le constructeur runtime choisi est celui du type déclaré lorsqu'un fallback non qualifié est utilisé.

## Décision pour B0.1e

Ne pas construire le reader autour de l'hypothèse qu'un nom d'enveloppe suffit à reconstituer la portée.

Avant de revendiquer l'interchange de modules isolés, choisir explicitement l'un des contrats suivants :

1. **Snapshot global** : renommer/documenter l'API comme snapshot de registres, et encoder l'ensemble global avec une identité de compilation explicite.
2. **Module isolé** : introduire une sélection de déclarations par identité de module, puis sérialiser uniquement les entrées appartenant à cette identité.
3. **Bundle multi-modules** : encoder une table explicite des modules, puis les déclarations avec des noms qualifiés stables et des références inter-modules explicites.

Le contrat retenu doit être représenté dans les types de données, pas déduit d'un préfixe de chaîne ou d'un fallback de nom.

## Tests bloquants

- Deux modules déclarant des types homonymes ne doivent pas se remplacer silencieusement.
- Deux modules déclarant des constructeurs homonymes doivent retrouver leurs métadonnées exactes.
- Un dump isolé ne doit pas contenir de déclarations d'un autre module.
- Un bundle doit préserver les références inter-modules et l'ordre des clauses/constructeurs.
- Une ambiguïté de résolution doit échouer explicitement, jamais sélectionner arbitrairement une entrée.
- Le reader doit rejeter les doublons et références non résolues avant publication des registres reconstruits.

## Portée de cet audit

Ce document ne modifie pas le writer, le registre runtime ni le format v1. Il identifie une précondition sémantique du reader et interdit de présenter le format actuel comme une garantie d'isolation par module. Aucun round-trip complet ni self-hosting des déclarations n'est revendiqué.
