#!/usr/bin/env bash
# Soundness : un programme que MIR/QBE ne sait pas compiler fidelement doit etre
# REJETE (compile-qbe echoue, aucun binaire), jamais compile avec une valeur
# inventee. Complement negatif de tests/diff/run.sh.
H=./zig-out/bin/heaven
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
check() {  # nom source
  printf '%s\n' "$2" > "$tmp/$1.hvn"
  rm -f "$tmp/$1.bin"
  "$H" compile-qbe "$tmp/$1.hvn" -o "$tmp/$1.bin" >/dev/null 2>&1
  if [ -x "$tmp/$1.bin" ]; then echo "FAIL $1 : binaire produit (valeur inventee ?)"; fail=$((fail+1)); else echo "OK   $1 rejete"; fi
  out=$("$H" run-mir "$tmp/$1.hvn" 2>/dev/null); rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$out" ]; then echo "OK   $1 mir rejete"; else echo "FAIL $1 : mir valeur='$out' exit=$rc"; fail=$((fail+1)); fi
}
# Aucun motif ne correspond : pas de clause generale. Le programme peut etre
# rejete OU compile (repli @abort), mais alors il doit MOURIR bruyamment (signal
# en natif, trap en WASM) sans rien imprimer : jamais une valeur inventee.
check_dies() {  # nom source
  printf '%s\n' "$2" > "$tmp/$1.hvn"
  rm -f "$tmp/$1.bin" "$tmp/$1.wat"
  if "$H" compile-qbe "$tmp/$1.hvn" -o "$tmp/$1.bin" >/dev/null 2>&1 && [ -x "$tmp/$1.bin" ]; then
    out=$("$tmp/$1.bin" 2>/dev/null); rc=$?
    if [ "$rc" -ge 128 ] && [ -z "$out" ]; then echo "OK   $1 qbe meurt (exit $rc, rien imprime)"; else echo "FAIL $1 : qbe valeur='$out' exit=$rc (attendu: mort bruyante sans sortie)"; fail=$((fail+1)); fi
  else echo "OK   $1 qbe rejete"; fi
  out=$("$H" run-mir "$tmp/$1.hvn" 2>/dev/null); rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$out" ]; then echo "OK   $1 mir echoue (exit $rc, rien imprime)"; else echo "FAIL $1 : mir valeur='$out' exit=$rc (attendu : echec sans sortie)"; fail=$((fail+1)); fi
  if "$H" compile-wasm "$tmp/$1.hvn" -o "$tmp/$1.wat" >/dev/null 2>&1 && [ -f "$tmp/$1.wat" ] && command -v wasmtime >/dev/null; then
    out=$(wasmtime --invoke main "$tmp/$1.wat" 2>/dev/null); rc=$?
    if [ "$rc" -ne 0 ] && [ -z "$out" ]; then echo "OK   $1 wasm trappe (exit $rc, rien imprime)"; else echo "FAIL $1 : wasm valeur='$out' exit=$rc (attendu: trap sans sortie)"; fail=$((fail+1)); fi
  fi
}
# Constructeurs de `data` differents a la meme position (TA et UA : tag 1, a champs) dans
# une meme fonction : l'AST les distingue par le nom, le MIR par le tag seul. La clause de
# l'un captait les valeurs de l'autre et rendait 20 au lieu de 30. Refus attendu.
check ctor_tag_collision $'data A = A0 | A1 x y\ndata B = B0 x y | B1 x y\nf (A1 a b) = 10\nf (B1 a b) = 20\n(+ (f (B1 1 2)) (f (A1 1 2)))'
# Egalite entre deux resultats de fonction qui renvoient un parametre non scalaire :
# `idf x = x` rend ce qu'on lui donne, donc `(idf s)` n'est pas un scalaire connu. Refus.
check eq_fn_returns_param $'idf x = x\ng s = (= (idf s) (idf s))\n(g "a")'
check_dies nocatch       $'g 0 = 1\ng 1 = 2\n(g 5)'
check_dies nocatch2      $'g 0 a = 1\ng 1 a = 2\n(g 5 0)'
check_dies guard_nocatch $'h n | n > 0 = 1\nh n | n < 0 = 2\n(h 0)'
# Motifs imbriques : profondeur 2 (32-nested-ctor) et 3 (37-nested-ctor3) sont
# compilees et testees dans tests/diff ; plus de fixture de rejet ici.
# A2a (closures statiques) : tout ce qui sort du perimetre doit etre REJETE, jamais une
# valeur inventee. Closure comme valeur, passee en argument, capturee, mauvaise arite.
# Une closure comme resultat FINAL n'est pas imprimable (adresse) : rejet explicite.
check closure_escape_value  $'let f = (lambda x (+ x 1)) in f'
# C1 : une closure passee en argument est desormais COMPILEE (tests/diff/55-closure-escape-arg).
check closure_captured      $'let f = (lambda x (+ x 1)) in let g = (lambda y (f y)) in (g 1)'
check closure_arity         $'let f = (lambda x (+ x 1)) in (f 1 2)'
# C1 : appel indirect d'une closure d'arite differente => mort bruyante (garde d'arite), jamais d'appel mal forme.
check_dies closure_indirect_arity $'apply_bad f x = (f x x)\ninc x = (+ x 1)\n(apply_bad inc 5)'
# C2 : thunk qui se force lui-meme (trou noir) => mort bruyante, jamais de boucle ni de valeur inventee.
check_dies thunk_blackhole $'hole u =\n  let cell = (raw_alloc 8) in\n  let t = (delay (force (peek_int64 cell 0))) in\n  let _ = (poke_int64 cell 0 t) in\n  (force t)\n(hole 0)'
# is_str : rejet explicite (test de pointeur unsound, cf. compile.zig).
check is_str_rejected       $'is_str 4096'

# Annotations de retour incoherentes : rejet semantique par tous les chemins.
check_return_type_error() {
  local src="tests/reject/return-type-inconsistent.hvn"
  local name="return_type_inconsistent"
  local out rc

  out=$("$H" run "$src" 2>&1); rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'InconsistentReturnType'; then
    echo "OK   $name ast rejete (InconsistentReturnType)"
  else
    echo "FAIL $name ast : exit=$rc output='$out'"
    fail=$((fail+1))
  fi

  rm -f "$tmp/$name.q"
  "$H" compile-qbe "$src" -o "$tmp/$name.q" >/dev/null 2>&1
  rc=$?
  if [ "$rc" -ne 0 ] && [ ! -x "$tmp/$name.q" ]; then
    echo "OK   $name qbe rejete"
  else
    echo "FAIL $name qbe : exit=$rc"
    fail=$((fail+1))
  fi

  out=$("$H" run-mir "$src" 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "OK   $name mir rejete"
  else
    echo "FAIL $name mir : exit=$rc output='$out'"
    fail=$((fail+1))
  fi

  rm -f "$tmp/$name.wat"
  "$H" compile-wasm "$src" -o "$tmp/$name.wat" >/dev/null 2>&1
  rc=$?
  if [ "$rc" -ne 0 ] && [ ! -f "$tmp/$name.wat" ]; then
    echo "OK   $name wasm rejete"
  else
    echo "FAIL $name wasm : exit=$rc"
    fail=$((fail+1))
  fi
}

check_return_type_error

echo "reject: $fail echec(s)"; exit $fail
