# Short-circuit boolean evaluation — proposal (for review)

> **Status: proposal, undecided.** This records the design space for adding
> short-circuit ("lazy") boolean evaluation to Anzan — either as new `&&`/`||`
> operators, or by making `and`/`or` themselves short-circuit. It captures the
> tradeoffs so the decision can be made deliberately. Nothing is committed.

## Motivation

Writing the [self-hosted lexer](SELF-HOSTING.md) surfaced the friction directly.
A natural bounds-guard —

```
numberEnd(cs, i) = if(and(i < len(cs), isDigit(cs[i])), numberEnd(cs, i + 1), i)
```

— **crashes** with `index out of range`, because `and(...)` evaluates *both*
arguments, so `cs[i]` runs even when `i` is past the end. The fix is a nested
`if`:

```
numberEnd(cs, i) = if(i < len(cs), if(isDigit(cs[i]), numberEnd(cs, i + 1), i), i)
```

Guard patterns like this are everywhere in the parser/evaluator still to come, so
the ergonomics matter. The question: should Anzan grow a short-circuit
construct, and if so, in what form?

## How Anzan evaluates today

- **`and(a, b, …)` / `or(a, b, …)`** are ordinary, **variadic, first-class
  library functions** — and being functions, they are **strict**: every argument
  is fully evaluated before the function runs. `and(0, 1/0)` → **error** (the
  `1/0` is computed). Verified first-class: `reduce(and, [1,1,0], 1)` → `0`,
  `f = and; f(1,0)` → `0`.
- **`if(cond, then, else)`** is a **lazy special form** — only the taken branch
  is evaluated. `if(0, 1/0, 5)` → **`5`** (the `1/0` is never computed).
- **No `&&`/`||`.** `1 && 1` is a parse error. `&`/`|` exist only in **Programmer
  mode** as *bitwise* operators (`5 & 3` → `1`), a different thing entirely.
- **Truthiness is typed**: `0` is false, nonzero true; text in a boolean slot is
  an error, not a coercion (`if("a", …)` errors).

This mirrors **Excel exactly**: `AND`/`OR` are strict (`AND(FALSE, 1/0)` →
`#DIV/0!`), `IF` is lazy on its branches, and the short-circuit workaround in
both is "nest an IF". Anzan's spreadsheet lineage makes this deliberate fidelity,
not an oversight.

Two facts confirmed for this proposal: `and`/`or` are **not reserved** (`and = 5`
binds a variable today), and **no `spec/**` scenario pins their strictness** (so
nothing existing breaks).

## Two clarifications that frame the decision

**1. "Invalid" is a property of *evaluation*, not of code.** `1/0` is not a
syntax error; it is a *runtime* error that fires only when computed. Short-circuit
means not computing the guarded operand, so it never errors — exactly as
`if(0, 1/0, 5)` → `5` doesn't error on its dead branch. Short-circuit that *still*
errored on the guarded operand would protect nothing (the entire point of
`x != 0 && 100/x > 5` is to skip `100/x` when `x == 0`).

**2. The real gate is "does it have a meaningful *strict* reading?", not "lazy
vs. value".** An earlier framing here ("lazy ⟹ can't be a value") was too
absolute. The accurate rule:

- **`if` has no meaningful strict reading** — a strict `if` evaluates both
  branches, defeating its purpose (`fact` would infinite-loop). So it can only
  ever be a special form, and `reduce(if, …)` genuinely cannot work.
- **`and`/`or` *do* have a meaningful strict reading** — logical conjunction of
  two already-evaluated values, which is exactly what a higher-order use like
  `reduce(and, …)` wants. So they *can* be both: lazy when called directly, and a
  strict value when referenced bare.

This means **first-class-ness is preservable** under any option below — it is
*not* the deciding factor.

## Options

### Option A — add `&&` / `||` operators; leave `and`/`or` strict

New lazy short-circuit **operators**; `and`/`or` stay strict, variadic,
first-class functions. Distinct tools:

| Spelling | Job | Semantics |
|---|---|---|
| `&&` / `\|\|` | guards (`a && b`) | lazy, short-circuit, binary/chained |
| `and(…)` / `or(…)` | aggregates ("all/any of these values") | strict, variadic, first-class value |

- **Pros:** purely additive; `and`/`or` (and Excel parity, first-class-ness,
  every identifier) untouched; laziness lives in syntax that *looks* different
  because it *is* different; one-line mental model ("operators lazy, functions
  strict"), matching the existing `if`-vs-functions split.
- **Cons:** two new operator glyphs to spec across modes; `a && b ≠ and(a, b)`
  (lazy vs strict) — a mild surprise, though self-signaled by the different
  spelling.

### Option C+ — make `and`/`or` dual-natured; `&&`/`||` optional later

`and(a, b)` (directly called) becomes a **lazy special form** (variadic, left-to-
right short-circuit); **bare `and`** stays a **strict function value**. The strict
value form already exists (that's why `reduce(and, …)` works today), so this
*adds* the lazy call-form. `&&`/`||` become optional sugar for chained guards.

- **Pros:** short-circuit lives in `and`/`or` themselves; no new glyphs required;
  `and`/`or` keep first-class *and* variadic; mode-clean (they're names, not
  glyphs).
- **Cons (all C+-specific, beyond implementation):**
  1. **Breaks referential transparency.** `f = and; f(0,1/0)` is strict (errors)
     while `and(0,1/0)` short-circuits — aliasing silently drops the laziness, so
     `f = and` no longer means `f ≡ and`. Violates Anzan's "an alias follows the
     function" model.
  2. **`and`/`or` collapse into three meanings** — special form *and* function
     *and* (today) a legal variable name — muddying name resolution, and breaking
     the design docs' clean **"language XOR library" tier** (a construct is
     supposed to be one or the other, not a hybrid).
  3. **Forces reserving `and`/`or`** (they're free identifiers today) — a small
     capability removal.
  4. **Higher teaching cost** — "`and(…)` is lazy but the value is strict and
     aliasing drops it" vs. the one-line "operators lazy, functions strict".

### Also-rans (documented, not recommended)

- **Lisp-ify `and`/`or` as special-forms-only** (no value form): loses
  first-class-ness with no upside over C+ — strictly worse than C+.
- **Do nothing** (keep the nested-`if` idiom): zero cost, but the guard
  ergonomics stay poor for the self-hosting work and the `and(a<b, b<c)`
  comparison-chaining replacement stays clumsy.

## A cost shared by *both* A and C+ (inherent to short-circuit)

Short-circuit **suppresses later operands' errors of all kinds**, not just
division: `and(0, "text")` would go from a type error (strict) to `0` (the
`"text"` is never checked). This is intended short-circuit behavior and identical
under `&&` or C+, so it does not distinguish the options — but it *is* a behavior
change from today's strict `and`, and worth stating.

## Excel divergence (accepted)

Any short-circuit `and`/`or` (C+) diverges from Excel — `AND(FALSE, 1/0)` is
`#DIV/0!` in Excel but would be `0` in Anzan. The owner has accepted breaking
strict Excel *fidelity* while staying Excel-*inspired*. Note Option A avoids even
this, since `and`/`or` stay strict and Excel-faithful, and `&&`/`||` are simply
new (Excel has no equivalent).

## Semantics to lock (if we proceed — applies mainly to A's operators)

- **Operators, all modes** — `&&`/`||` are distinct tokens from Programmer's
  bitwise `&`/`|`.
- **Precedence:** `||` loosest, then `&&`, both **below comparison** (so
  `a < b && c < d` groups as `(a<b) && (c<d)`). This also gives a clean
  replacement for rejected comparison chaining: `a < b && b < c`.
- **Result `1`/`0`, numeric operands only** — matches `and()` and Anzan's typed
  truthiness (`"x" && 1` errors like `if("x", …)`), short-circuiting so
  `0 && x` never evaluates `x`.
- `and()`/`or()` functions **stay** (strict, variadic, first-class); `&&`/`||`
  are the binary short-circuit complement.

## Recommendation

Lean **Option A**. Now that first-class-ness is preserved either way, the honest
fork is:

> **A** trades two operator glyphs for keeping `and`/`or` simple, clean, and
> Excel-faithful. **C+** trades name-weirdness (referential seam, three meanings,
> reserving the names, a harder mental model) for avoiding new glyphs.

Anzan already leans on "distinct syntax = distinct semantics" (`if` vs.
functions) and prizes the clean language/library tier split — both of which point
to A. But this is a **taste call, not a correctness one**; C+ is coherent and
gives short-circuiting without new syntax. **Decision pending owner review.**

## Implementation sketch (Option A, via the feature-parity workflow)

Spec → Swift → Rust mirror → differential → docs, both engines:

- **Lexer:** tokenize `&&` and `||` (distinct from `&`/`|`), in all modes.
- **Parser:** two new precedence bands below comparison; lazy AST nodes
  (`LogicalAnd`/`LogicalOr`, like `Conditional`).
- **Evaluator:** short-circuit — evaluate the left, require a number; on `&&`
  return `0` if it's zero without touching the right, else evaluate the right and
  return `1`/`0`; `||` symmetric.
- **Docs:** `docs/ANZAN.md` operators table + a note that `&&`/`||` are the lazy
  complement to strict `and`/`or`; `docs/MODES.md` if Programmer-mode glyphs
  interact.
- **Spec:** scenarios for short-circuit (`0 && 1/0` → `0`), the typed-truthiness
  errors, precedence vs. comparison, and parity with `and`/`or` on
  already-evaluated operands.

(Option C+ instead: add a lazy special-form parse for `and(…)`/`or(…)` in
`Parser+Primary`, keep the strict registry builtin for the bare-value case,
reserve `and`/`or`, and reconcile the `man`/docs entry — plus resolve the
variable/function/special-form name collision.)
