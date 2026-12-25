# Capture dans evaluate : plan historique

> Ce document décrit le plan initial de 2026-10-14. Il est conservé pour l'historique, mais sa proposition de push/pop autour de l'évaluateur récursif ne permet pas de reprendre une activation Zig après unwind. La décision actuelle est dans [`_r1_eval_machine.md`](./_r1_eval_machine.md).

# Capture dans evaluate : plan de branchement

**Date** : 2026-10-14
**Statut** : analyse pre-vol. Implementation a planifier.
**But historique** : documenter le branchement de CaptureStack dans
evaluate, pour la preemption native (A / 3a-3b).

## Probleme

Le tree-walker evaluate (engine_expr.zig) est recursif direct :
chaque appel cree une frame native Zig. Sur SuspendRequested,
la pile native se defait via try, et l'etat intermediaire est
perdu.

Resultat : une tache suspendue au milieu d'une expression ne
peut pas reprendre. Le fix A+B (D31) masque ce probleme en
marquant .blocked -- la tache est perdue.

## Objectif

Faire que evaluate empile une frame logique sur une
CaptureStack a chaque descente, et que cette pile devienne
un objet Continuation sur SuspendRequested. throwCont restaure.

## Obstacles chiffres (inventaire 2026-10-14)

| Site | Nombre |
|---|---|
| Magics evalues par evalMagic | 77 |
| Sites try evaluate(args_snap[i]) dans evalMagic | 30+ |
| Sites try evaluate dans .apply | 3 |
| Boucles for args dans evalMagic | 2 |

## Decision proposee

Proposition historique, insuffisante pour la reprise exacte :

    if (engine.capturing) {
        try engine.capture_stack.push(.{
            .prompt = engine.current_prompt,
            .position = id,
            .env = @intFromPtr(env),
        });
    }
    defer if (engine.capturing) _ = engine.capture_stack.pop();

Un seul hook, active uniquement par le scheduler (flag
engine.capturing). Overhead nul en usage normal.

## Etapes

- A-1 : pre-vol (ce document).
- A-2 : flag engine.capturing + push/pop conditionnel.
- A-3 : captureCont sur SuspendRequested + reprise.
- A-4 : tests preemptive_split + non-regression complete.

## Etat 2026-10-14 (soir)

**A-2 livre** : hook conditionnel `engine.capturing` + push/pop
dans `evaluate`. Inerte en usage normal (capturing=false par
defaut). Non-regression validee.

**A-3a livre** : `TaskState.preempted` + reprise par redemarrage.
`test_preemptive_split` 0/2 -> 3/3.

**Note tests Zig** : les tests unitaires A-2 places dans
`engine_expr.zig` cassaient bigint/hashmap/parser. Hypothesis :
specialisation `CaptureStack.init(std.testing.allocator)` fuit
dans le binaire ReleaseFast. Tests retires (commit bbaa798).
Tests d'integration `.hvn` couvrent la fonction.

**A-3b (historique)** : la reprise exacte via `captureCont` n'a pas été obtenue par le simple branchement de la pile symbolique.
Effort 2-3 sessions. Voir les 4 obstacles chiffres ci-dessus.

## Correction du contrat courant (2026-12-25)

Le statut A-3a ci-dessous est historique. La stratégie abort-relaunch
a été retirée le 2026-12-24 : une tâche dont le budget expire sans
continuation reprenable est désormais annulée (`.cancelled`), et
`.preempted` est réservé à une reprise exacte future. Un `yield`
explicite reste coopératif et réinscrit la tâche avec son nouvel état.
Voir `_preemption.md`, `_preemptive_continuations_qtt.md` et
`_r1_eval_machine.md` pour le contrat et l'architecture actuels.

## Status historique 2026-10-26 (remplacé le 2026-12-25)

- **A-2** (hook `engine.capturing` + push/pop conditionnel) : livré
  (2026-10-14).
- **A-3a** (abort-relaunch) : **validé** cette session. Une tâche
  préemptée (`.preempted`) garde son `current_state` (dernier yield)
  et est relancée depuis cet état au prochain `schedule`. Test :
  `tests/test_abort_relaunch.hvn`.
- **A-3b** (reprise exacte) : non implémenté. La capture/restauration de frames symboliques ne restaure pas les continuations de retour natives. Voir `_r1_eval_machine.md`.

