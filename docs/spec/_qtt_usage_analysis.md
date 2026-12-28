# QTT usage analysis contract

Status: implementation foundation, not a complete QTT checker.
Updated: 2026-12-28.

## Purpose

\`analyzeSymbolUsage\` computes a path-sensitive interval for the syntactic
uses of one lexical symbol:

- \`min\`: the least number of uses over the modeled execution paths;
- \`max\`: the greatest number of uses over the modeled execution paths.

Sequential evaluation adds intervals. The primitive three-argument \`if\`
combines its two branches as alternatives and then adds the condition's uses.
This avoids the unsound shortcut of summing mutually exclusive branch bodies.

\`validateSymbolQuantity\` currently checks only the quantities whose
usage rules are explicit in this implementation:

- \`zero\`: no use on any modeled path;
- \`one\`: exactly one use on every modeled path;
- \`omega\`: no upper-bound restriction.

The tags \`linear\` and \`erased\` remain distinct. The analyzer returns
\`UnsupportedQuantitySemantics\` for them instead of equating them with
\`one\` or \`zero\`.

## Soundness boundary

The analyzer is deliberately conservative:

- unsupported expression tags return \`UnsupportedUsageForm\`;
- malformed binders/conditionals are rejected;
- a nested closure that captures the tracked symbol returns
  \`UnsupportedClosureCapture\`, because its invocation count is not
  determined by the enclosing syntax;
- a recursive binding that captures the tracked symbol returns
  \`UnsupportedRecursiveCapture\`;
- arithmetic overflow is rejected.

A rejection means the analyzer cannot establish a safe usage interval. It is
not evidence that the program is invalid. No unsupported form is silently
treated as zero uses.

## Not yet integrated

This is an analysis primitive and regression-tested foundation. It is not yet
called by \`TypeChecker.checkLambda\`, function declaration checking, Core
validation, or an independent trusted kernel. Therefore it does not yet enforce
QTT globally and does not establish a QTT metatheorem.

The next integration work must:
1. define exact binder semantics for \`Pi\`, \`Sigma\`, \`QPi\`, \`let\`, \`letrec\`,
   pattern clauses and recursive functions;
2. model all control-flow alternatives, including pattern matching and guards;
3. account for closure capture and invocation multiplicity;
4. define distinct rules for \`linear\` and \`erased\`;
5. integrate the analysis into typing judgments and have the independent kernel
   check the resulting usage evidence.

Until those steps are complete, this module must not be described as a complete
linear/quantitative type checker.
