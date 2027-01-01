# Fédération, distribution et écosystème de paquets

## Objectif
Permettre à des nœuds Heaven de collaborer sans fusionner transport, identité, autorisation, exécution distante et sémantique OTP.

## Contrats
- Identité cryptographique des nœuds et clés gérées par frontière fournisseur éprouvée.
- Authentification mutuelle, autorisation par capability, admission bornée et révocation.
- Protocoles versionnés, sérialisation canonique, compatibilité et provenance.
- Séparation transport P2P, fédération, jobs distants et distribution OTP (#709).
- Paquets adressés par contenu, signatures, lockfiles, SBOM et builds reproductibles.

## Étapes
1. Cartographier transport/signaling/session/identity existants.
2. Fermer les risques d'admission et budgets réseau (#707, #715, #720).
3. Définir identité et providers cryptographiques (#708).
4. Définir protocole fédération et contrats MPST.
5. Construire laboratoire réseau adversarial déterministe (#716).
6. Relier jobs distants, store de paquets, attestations et rollback.

## Gates
Aucun service distant sans authentification, autorisation, quotas, cancellation et audit. Les tests réseau ne remplacent pas une analyse de protocole.
