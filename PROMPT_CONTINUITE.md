# PROMPT_CONTINUITE — Heaven (2026-12-29)

## ✅ Terminé (déc. 2026)

### Kernel HoTT F1 (CIC minimal auditable)
- #458 : shiftUp De Bruijn + vérif application dépendante + substitution codomaine
- #489 : universe arithmetic (universeLevelsEqual, getConcrete réductible), proof irrelevance retirée de la conversion

### MPST P1 / Gate 0.3.0 ✅
- #382 : endpoints locaux (ep_send/ep_recv/ep_close), ep_recv_message (check label runtime), tests négatifs
- Payload type = metadata (check runtime = P2, documenté)

### Runtime / interop / perf
- #502/#387 : télémétrie native + ordonnancement distribué adaptatif (specs)
- #470/#463/#418 : traduction C->Heaven mesurée, rejet atomique MLCPD, collisions ABI
- #436/#423/#429 : contrats ressources/streaming, provenance métriques, cache CI
- #399 : doctor JSON natif

### Types / Store / sécurité
- #301 : substitution dépendante + Sigma + QPi + syntaxe QTT
- #294 : WaitKey, beginWait/wakeWait/abortWait, Actor.sendOwned
- #393/#398 : snapshots borrow HM, trust-base Store
- #390 : leases River (distinction erreurs validation)

## 🔄 En cours / À poursuivre

- HoTT F1 : reste nat_ind/eq_rect_nat axiomes, positivité inductifs, éliminateur J, corpus tests kernel
- HoTT F2 : chemins sans UIP (après F1 stable)
- MPST P2 / 0.6.0 : choix multipartites, versions protocole, timeouts, annulation, partitions
- QTT contrat commun : Core -> MIR -> runtime (partiel, let linear/erased/many OK)
- @wasm : spec _wasm_escape.md écrite, implémentation 3-4 h
- Ordonnanceur multi-nœuds : specs _placement_migration.md, _distributed_resource_scheduling.md
- Auto-optimisation : spec _self_optimization.md (#407, architecture cible)
- Root-infix bug : ((A) * 100 + B) mal parsé (spec _parser_root_infix_limitation.md)
- WASM bootstrap : Zig -> Heaven WASI -> recompile sources

## 📌 Notes

- CI main verte sur a1f7c261 (29 déc)
- and/or infixe ajouté (#382) - utile pour le selfhost
- -Dwebrtc-native : link non validé end-to-end (RAM ~2 Gi insuffisante)
- docs/PRODUCT_ROADMAP.md : gates HoTT H0-H4, OTP R0-R2, MPST P0-P3, WASI

## Voir aussi

- docs/PRODUCT_ROADMAP.md - maturity gates
- docs/spec/_cubical_foundations_roadmap.md - HoTT F0->F7
- docs/spec/_theory_map_heaven.md - 10 théories candidates
- docs/spec/_self_optimization.md, _distributed_resource_scheduling.md
- docs/spec/_mpst_plan.md - MPST roadmap
- docs/STATUS.md (29 déc)
