#!/usr/bin/env bash
# Auto-hébergement : le parseur écrit en Heaven (lib/heaven_parse.hvn : parse,
# parse_file, expr_eq), compilé en natif (QBE) et en WASM, doit donner la même
# taille d'AST que l'interpréteur. Complète tests/selfhost_lexer.sh.
set -u
BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; n=0
cat > "$T/tail.hvn" <<'HVN'

expr_size (ELitI _) = 1
expr_size (ELitS _) = 1
expr_size (ESym _) = 1
expr_size (EApply f a) = (+ 1 (+ (expr_size f) (expr_size a)))
expr_size (EBind _ b) = (+ 1 (expr_size b))
expr_size (ELambda _ b) = (+ 1 (expr_size b))
expr_size (EImport _ _) = 1
expr_size (ETest _ b v) = (+ 1 (+ (expr_size b) (expr_size v)))
expr_size (EData _ cs) = (+ 1 (exprs_size cs))
exprs_size ENil = 0
exprs_size (ECons e r) = (+ (expr_size e) (exprs_size r))
pres_size (POk e _) = (expr_size e)
pres_size (PErr _) = (- 0 1)
exprs_size ENil = 0
exprs_size (ECons e r) = (+ (expr_size e) (exprs_size r))
file_result_size (FileOk es) = (exprs_size es)
file_result_size (FileErr _) = (- 0 1)
HVN
while IFS= read -r expr; do
  [ -z "$expr" ] && continue
  n=$((n+1))
  { cat lib/heaven_parse.hvn "$T/tail.hvn"; printf '\n%s\n' "$expr"; } > "$T/p$n.hvn"
  i=$(HEAVEN_NO_LEAK_CHECK=1 timeout 120 "$BIN" --eval-file "$T/p$n.hvn" 2>&1 | grep -vE 'MIR|clause|Memory' | tail -1)
  q="rejet"; w="rejet"
  if HEAVEN_NO_LEAK_CHECK=1 timeout 120 "$BIN" compile-qbe "$T/p$n.hvn" -o "$T/p$n.bin" >/dev/null 2>&1; then q=$(timeout 10 "$T/p$n.bin" 2>/dev/null | head -1); fi
  if HEAVEN_NO_LEAK_CHECK=1 timeout 120 "$BIN" compile-wasm "$T/p$n.hvn" -o "$T/p$n.wat" >/dev/null 2>&1; then w=$(timeout 10 wasmtime --invoke main "$T/p$n.wat" 2>/dev/null | head -1); fi
  if [ "$i" = "$q" ] && [ "$i" = "$w" ]; then echo "OK   $expr -> $i"; else echo "FAIL $expr interp=$i qbe=$q wasm=$w"; fail=1; fi
done <<'INPUTS'
(pres_size (parse "(+ 1 (* 22 3))"))
(pres_size (parse "(f x) (g y)"))
(pres_size (parse "((f a) (g b c) 42)"))
(exprs_size (parse_file (lex "f x = (+ x 1)")))
(exprs_size (parse_file (lex "data T = A | B x")))
(exprs_size (parse_file (lex "f (Cons a b) = a g y = (g y)")))
(exprs_size (parse_file (lex "test \"t\" : (+ 1 2) == 3 import \"m\" as M")))
(exprs_size (parse_file (lex "f x = if (< x 1) then 1 else 2")))
(file_result_size (parse_file_checked (lex "f x = (+ x 1)")))
(file_result_size (parse_file_checked (lex "f x = (+ x 1) )")))
(file_result_size (parse_file_checked_go (lex "x") ENil 5000))
(if (expr_eq (pok_expr (parse "(f x 1)")) (pok_expr (parse "(f x 1)"))) 1 0)
(if (expr_eq (pok_expr (parse "(f x 1)")) (pok_expr (parse "(f x 2)"))) 1 0)
INPUTS
[ $fail = 0 ] && echo "selfhost_parser OK ($n entrées, interp = QBE = wasmtime)"; exit $fail
