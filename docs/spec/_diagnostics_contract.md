# Diagnostics Heaven — contrat de qualité et d'interopérabilité

**Statut :** contrat normatif de conception, première tranche d'implémentation livrée dans cette branche. Le contrat complet décrit la cible ; les éléments explicitement marqués « à implémenter » ne sont pas revendiqués comme disponibles.

## Objectif

Une erreur ne doit pas seulement annoncer qu'une opération a échoué. Elle doit aider le développeur à comprendre :

1. **où** se trouve le problème (fichier, plage source, expression) ;
2. **ce qui** est incorrect (cause observée, sans supposition) ;
3. **pourquoi** Heaven refuse l'opération (règle de syntaxe, de type, de QTT, de capacité, de preuve ou de runtime) ;
4. **comment avancer** (correction concrète lorsque celle-ci est sûre) ;
5. **ce qui reste incertain** (hypothèse ou piste, jamais présentée comme une certitude).

Les diagnostics sont des données de première classe. Leur rendu terminal, LSP, CI, Hab et les outils d'assistance doivent dériver du même modèle ; aucun client ne doit devoir analyser du texte humain pour retrouver un code d'erreur.

## Modèle de données

Chaque diagnostic expose :

- `severity` : error, warning, info ou hint ;
- `code` : identifiant stable, indépendant du texte et de la langue ;
- `source` : composant émetteur (par exemple `heaven`, `parser`, `typechecker`, `mir`, `runtime`) ;
- `range` : plage source inclusive au début et exclusive à la fin, exprimée en positions LSP UTF-16 à la frontière LSP ;
- `message` : constat court, factuel et localisé ;
- `help` : prochaine action concrète, facultative et absente lorsqu'aucune correction sûre n'est connue ;
- `relatedInformation` : déclarations, contraintes ou sites d'origine liés au diagnostic ;
- `notes` : explication de la règle et du raisonnement ;
- `fixes` : modifications proposées, avec plages et texte de remplacement, sans application implicite.

La première tranche stocke actuellement `severity`, `start/end`, `message`, `source`, `code` et `help`. Les informations liées, notes et corrections structurées restent à implémenter. Le LSP convertit désormais les colonnes Tree-sitter (offsets octet UTF-8) en unités de code UTF-16 ; la validation exhaustive des séquences UTF-8 mal formées reste à renforcer.

## Règles de qualité

- Un code ne change pas parce que le message est reformulé ou traduit.
- Le message distingue le fait observé de la cause supposée.
- Une suggestion est locale, actionnable et justifiée ; sinon, elle est omise.
- Une correction automatique ne s'applique jamais sans consentement explicite.
- Une correction qui peut changer la sémantique est une proposition à examiner, pas un « fix » garanti.
- Les erreurs en cascade sont regroupées ou reliées à leur cause primaire quand cette relation est connue.
- Les erreurs internes indiquent qu'il s'agit d'un défaut de Heaven, avec identifiant de rapport ; elles ne sont jamais maquillées en erreur utilisateur.
- Une erreur d'allocation pendant la collecte des diagnostics ne doit pas disparaître silencieusement.

## Codes initiaux

| Code | Signification | État |
|---|---|---|
| `E0001` | Syntaxe non reconnue par le parseur | Émis par le pont AST ; message et plage source |
| `E0002` | Collecte de diagnostics incomplète faute de mémoire | Signalé par le rendu terminal si l'ajout d'un diagnostic échoue |
| `E1001` | Référence à un nom non défini | Émis par le contrôle strict des noms ; plage du symbole et aide de vérification |
| `E1002` | Nombre d'arguments incorrect | Émis par le typer pour les fonctions dont l'arité est connue |
| `E0000` | Diagnostic historique sans code spécialisé | Compatibilité transitoire, à éliminer progressivement |

Les codes sont réservés et documentés avant extension. Ils ne doivent pas être réutilisés pour une autre classe de problème.

## Exemple de diagnostic

```text
src/main.hvn:18:12: error [E1002]: L'appel de 'add' fournit 1 argument(s), alors que sa définition en exige 2.
  help: Ajoutez les arguments manquants dans cet appel.
```

Le diagnostic ne prétend pas connaître la valeur à fournir : il identifie seulement la correction structurelle certaine.

## Frontières par domaine

- **Parser / élaboration :** token ou nœud fautif, règle syntaxique attendue, contexte de récupération.
- **Types :** type attendu/trouvé, contraintes contradictoires, origine des contraintes et substitutions pertinentes.
- **QTT / ownership :** ressource concernée, multiplicité autorisée/observée, portée et emprunts encore actifs.
- **MIR / backends :** phase exacte, invariant violé, fonction/bloc/instruction et distinction entre construction non supportée et bug interne.
- **Capacités / sécurité :** opération refusée, capability et scope requis, origine du refus ; ne jamais suggérer de contourner une politique de sécurité.
- **Concurrence / acteurs :** acteur, message, état, invariant ou budget impliqué ; distinguer deadlock prouvé et simple suspicion.
- **Runtime / réseau :** opération, ressource ou handle, état observé, cause système disponible et action de récupération sûre.
- **Interopérabilité / outils :** outil externe, provenance, statut, limite ou échec ; une affirmation externe n'est jamais élevée au rang de preuve locale par le diagnostic.

## Contrats des consommateurs

- **CLI :** message lisible, code stable, source et plage, aide sur une ligne séparée.
- **LSP :** `Diagnostic.code` stable ; aide dans `Diagnostic.data.help` ; messages toujours sérialisés en JSON valide.
- **Hab :** navigation à la plage primaire, inspection des informations liées, comparaison des corrections et application explicite.
- **CI / tests :** assertions sur le code, la plage et les champs structurés, pas seulement sur le texte affiché.
- **Assistance IA :** consomme les champs structurés et leur provenance ; ne peut ni inventer une correction garantie ni modifier le programme sans validation.

## Critères d'acceptation

1. Chaque diagnostic utilisateur courant possède un code stable et un emplacement fiable.
2. Les erreurs syntaxiques et les erreurs de type ne se réduisent pas à « invalid » ou « unsupported » sans contexte.
3. Les messages et aides contenant guillemets, retours à la ligne ou caractères Unicode restent valides dans le protocole LSP.
4. L'absence de correction sûre est représentée explicitement par l'absence de `help`, pas par un conseil générique trompeur.
5. Les tests vérifient les codes, plages, suggestions et cas de compatibilité.
6. Les erreurs internes et les erreurs de ressources ne sont jamais transformées en erreurs de programme.
7. Le catalogue des codes, la spécification, le livre et les tests évoluent ensemble.

## Livraison actuelle et limites

Cette tranche ajoute les champs `code` et `help`, des plages de début/fin, les méthodes détaillées du collecteur, le signalement terminal d'une collecte incomplète, un diagnostic de syntaxe `E0001`, un diagnostic d'arité `E1002`, un diagnostic de référence non définie `E1001` dans le contrôle strict, et leur transport LSP. Le contrôle strict reste opt-in et conserve ses limites de portée documentées ; les autres domaines ci-dessus définissent le contrat cible et ne sont pas encore tous raccordés à ce modèle.


La conservation des plages source est elle-même une opération obligatoire. Si l'allocation d'une entrée de position échoue pendant la construction de l'AST/Core, le compilateur propage l'erreur de ressource et interrompt ce contrôle ; il ne continue pas avec une position artificielle `0:0`. Les deux bornes (début et fin) doivent être enregistrées avant que le nœud puisse être consommé par le contrôle strict.
