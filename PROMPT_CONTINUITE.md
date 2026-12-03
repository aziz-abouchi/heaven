# PROMPT_CONTINUITE — Heaven (2026-12-03)

## ✅ Terminé aujourd'hui
- [x] Documentation — Annexes H (Limitations connues) et I (Spécifications MIR) ajoutées au livre mdBook
- [x] MIR — Liaison des paramètres nommés dans desugarClauses pour visibilité dans gardes et corps
- [x] Test 43 — multi-clauses + signature explicite + paramètre nommé passe sans contour
- [x] Workflow de déploiement GitHub Pages prêt et déclenché

## 🔄 En cours / À poursuivre
- [ ] Tester les gardes avec paramètres nommés + signature explicite
- [ ] Mettre à jour la doc des limitations connues — supprimer le contour "signature + garde"
- [ ] Nettoyer multiClauseEligible — restaurer la vérification complète des motifs
- [ ] Améliorer messages d'erreur compilateur

## 📌 Notes techniques
- Le test 43 fonctionne maintenant via deux chemins : générique ET optimisé
- build.zig : module mir_lower déclaré séparément depuis src/commands/mir_lower.zig
- La boucle de liaison dans desugarClauses enveloppe le bloc de let pour rendre les paramètres visibles
