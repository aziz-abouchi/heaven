# World Model, ontologie et calcul scientifique

## Objectif
Représenter des connaissances et notations disciplinaires comme objets typés et manipulables, pas seulement comme texte.

## Architecture
- Ontologie versionnée, concepts, relations, unités et provenance.
- Parseurs de notations mathématiques, physiques, chimiques, biologiques et d'ingénierie vers des représentations typées.
- CAS, e-graphs, miniKanren/Prolog et raisonnement sous contraintes.
- Assistant de connaissance interne/provider-neutral, séparé du kernel et de la sémantique du langage.

## Épistémologie
Chaque assertion porte source, date/version, contexte, incertitude, hypothèses et statut : observée, rapportée, inférée, conjecturée ou prouvée. Les sorties du modèle ne modifient jamais implicitement les règles du langage. Une preuve n'est reconnue que si le checker la valide.

## Étapes
1. Définir schéma de provenance et identité des connaissances.
2. Définir noyau ontologique et unités dimensionnelles.
3. Ajouter parseurs typés de notations et validation.
4. Intégrer CAS/e-graph/logic engine (#703).
5. Relier assistant et runtime provider-neutral (#702).
6. Construire jeux d'évaluation, traçabilité et tests de contamination/hallucination.

## Limites
Ne pas présenter une synthèse probabiliste comme vérité formelle ; conserver les contradictions et versions concurrentes.
