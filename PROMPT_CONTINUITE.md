# PROMPT_CONTINUITE — Heaven (2026-12-28)

## ✅ Terminé (déc. 2026)

- Types dépendants + QTT : substitution capture-avoiding, Sigma, QPi, syntaxe QTT (#301, 28 déc)
- Runtime event waits : WaitKey, beginWait/wakeWait/abortWait, Actor.sendOwned (#294, 28 déc)
- HCF/IPFS : CIDv1 strict, block verification (#279)
- Bench harness cross-langage (#267)
- WebRTC natif : contrat + build -Dwebrtc-native (18 déc)
- Network ownership + signaling TCP (17-18 déc)
- Gardes + signatures + params nommés (14 déc)
- Specs : _wasm_escape.md, _parser_root_infix_limitation.md, _network_ownership.md, _placement_migration.md

## 🔄 En cours / À poursuivre

- RFC p2p-package-store (PR docs/p2p-package-store-rfc-2026-12-27)
- Implémenter @wasm (spec _wasm_escape.md écrite, 3-4 h)
- Ordonnanceur multi-nœuds (spec _placement_migration.md)
- Root-infix : infixe dans args de seq/block (spec écrite)
- lookup/elemIndex -> int_eq (6 UNSUP sur test_list.hvn)
- -Dwebrtc-native : link non validé end-to-end (RAM)
- WIP perf/fuzz (stash@{0}, 21 déc)

## 📌 Notes

- CI main verte sur 6dfc4d2
- PR #294 : flake 19s (curl wasmtime) mais run suivant ✓

## Voir aussi

- docs/spec/_wasm_escape.md
- docs/spec/_parser_root_infix_limitation.md
- docs/spec/_placement_migration.md
- STATUS.md (25 déc)
