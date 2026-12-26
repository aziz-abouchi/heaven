# Chapitre 41 — Sémantique formelle de Heaven

> **Statut** : squelette (2026-11-03). Corps formel à rédiger.
> Public prioritaire : rigueur mathématique. Encadrés narratifs pour
> littéraires et philosophes.
>
> Références structurantes : Pony (`fast-cheap-with-proof.pdf`),
> CompCert (Leroy), *HoTT Book* (Univalent Foundations Program),
> Pierce *Types and Programming Languages*.

---

## 41.1 Pourquoi formaliser

*Encadré narratif — à rédiger.*

Pourquoi un langage a besoin d'une preuve mathématique de sa correction.
Trois précédents industriels : CompCert (C, CompCert C), RustBelt (Rust),
Pony (types de capacités). Position de Heaven (décision du 2026-12-26) : noyau cubique computationnel comme cible ; socle dépendant minimal, sans CIC classique complet autonome.

## 41.2 Syntaxe du noyau

Renvoi `docs/spec/_core_syntax.md` §1.2.

*À rédiger* : présentation des Term, conventions de nommage (HoTT Book),
BNF complète.

## 41.3 Système de typage

Renvoi `docs/spec/_core_typing.md` (à créer).

*À rédiger* : règles de formation, introduction, élimination ;
hiérarchie prédicative ; jugements `Γ ⊢ t : A`.

## 41.4 Sémantique opérationnelle

Renvoi `docs/spec/_core_opsem.md` (à créer).

*À rédiger* : valeurs, β/ι/δ/ζ, congruence, `whnf` (kernel/peano.zig:223).

## 41.5 Métathéorie

*À rédiger* :
- **Progress** : `⊢ t : A ⇒ t value ∨ ∃ t'. t → t'`
- **Preservation** : `⊢ t : A ∧ t → t' ⇒ ⊢ t' : A`
- **Canonicité** : `⊢ t : Nat ⇒ t ≡ zero ∨ ∃ u. t ≡ succ u`
- **Normalisation forte** (CIC) — énoncé, preuve esquissée (Tait/Girard)

## 41.6 HoTT cible — Layer 2

Renvoi `_core_syntax.md` §3.

*À rédiger* : Path, J, univalence, HIT. Ce qui manque au kernel pour
tenir la promesse HoTT. Roadmap technique.

## 41.7 Mécanisation Cubical Agda

*À rédiger* : correspondance Term Heaven ↔ Term Cubical Agda.
`Cubical.Foundations.Equiv`, `Cubical.HITs.*`. Repo `heaven-formal/`.

## 41.8 Ce que ça garantit — et ce que ça ne garantit pas

*Encadré narratif + liste formelle.*

**État réel au 2026-12-25 — ne pas confondre cible et garantie livrée.**
Le noyau Peano (`src/kernel/peano.zig`) possède un vérificateur de termes
et une suite de tests ; son implémentation Zig n'est pas formellement
vérifiée. La formation de `Eq A x y` et `refl` est universe-polymorphe,
mais l'élimination disponible (`eq_rect_nat`) reste limitée à `Nat`.
La signature Peano, les axiomes admis et les règles de réduction font partie
du TCB. Le pont Core → Peano ne couvre qu'un sous-ensemble et ne lie pas
encore chaque théorème `.hvn` au type vérifié.

Le prototype `verifyByInduction` a été désactivé : il vérifiait un terme
fixe de commutativité au lieu de construire une preuve pour le théorème
courant et ne déchargeait pas correctement l'hypothèse d'induction. Il ne
peut donc attribuer aucun statut certifié. Seul un terme accepté par le
noyau pour son type exact peut recevoir `kernel_certified` ; les tests
structurels et différentiels ne prouvent pas la soundness du noyau.

Ce qui reste une cible : soundness démontrée du noyau, canonicité,
normalisation, `Path`, univalence et HIT. Le runtime (`expr.zig`), le
bridge C, les I/O, MIR, QBE et WASM ne sont pas certifiés par ce noyau.
Voir `docs/spec/_trust_base.md` pour le TCB, les hypothèses et les niveaux
d'évidence.

---

## Plan de travail

| Section | Dépend de | Effort |
|---|---|---|
| 41.1 | — | 1 session |
| 41.2 | `_core_syntax.md` | 1 session |
| 41.3 | `_core_typing.md` | 1–2 sessions |
| 41.4 | `_core_opsem.md` | 1 session |
| 41.5 | 41.2–41.4 | 2 sessions |
| 41.6 | `_core_syntax.md` §3 | 1 session |
| 41.7 | `heaven-formal/` init | 2 semaines |
| 41.8 | 41.5 | 1 session |

**Session A terminée** = squelette + `_core_syntax.md` draft v0.
**Session B** = retour au code : **Propagators V1**.

<!-- HORIZON-CUBICAL-CH41-2026-11-16 -->
### Note de clarification (2026-11-16)

La mécanisation Cubical Agda mentionnée en 41.7 reste exploratoire. Trois conditions cumulatives sont requises avant tout raccordement au chemin de certification : (a) soundness du noyau (aucun `verified` sans validation indépendante), (b) noyau CIC consolidé (application dépendante, quotients, conversion β vérifiés), (c) type `Path` natif avec sémantique effective (univalence, HIT), distinct de la façade symbolique `lib/hott/path.hvn`. Voir chapitre 22 pour la discussion HoTT/HITs/univalence.



## Décision de fondation — 2026-12-26

La cible n'est pas de compléter un CIC classique autonome avant d'entamer
HoTT. Heaven vise un noyau de théorie des types dépendants cubique et
computationnel. Le socle `Π`, `Σ`, univers, inductifs, substitution et
conversion reste nécessaire, mais il doit être conçu pour les dimensions,
les chemins dépendants, la composition de Kan et `Glue`. Aucun principe UIP/K
ne doit être ajouté au profil cubique. L'univalence doit découler du calcul,
pas d'un axiome opaque.

Cette décision est une direction d'architecture, pas une capacité livrée.
Voir [`_cubical_foundations_roadmap.md`](../../spec/_cubical_foundations_roadmap.md)
pour les phases, critères d'acceptation et limites.


## Spécification auto-hébergée et état du noyau

La trajectoire de formalisation est décrite dans [`docs/spec/_formal_specification.md`](../../spec/_formal_specification.md). Le modèle exécutable de shift/substitution De Bruijn est conservé dans `tests/formal_peano_debruijn.hvn` ; il constitue un corpus de régression du langage, pas une preuve du noyau Zig. L'état descriptif du noyau Peano et ses limites sont consignés dans [`docs/spec/_peano_kernel_semantics.md`](../../spec/_peano_kernel_semantics.md). La cible théorique reste la HoTT cubique computationnelle décidée au chapitre de fondation : aucun résultat de mécanisation cubique n'est revendiqué ici.
