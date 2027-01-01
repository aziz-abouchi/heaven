# Base de confiance, sécurité et proof-carrying code

## Objectif
Réduire et documenter la base de confiance de Heaven ; vérifier les transformations et artefacts sans auto-certification.

## Architecture de confiance
- Kernel checker minimal et indépendant des producteurs de preuves.
- Format de certificat versionné, canonique, borné et validable hors du compilateur.
- Provenance source → Core → MIR → backend → artefact.
- Capabilities, sandbox, identité, autorisation, révocation et audit.
- Dépendances et toolchains épinglées ; attestations de build et reconstruction indépendante.

## Étapes
1. Inventorier TCB et frontières, avec menaces et hypothèses.
2. Définir format de certificat et limites anti-DoS.
3. Certifier progressivement passes Core/MIR et liens source.
4. Ajouter vérificateur indépendant et corpus malformé/adversarial.
5. Relier provenance aux paquets, P2P et déploiement (#706, #708, #713).
6. Définir réponse incident, révocation et récupération.

## Non-objectifs
Les tests, signatures, hashes, sandbox et attestations apportent des garanties différentes. Aucun n'est à lui seul une preuve de correction sémantique. Les garanties formelles sont limitées à ce que vérifie réellement le kernel.
