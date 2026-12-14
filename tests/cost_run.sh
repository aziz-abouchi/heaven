#!/usr/bin/env bash
# cost-run (R0, docs/spec/_resources_analysis.md) : les compteurs doivent etre EXACTS
# sur des programmes dont le cout se calcule a la main.
#   count n   : 11 instructions MIR par iteration recursive, 6 pour le cas de base,
#               4 pour la racine  =>  T = 11n + 10, n+1 appels
#   fib 10    : 2*F(11)-1 = 177 appels
#   cons x2   : 2 alloc de 16 octets = 4 mots
set -u
BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
field() { grep -E "$2" "$1" | head -1; }
check() { # nom attendu obtenu
  if [ "$2" != "$3" ]; then echo "FAIL $1: attendu '$2', obtenu '$3'"; fail=1; fi
}
run() { HEAVEN_NO_LEAK_CHECK=1 timeout 120 "$BIN" cost-run "$1" > "$T/out" 2>&1; }

printf 'fn count(n, acc) = (if (= n 0) acc (count (- n 1) (+ acc 1)))\n(count 100 0)\n' > "$T/a.hvn"
run "$T/a.hvn"
check "count100 valeur" "valeur : 100" "$(field "$T/out" '^valeur')"
check "count100 T" "T (instructions MIR executees) : 1110" "$(field "$T/out" '^T ')"
check "count100 A" "A (mots de 8 octets alloues, cumul) : 0" "$(field "$T/out" '^A ')"
check "count100 appels" "101" "$(awk '$1=="count"{print $2}' "$T/out")"

printf 'fn count(n, acc) = (if (= n 0) acc (count (- n 1) (+ acc 1)))\n(count 1000 0)\n' > "$T/b.hvn"
run "$T/b.hvn"
check "count1000 T (lineaire : 11n+10)" "T (instructions MIR executees) : 11010" "$(field "$T/out" '^T ')"

printf 'fn fib(n) = (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))\n(fib 10)\n' > "$T/c.hvn"
run "$T/c.hvn"
check "fib10 valeur" "valeur : 55" "$(field "$T/out" '^valeur')"
check "fib10 appels" "177" "$(awk '$1=="fib"{print $2}' "$T/out")"
check "fib10 D" "D (profondeur de pile max, racine comprise) : 11" "$(field "$T/out" '^D ')"

printf '(cons 1 (cons 2 nil))\n' > "$T/d.hvn"
run "$T/d.hvn"
check "cons A" "A (mots de 8 octets alloues, cumul) : 4" "$(field "$T/out" '^A ')"

[ $fail = 0 ] && echo "cost_run OK"; exit $fail
