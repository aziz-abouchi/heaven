#!/usr/bin/env python3
"""Generateur de programmes Heaven entiers, fermes et deterministes (par graine).

Le programme = un prelude fixe + une expression entiere aleatoire. L'expression
est un arbre (tuples) : il est rendu en texte par `render`, ce qui garantit
l'equilibrage des parentheses, et il peut etre reduit sous-arbre par
sous-arbre par difffuzz.py. Les entiers restent petits (modulos), la
terminaison est garantie (recursions bornees par un modulo).

Types de noeuds : 'i' (entier), 's' (chaine), 't' (type algebrique T du prelude).
"""
import os
import random

# FUZZ_CROSSDATA=1 : ajoute un second `data` (U) et une fonction `tw` dont les clauses
# melangent des constructeurs de T et de U de meme position (TA et UA : tag 1, a
# champs). L'AST les distingue par leur nom ; le MIR doit REFUSER la fonction, jamais
# rendre une valeur fausse (classe DIVERGE). Hors de ce mode, les programmes generes
# pour une graine donnee sont inchanges.
CROSSDATA = os.environ.get("FUZZ_CROSSDATA") == "1"

PRELUDE = """data T = TC | TA x | TB l r
tv TC = 0
tv (TA x) = x
tv (TB l r) = l + r
fibx n = (if (< n 2) n (+ (fibx (- n 1)) (fibx (- n 2))))
sumto n = (if (< n 1) 0 (+ n (sumto (- n 1))))
eqs s = (if (= s "ab") 1 0)
"""

if CROSSDATA:
    PRELUDE += """data U = UC | UA x y
tw (TA x) = x + 1
tw (UA a b) = a + b + 100
"""

CMPS = ["<", ">", "="]


def gen_i(r, d, scope):
    if d <= 0:
        return leaf_i(r, scope)
    k = r.randrange(17 if CROSSDATA else 15)
    sub = lambda: gen_i(r, d - 1, scope)
    if k == 15:
        return ("tw", ("ta", sub()))
    if k == 16:
        return ("twu", sub(), sub())
    if k == 0:
        return leaf_i(r, scope)
    if k == 1:
        return ("bin", "+", sub(), sub())
    if k == 2:
        return ("bin", "-", sub(), sub())
    if k == 3:
        return ("mul", sub(), sub())
    if k == 4:
        return ("modk", sub(), r.randrange(1, 9))
    if k == 5 or k == 6:
        return ("if", r.choice(CMPS), sub(), sub(), sub(), sub())
    if k == 7:
        return ("slen", gen_s(r, d - 1, scope))
    if k == 8:
        return ("tv", gen_t(r, d - 1, scope))
    if k == 9:
        return ("fib", sub())
    if k == 10:
        return ("sum", sub())
    if k == 11:
        return ("eqs", gen_s(r, d - 1, scope))
    if k == 12:
        return ("fst", sub(), sub())
    if k == 13:
        return ("snd", sub(), sub())
    v = "v%d" % len(scope)
    e = sub()
    return ("let", v, e, gen_i(r, d - 1, scope + [v]))


def leaf_i(r, scope):
    if scope and r.randrange(2):
        return ("var", r.choice(scope))
    return ("lit", r.randrange(0, 21))


def gen_s(r, d, scope):
    if d <= 0:
        return ("slit", r.choice(["a", "b", "bc", "ab", ""]))
    k = r.randrange(4)
    if k == 0:
        return ("sconcat", gen_s(r, d - 1, scope), gen_s(r, d - 1, scope))
    if k == 1:
        return ("i2s", gen_i(r, d - 1, scope))
    return ("slit", r.choice(["a", "b", "bc", "ab", ""]))


def gen_t(r, d, scope):
    k = r.randrange(3)
    if d <= 0 or k == 0:
        return ("tc",)
    if k == 1:
        return ("ta", gen_i(r, d - 1, scope))
    return ("tb", gen_i(r, d - 1, scope), gen_i(r, d - 1, scope))


def render(n):
    t = n[0]
    if t == "lit":
        return str(n[1])
    if t == "var":
        return n[1]
    if t == "bin":
        return "(%s %s %s)" % (n[1], render(n[2]), render(n[3]))
    if t == "mul":
        return "(* (%% %s 97) (%% %s 89))" % (render(n[1]), render(n[2]))
    if t == "modk":
        return "(%% %s %d)" % (render(n[1]), n[2])
    if t == "if":
        return "(if (%s %s %s) %s %s)" % (n[1], render(n[2]), render(n[3]), render(n[4]), render(n[5]))
    if t == "slen":
        return "(string_length %s)" % render(n[1])
    if t == "tv":
        return "(tv %s)" % render(n[1])
    if t == "fib":
        return "(fibx (%% %s 12))" % render(n[1])
    if t == "sum":
        return "(sumto (%% %s 30))" % render(n[1])
    if t == "eqs":
        return "(eqs %s)" % render(n[1])
    if t == "fst":
        return "(fst (pair %s %s))" % (render(n[1]), render(n[2]))
    if t == "snd":
        return "(snd (pair %s %s))" % (render(n[1]), render(n[2]))
    if t == "tw":
        return "(tw %s)" % render(n[1])
    if t == "twu":
        return "(tw (UA %s %s))" % (render(n[1]), render(n[2]))
    if t == "let":
        return "(let %s %s %s)" % (n[1], render(n[2]), render(n[3]))
    if t == "slit":
        return '"%s"' % n[1]
    if t == "sconcat":
        return "(string_concat %s %s)" % (render(n[1]), render(n[2]))
    if t == "i2s":
        return "(int_to_string %s)" % render(n[1])
    if t == "tc":
        return "TC"
    if t == "ta":
        return "(TA %s)" % render(n[1])
    if t == "tb":
        return "(TB %s %s)" % (render(n[1]), render(n[2]))
    raise ValueError(t)


KIND = {"lit": "i", "var": "i", "bin": "i", "mul": "i", "modk": "i", "if": "i",
        "slen": "i", "tv": "i", "fib": "i", "sum": "i", "eqs": "i", "fst": "i",
        "snd": "i", "tw": "i", "twu": "i", "let": "i", "slit": "s", "sconcat": "s", "i2s": "s",
        "tc": "t", "ta": "t", "tb": "t"}


def kind(n):
    return KIND[n[0]]


def tree(seed, depth=5):
    return gen_i(random.Random(seed), depth, [])


def program(n, root=False):
    """Par defaut l'expression est le corps d'une fonction `fz` appelee avec 0.
    root=True la place a la racine du fichier : l'AST laisse alors non evaluee
    une expression qui melange (let ...) et un appel string_length/int_to_string
    (voir docs/spec/_differential_fuzzing.md, constat F1) ; ce mode sert a la
    mesurer, pas au fuzzing courant, car il masque les autres ecarts."""
    if root:
        return PRELUDE + render(n) + "\n"
    return PRELUDE + "fz n = " + render(n) + "\n(fz 0)\n"


if __name__ == "__main__":
    import sys
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    depth = int(sys.argv[2]) if len(sys.argv) > 2 else 5
    sys.stdout.write(program(tree(seed, depth)))
