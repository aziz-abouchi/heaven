#!/usr/bin/env python3
"""Mesures de representation de Heaven (chantier A0).

Pour chaque programme de bench/representation/programs/ :
  - verifie que les backends donnent la meme reponse ;
  - mesure temps (minimum sur plusieurs executions) et memoire maximale (RSS) du programme
    natif (compile-qbe) et de l'interpreteur MIR (run-mir) ;
  - en deduit le cout en octets par element : (RSS(N) - RSS(base)) / elements ;
  - releve les mots alloues du modele de cout (cost-run).

Aucune dependance hors bibliotheque standard. Lancer depuis n'importe ou :
    python3 bench/representation/measure.py --heaven zig-out/bin/heaven --label ReleaseFast
Les compteurs materiels (defauts de cache) ne sont pas disponibles ici : les effets de cache
ne sont lus qu'indirectement, via les temps.
"""
import argparse, json, os, platform, re, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
PROGRAMS = os.path.join(HERE, "programs")

# name, fichier, (N natif, N interpreteur MIR), N de base, nombre d'elements en fonction de N, attendu(N)
CASES = [
    dict(name="flags_u8", file="flags_u8.hvn", native=5_000_000, mir=300_000, base=10,
         elems=lambda n: n, unit="drapeau", expect=None),
    dict(name="flags_i64", file="flags_i64.hvn", native=5_000_000, mir=300_000, base=10,
         elems=lambda n: n, unit="drapeau", expect=None),
    dict(name="list_ints", file="list_ints.hvn", native=1_000_000, mir=200_000, base=10,
         elems=lambda n: n, unit="cellule cons", expect=lambda n: n * (n - 1) // 2),
    dict(name="tree_adt", file="tree_adt.hvn", native=18, mir=15, base=1,
         elems=lambda d: 2 ** d - 1, unit="noeud Node", expect=None),
    dict(name="fib_control", file="fib_control.hvn", native=32, mir=25, base=10,
         elems=None, unit="-", expect=None),
]
STRING_CASE = dict(name="string_len", file="string_len.hvn", native=20000, mir=10000, base=0)


def render(src_name, n, outdir):
    text = open(os.path.join(PROGRAMS, src_name)).read().replace("__N__", str(n))
    path = os.path.join(outdir, f"{os.path.splitext(src_name)[0]}_{n}.hvn")
    open(path, "w").write(text)
    return path


RSSRUN = None


def ensure_rssrun():
    """Compile le lanceur C une fois (cf. rssrun.c : evite le plancher de RSS herite de Python)."""
    global RSSRUN
    exe = os.path.join(tempfile.gettempdir(), "hv_rssrun")
    subprocess.run(["cc", "-O2", "-o", exe, os.path.join(HERE, "rssrun.c")], check=True)
    RSSRUN = exe


def run_measured(cmd, timeout):
    """Execute cmd depuis la racine du depot ; rend (secondes, ko max, premiere ligne, code)."""
    env = dict(os.environ, HEAVEN_NO_LEAK_CHECK="1")
    with tempfile.TemporaryFile("w+") as out, tempfile.TemporaryFile("w+") as err:
        p = subprocess.Popen([RSSRUN] + cmd, cwd=REPO, stdout=out, stderr=err, env=env,
                             start_new_session=True)
        timer = threading.Timer(timeout, lambda: os.killpg(p.pid, 9))
        timer.start()
        p.wait()
        timer.cancel()
        out.seek(0)
        err.seek(0)
        lines = [l.strip() for l in out.read().splitlines() if l.strip()]
        info = [l for l in err.read().splitlines() if l.startswith("RSSRUN ")]
    first = next((l for l in lines if not l.startswith("[") and "Memory" not in l), "")
    if not info:
        return float("nan"), 0, first, -1
    _, kb, sec, code = info[-1].split()
    return float(sec), int(kb), first, int(code)


def best_of(cmd, runs, timeout):
    if runs < 1:
        raise ValueError("--runs must be >= 1")
    res = [run_measured(cmd, timeout) for _ in range(runs)]
    failed = [r for r in res if r[3] != 0]
    if failed:
        raise RuntimeError(f"benchmark command failed (rc={failed[0][3]}): {cmd}")
    answers = {r[2] for r in res}
    if len(answers) != 1 or "" in answers:
        raise RuntimeError(f"benchmark output is empty or non-deterministic: {cmd}: {sorted(answers)}")
    times = sorted(r[0] for r in res)
    rss = sorted(r[1] for r in res)
    median_sec = times[len(times) // 2] if len(times) % 2 else (times[len(times)//2 - 1] + times[len(times)//2]) / 2
    median_rss = rss[len(rss) // 2] if len(rss) % 2 else (rss[len(rss)//2 - 1] + rss[len(rss)//2]) // 2
    return dict(sec=median_sec, min_sec=times[0], max_sec=times[-1],
                rss_kb=median_rss, answer=res[0][2], rc=0)


def build_native(heaven, prog, outdir):
    exe = prog[:-4] + ".bin"
    subprocess.run([heaven, "compile-qbe", prog, "-o", exe], cwd=REPO, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   env=dict(os.environ, HEAVEN_NO_LEAK_CHECK="1"))
    return exe


def cost_words(heaven, prog):
    r = subprocess.run([heaven, "cost-run", prog], cwd=REPO, capture_output=True, text=True,
                       env=dict(os.environ, HEAVEN_NO_LEAK_CHECK="1"))
    m = re.search(r"^A \(mots de 8 octets alloues, cumul\) : (\d+)", r.stdout, re.M)
    d = re.search(r"^D \(profondeur de pile max, racine comprise\) : (\d+)", r.stdout, re.M)
    return (int(m.group(1)) if m else None, int(d.group(1)) if d else None)


def measure_case(heaven, case, outdir, runs):
    row = dict(name=case["name"], unit=case["unit"])
    for backend in ("native", "mir"):
        n = case[backend]
        pb, pf = render(case["file"], case["base"], outdir), render(case["file"], n, outdir)
        if backend == "native":
            cb, cf = [build_native(heaven, pb, outdir)], [build_native(heaven, pf, outdir)]
        else:
            cb, cf = [heaven, "run-mir", pb], [heaven, "run-mir", pf]
        mb = best_of(cb, runs, 120)
        mf = best_of(cf, runs, 600)
        elems = case["elems"](n) if case["elems"] else None
        entry = dict(n=n, sec=mf["sec"], min_sec=mf["min_sec"], max_sec=mf["max_sec"],
                     rss_kb=mf["rss_kb"], base_rss_kb=mb["rss_kb"],
                     answer=mf["answer"], rc=mf["rc"])
        if case["expect"]:
            entry["expected"] = str(case["expect"](n))
            if entry["answer"] != entry["expected"]:
                raise RuntimeError(f"{case['name']} {backend}: expected {entry['expected']}, got {entry['answer']}")
        if elems:
            entry["elems"] = elems
            entry["bytes_per_elem"] = (mf["rss_kb"] - mb["rss_kb"]) * 1024 / elems
        row[backend] = entry
    # reponse identique entre backends a N commun : on compare au plus petit N via le MIR
    small = render(case["file"], 10 if case["name"] != "tree_adt" else 4, outdir)
    exe = build_native(heaven, small, outdir)
    a = best_of([exe], 1, 60)["answer"]
    b = best_of([heaven, "run-mir", small], 1, 120)["answer"]
    row["agree_small"] = (a == b and a != "")
    if not row["agree_small"]:
        raise RuntimeError(f"{case['name']}: native/MIR differential failed at the small input (native={a!r}, MIR={b!r})")
    mir_small = render(case["file"], 1000 if case["name"] not in ("tree_adt", "fib_control") else
                       (8 if case["name"] == "tree_adt" else 15), outdir)
    row["cost_A_words"], row["cost_D"] = cost_words(heaven, mir_small)
    row["cost_N"] = int(re.search(r"_(\d+)\.hvn$", mir_small).group(1))
    return row


def measure_string(heaven, outdir, runs):
    """Temps par appel de string_length = (t(M) - t(0)) / M sur une chaine de 1 MiB."""
    case, row = STRING_CASE, dict(name="string_len", unit="appel")
    for backend in ("native", "mir"):
        m = case[backend]
        p0, pm = render(case["file"], 0, outdir), render(case["file"], m, outdir)
        if backend == "native":
            c0, cm = [build_native(heaven, p0, outdir)], [build_native(heaven, pm, outdir)]
        else:
            c0, cm = [heaven, "run-mir", p0], [heaven, "run-mir", pm]
        r0, rm = best_of(c0, runs, 600), best_of(cm, runs, 600)
        row[backend] = dict(m=m, sec0=r0["sec"], secm=rm["sec"], answer=rm["answer"],
                            us_per_call=(rm["sec"] - r0["sec"]) / m * 1e6,
                            expected=str(8 * 2 ** 17 * m))
    return row


def machine():
    cpu = ""
    try:
        for l in open("/proc/cpuinfo"):
            if l.startswith("model name"):
                cpu = l.split(":", 1)[1].strip()
                break
    except OSError:
        pass
    return dict(cpu=cpu, cores=os.cpu_count(), platform=platform.platform(),
                python=platform.python_version())


def fmt_mb(kb):
    return f"{kb / 1024:.1f}"


def to_markdown(meta, rows, srow):
    L = []
    L.append(f"Mesure du {meta['date']} — build `{meta['label']}` — {meta['machine']['cpu']} "
             f"({meta['machine']['cores']} coeurs). Reponses verifiees entre backends.\n")
    L.append("| Programme | Backend | N | Temps médian (s) | Min–max (s) | RSS médian (Mo) | RSS de base (Mo) | Octets / element | Reponse |")
    L.append("|---|---|---:|---:|---:|---:|---:|---:|---|")
    for r in rows:
        for b in ("native", "mir"):
            e = r[b]
            bpe = f"{e['bytes_per_elem']:.1f}" if "bytes_per_elem" in e else "-"
            ok = ""
            if "expected" in e:
                ok = " (ok)" if e["answer"] == e["expected"] else f" (ATTENDU {e['expected']})"
            L.append(f"| {r['name']} | {'natif QBE' if b == 'native' else 'MIR interp.'} | {e['n']:,} | "
                     f"{e['sec']:.3f} | {e['min_sec']:.3f}–{e['max_sec']:.3f} | "
                     f"{fmt_mb(e['rss_kb'])} | {fmt_mb(e['base_rss_kb'])} | {bpe} | "
                     f"{e['answer']}{ok} |")
    L.append("")
    L.append("Mots alloues (cost-run, modele de cout A) :\n")
    L.append("| Programme | N | A (mots de 8 octets) | Mots / element | Profondeur de pile D (interp. MIR) |")
    L.append("|---|---:|---:|---:|---:|")
    for r in rows:
        if r.get("cost_A_words") is None:
            continue
        el = None
        for c in CASES:
            if c["name"] == r["name"] and c["elems"]:
                el = c["elems"](r["cost_N"])
        per = f"{r['cost_A_words'] / el:.2f}" if el and r["cost_A_words"] else "-"
        L.append(f"| {r['name']} | {r['cost_N']} | {r['cost_A_words']} | {per} | {r.get('cost_D')} |")
    L.append("")
    L.append("`string_length` sur une chaine de 1 048 576 octets (sans en-tete de longueur) :\n")
    L.append("| Backend | Appels | Duree a vide (s) | Duree avec appels (s) | µs / appel |")
    L.append("|---|---:|---:|---:|---:|")
    for b in ("native", "mir"):
        e = srow[b]
        L.append(f"| {'natif QBE' if b == 'native' else 'MIR interp.'} | {e['m']} | {e['sec0']:.3f} | "
                 f"{e['secm']:.3f} | {e['us_per_call']:.1f} |")
    return "\n".join(L) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--heaven", default=os.path.join(REPO, "zig-out", "bin", "heaven"))
    ap.add_argument("--label", default="Debug")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--out", default=HERE)
    a = ap.parse_args()
    heaven = os.path.abspath(a.heaven)
    ensure_rssrun()
    outdir = tempfile.mkdtemp(prefix="hvrep_")
    cases = [c for c in CASES if not a.only or c["name"] in a.only.split(",")]
    rows = []
    for c in cases:
        print(f"[bench] {c['name']} ...", file=sys.stderr, flush=True)
        rows.append(measure_case(heaven, c, outdir, a.runs))
    srow = None
    if not a.only or "string_len" in a.only.split(","):
        print("[bench] string_len ...", file=sys.stderr, flush=True)
        srow = measure_string(heaven, outdir, a.runs)
    meta = dict(date=time.strftime("%Y-%m-%d"), label=a.label, machine=machine(), runs=a.runs)
    json.dump(dict(meta=meta, rows=rows, string=srow), open(os.path.join(a.out, "results.json"), "w"),
              indent=2, ensure_ascii=False)
    if srow:
        md = to_markdown(meta, rows, srow)
        open(os.path.join(a.out, "results.md"), "w").write(md)
        print(md)


if __name__ == "__main__":
    main()
