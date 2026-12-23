#!/usr/bin/env python3
"""Testeur differentiel AST / MIR / QBE (/ WASM) sur des programmes generes.

Usage : python3 tests/fuzz/difffuzz.py [N=200] [graine0=1] [profondeur=5] [dossier=/tmp/difffuzz]
Doit etre lance depuis la racine du depot (core/std est relatif au repertoire courant).
Variables : HEAVEN_BIN (defaut zig-out/bin/heaven), FUZZ_WORKERS, FUZZ_WASM=1 (exige wasmtime).

Classes (par programme) :
  OK          les moteurs qui produisent une valeur donnent la meme
  DIVERGE     deux moteurs donnent des valeurs entieres differentes   -> bug
  AST_SYM     l'AST ne rend pas un entier (expression non evaluee) alors que
              MIR et QBE s'accordent                                  -> bug de l'AST
  CRASH       signal / panic / timeout d'un moteur                    -> bug
  REJECT      MIR ou QBE refuse le programme (compile-qbe echoue)     -> couverture, pas un bug
  GEN_BAD     aucun moteur ne produit d'entier : defaut du generateur
Chaque ecart (DIVERGE, AST_SYM, CRASH) est reduit (arbre) et range dans <dossier>/<classe>-<graine>.hvn.
"""
import os, re, subprocess, sys, tempfile, shutil
import threading
from concurrent.futures import ThreadPoolExecutor

# compile-qbe ecrit dans ./.zig-qbe-tmp (repertoire courant) : un seul a la fois.
QBE_LOCK = threading.Lock()

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_prog as G

H = os.environ.get("HEAVEN_BIN", "zig-out/bin/heaven")
ENV = dict(os.environ, HEAVEN_NO_LEAK_CHECK="1")
NOISE = re.compile(r"error\.ArityMismatch|✓ clause enregistrée|error\(gpa\)|Unable to print|MEMORY LEAK|Memory clean|^\(\)$|^$")
INT = re.compile(r"^-?\d+$")


def sh(cmd, timeout):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=ENV, errors="replace")
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"


def clean(out):
    ls = [l for l in out.splitlines() if not NOISE.search(l)]
    ls = ["1" if l == "true" else "0" if l == "false" else l for l in ls]
    return "\n".join(ls).strip()


def run_engines(src, tmp, only=None):
    """-> dict moteur -> (statut, texte). statut : val | rej | crash. `only` : sous-ensemble de moteurs."""
    f = os.path.join(tmp, "p.hvn")
    open(f, "w").write(src)
    want = lambda m: only is None or m in only
    res = {}
    # Le chemin AST historique peut écrire la valeur sur stderr selon le backend
    # d'affichage. Conserver la capture combinée (stdout + stderr) évite de
    # transformer une valeur valide en AST_SYM simplement parce que le flux diffère.
    rc, out, err = sh([H, "run", f], 30)
    ast_output = clean(out + "\\n" + err)
    if rc >= 124 or rc < 0:
        res["ast"] = ("crash", "rc=%d" % rc)
    elif rc != 0:
        res["ast"] = ("rej", ast_output)
    else:
        res["ast"] = ("val", ast_output)
    if want("mir"):
        rc, out, err = sh([H, "run-mir", f], 60)
        if rc >= 124 or rc < 0:
            res["mir"] = ("crash", "rc=%d" % rc)
        elif rc != 0:
            res["mir"] = ("rej", clean(err or out))
        else:
            res["mir"] = ("val", clean(out))
    if want("qbe"):
        b = os.path.join(tmp, "p.bin")
        with QBE_LOCK:
            rc, out, err = sh([H, "compile-qbe", f, "-o", b], 120)
            if rc == 0 and os.path.exists(b):
                shutil.copy(b, b + ".x")
                os.replace(b + ".x", b)
        if rc != 0 or not os.path.exists(b):
            res["qbe"] = ("rej", "")
        else:
            try:
                rc, out, err = sh([b], 10)
            except OSError:
                rc, out = 126, ""
            res["qbe"] = ("crash", "rc=%d" % rc) if rc >= 128 or rc == 124 else ("val", clean(out))
    if want("wasm") and os.environ.get("FUZZ_WASM") == "1":
        w = os.path.join(tmp, "p.wat")
        rc, out, err = sh([H, "compile-wasm", f, "-o", w], 120)
        if rc != 0 or not os.path.exists(w):
            res["wasm"] = ("rej", "")
        else:
            rc, out, err = sh(["wasmtime", "--invoke", "main", w], 30)
            res["wasm"] = ("val", clean(out)) if rc == 0 else ("crash", "rc=%d" % rc)
    return res


def classify(res):
    if any(s == "crash" for s, _ in res.values()):
        return "CRASH"
    vals = {k: t for k, (s, t) in res.items() if s == "val" and INT.match(t)}
    ast_int = "ast" in vals
    ast_nonvalue = res.get("ast", (None,))[0] == "val" and not ast_int
    others = {k: v for k, v in vals.items() if k != "ast"}
    if len(set(vals.values())) > 1:
        if ast_nonvalue and len(set(others.values())) == 1:
            return "AST_SYM"
        return "DIVERGE"
    if ast_nonvalue and others:
        return "AST_SYM"
    if not vals:
        return "REJECT" if any(s == "rej" for s, _ in res.values()) else "GEN_BAD"
    if any(s == "rej" for s, _ in res.values()):
        return "REJECT"
    return "OK"


ROOT = os.environ.get("FUZZ_ROOT") == "1"


def prog(tree):
    return G.program(tree, root=ROOT)


def interesting(tree, want):
    # AST_SYM se reconnait avec l'AST et le MIR seuls : reduction ~3 fois plus rapide.
    only = ("ast", "mir") if want == "AST_SYM" else None
    with tempfile.TemporaryDirectory() as tmp:
        return classify(run_engines(prog(tree), tmp, only)) == want


def children(n):
    return [c for c in n[1:] if isinstance(c, tuple)]


def candidates(n):
    """Remplacants plus simples du noeud n (meme sorte)."""
    k = G.kind(n)
    out = []
    if k == "i":
        out += [("lit", 0), ("lit", 1)] + [c for c in children(n) if G.kind(c) == "i"]
    elif k == "s":
        out += [("slit", "a")] + [c for c in children(n) if G.kind(c) == "s"]
    else:
        out += [("tc",)]
    return [c for c in out if c != n]


def replace_at(n, path, new):
    if not path:
        return new
    i = path[0]
    lst = list(n)
    lst[i] = replace_at(n[i], path[1:], new)
    return tuple(lst)


def paths(n, p=()):
    yield p
    for i, c in enumerate(n):
        if isinstance(c, tuple):
            yield from paths(c, p + (i,))


def get_at(n, path):
    for i in path:
        n = n[i]
    return n


def shrink(tree, want):
    changed = True
    while changed:
        changed = False
        for p in sorted(paths(tree), key=len):
            for c in candidates(get_at(tree, p)):
                t2 = replace_at(tree, p, c)
                if interesting(t2, want):
                    tree, changed = t2, True
                    break
            if changed:
                break
    return tree


def one(seed, depth):
    tree = G.tree(seed, depth)
    with tempfile.TemporaryDirectory() as tmp:
        res = run_engines(prog(tree), tmp)
    return seed, tree, classify(res), res


def main():
    N = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    s0 = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    depth = int(sys.argv[3]) if len(sys.argv) > 3 else 5
    outd = sys.argv[4] if len(sys.argv) > 4 else "/tmp/difffuzz"
    if not os.path.exists(H):
        sys.exit("binaire introuvable : %s (zig build -Dnetwork=false)" % H)
    shutil.rmtree(outd, ignore_errors=True)
    os.makedirs(outd)
    workers = int(os.environ.get("FUZZ_WORKERS", os.cpu_count() or 2))
    counts, bad = {}, []
    with ThreadPoolExecutor(workers) as ex:
        for seed, tree, cls, res in ex.map(lambda s: one(s, depth), range(s0, s0 + N)):
            counts[cls] = counts.get(cls, 0) + 1
            if cls in ("DIVERGE", "AST_SYM", "CRASH", "GEN_BAD"):
                bad.append((seed, tree, cls, res))
    print("== %d programmes, profondeur %d : %s" % (N, depth, ", ".join("%s=%d" % kv for kv in sorted(counts.items()))), flush=True)
    # La reduction coute des centaines d'executions : seuls les K premiers ecarts de
    # chaque classe sont reduits (FUZZ_SHRINK_MAX, defaut 3), les autres sont ranges tels quels.
    kmax = int(os.environ.get("FUZZ_SHRINK_MAX", "3"))
    done = {}
    for seed, tree, cls, res in bad:
        done[cls] = done.get(cls, 0) + 1
        small = shrink(tree, cls) if (cls != "GEN_BAD" and done[cls] <= kmax) else tree
        with tempfile.TemporaryDirectory() as tmp:
            r2 = run_engines(prog(small), tmp)
        name = "%s-%d.hvn" % (cls, seed)
        open(os.path.join(outd, name), "w").write(
            "-- %s graine %d (reduit) : %s\n" % (cls, seed, " ".join("%s=%s" % (k, t or s) for k, (s, t) in r2.items()))
            + prog(small))
        print("%-8s graine %-5d %s  %s" % (cls, seed, " ".join("%s=%s" % (k, (t or s)[:24]) for k, (s, t) in r2.items()), G.render(small)[:100]), flush=True)
    print("== ecarts reduits dans %s" % outd)
    sys.exit(1 if any(c in counts for c in ("DIVERGE", "AST_SYM", "CRASH", "GEN_BAD")) else 0)


if __name__ == "__main__":
    main()
