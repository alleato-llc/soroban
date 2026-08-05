# Self-hosting Anzan — feasibility note (a subset proof, not a runtime)

> **Status: feasible as a proof-of-concept, NOT planned as a replacement.** This
> records what it would take to write Anzan's own interpreter (lexer → parser →
> evaluator) *in Anzan*. The short answer: a meta-circular evaluator for a
> **functional subset** is expressible — the string tooling its lexer needs
> (`slice`, `split`, `charCode`/`fromCharCode`) **has now landed** (Phase 1
> below); a self-hosted interpreter **replacing** the native Swift/Rust engines
> is neither viable nor wanted. This extends the position already recorded in
> [STDLIB.md](STDLIB.md) and made executable in
> [`spec/anzan/library.feature`](../spec/anzan/library.feature) — the team treats
> **self-hosting as PROOF, not runtime**.

## Verdict

Anzan is Turing-complete for a tree-walker. It has everything an evaluator
needs: first-class, recursive, and closure-capturing functions with **tail-call
optimization** (constant stack to 1,000,000 tail calls; non-tail recursion grows
onto fresh stack segments up to 10,000 frames — [ANZAN.md](ANZAN.md) §6, §13),
the lazy `if(cond, then, else)` special form, `map`/`filter`/`reduce`, and
immutable records + maps that can model both AST nodes and the environment.
**A meta-circular evaluator for a functional subset of Anzan is expressible.**

The single biggest free win is arithmetic. The meta-interpreter's numbers *are*
host arbitrary-precision decimals, so `+ − ×`, integer `^`, and `%` stay exact
with zero effort, `/` and `sqrt` inherit the 50-digit context, and
transcendentals inherit the double-bridge seam. That deletes the entire `Number`
layer (`rust/anzan/src/number/` ≈ 990 LOC, the Swift `Anzan/Number/` ≈ 1,200
LOC) from the porting job — you inherit exactness rather than reimplementing it.

## The constraints (the lexer wall is down; three you design around)

The first was the one hard blocker — **now resolved (Phase 1).** The other
three have clean techniques or are permanent architectural facts you accept
rather than fix — see each.

### 1. The lexer (string tooling) — resolved

**Landed (Phase 1).** This was the single hard wall, and it's down:
`slice(value, start, end = len(value))`, `split(text, separator)`, and the
`charCode(char)` / `fromCharCode(code)` code-point pair are now builtins
(`spec/anzan/structures.feature`; Swift + Rust + ts/wasm/site). In particular
`charCode` makes characters comparable, so a lexer classifies digits and letters
by range (`charCode(c) >= charCode("0")`) instead of literal equality tables —
the piece that turns tokenizing from punishing into ordinary recursive code.

For the record, the pre-Phase-1 surface was deliberately tiny: only `s[i]`
indexing, `len`, `concat` / `+`, `reverse`, and
`toBase`/`fromBase`/`toJson`/`fromJson` — no substring/split and no
character ↔ code-point conversion — and because strings are **not orderable**
([ANZAN.md](ANZAN.md) §2) you couldn't even write `"0" <= c <= "9"`. That is the
constraint Phase 1 removed; `slice` also errors loudly on out-of-range indices,
mirroring `[i]`, so it matches the language's checked nature.

### 2. No error recovery — solved by technique, not by an engine change

Anzan errors are typed and **halting**: a script aborts at its first error
([ANZAN.md](ANZAN.md) §1, §14) and there is no `try` / `catch` / `iferror`
anywhere in the language. This is *not* a hard blocker — it's an ergonomics
item with a clean, standard workaround. Two ways to build the interpreter:

**(a) Errors-as-values — the real answer, no engine change.** The interpreter
never lets a *real* error happen. It defines its own error type and returns it
like any other value, guarding every primitive defensively (check the divisor
before dividing, check bounds before `s[i]`):

```anzan
data Err { message: String, column: Number }
evalDiv(a, b) = if(b == 0, Err(message: "div by zero", column: 0), a / b)
```

Every eval step returns *either* a normal value *or* an `Err`, and callers
check — the Result-monad style used by Haskell/Rust interpreters, and arguably
the *right* choice: you want to define your target language's error semantics
yourself, not inherit the host's. The one cost is discipline — a single
unguarded `1/0` or out-of-bounds index anywhere in the interpreter aborts the
whole host evaluation, taking the interpreted program down with it.

**(b) Add a native `iferror(expr, fallback)` form — optional sugar.** A genuine
language feature (spreadsheet users know `IFERROR`) that would let the
interpreter catch a real error instead of guarding every operation, shrinking
the interpreter code. But it partially re-introduces the control flow the
language deliberately omits, so it's a bigger design call than it looks — and
strictly optional. **No native error support is required for self-hosting.**

### 3. No I/O — a permanent architectural fact you design around

Anzan refuses I/O outright ([ANZAN.md](ANZAN.md) §"Design intent", §"Influences";
the lone impurity is `today()`). Reading source text and displaying results is
the **host's** job, not the language's — which is *why* spreadsheet cells recalc
deterministically. The interpreter can only be a pure
`run(source: String) -> Value`; it cannot read a source file or `print`.

**"Self-hosted" can therefore only mean the pipeline is in Anzan — a tiny native
host shim to feed source in and render the result out stays mandatory.** The
shim already exists (`rust/cli/src/main.rs`'s stdin loop over
`Calculator::evaluate` in `rust/anzan/src/calculator.rs`); self-hosting changes
only *what it calls*, not the shim itself:

```
today:        stdin line  →  Calculator::evaluate(line)      →  print result
self-hosted:  whole source →  Calculator::evaluate("run(\"…source…\")") → print
                              (run() is the Anzan-written interpreter,
                               executed as an ordinary Anzan program)
```

Note the bootstrap irony: **to run the self-hosted interpreter you still need
the native engine underneath it** — `run()` is just Anzan source, so *something*
must evaluate it, and that something is the native Rust/Swift engine, which also
does the arithmetic and the I/O. This is normal bootstrapping (gcc-compiling-gcc
still needs an OS and a prior binary); Anzan's substrate is the native engine.
Removing that substrate entirely means compiling Anzan to machine code — a real
compiler backend, a completely different and much larger project.

Adding I/O builtins (`readFile`, `print`, `readLine`) *would* let Anzan stand
alone without a shim — but it breaks the purity that makes recalc reproducible
and forks the language away from being a calculator. Recommendation: don't;
accept the shim.

### 4. No local bindings / mutation, plus a depth cap

Two separate facts, both manageable.

**No local bindings.** There is no `let x = … in …` inside an expression; names
come only from function/lambda parameters, reduction indices, or top-level
globals. So intermediate values are threaded as arguments or bound with the
lambda trick `(x -> body)(value)` — doable, just wordy. More consequentially,
the interpreted program's environment **can't be a mutable dictionary**; it's an
immutable map you rebuild and pass down. "Add `x = 5` to scope" is
`newEnv = concat(env, {"x": 5})` threaded forward — never a mutation. Standard
functional-interpreter style, correct but allocation-heavy (see Performance).

**The 10,000-frame depth cap** ([ANZAN.md](ANZAN.md) §13, `MAX_CALL_DEPTH` in
`rust/anzan/src/eval/evaluator/recursion.rs`). A recursive-descent parser
recurses once per level of nesting *in the input*, so pathologically nested
input (`((((…))))` 10,000 deep) exhausts the budget. Mostly theoretical — but
there's an **interpreter tax**: the Anzan-written interpreter runs *on top of*
the native evaluator, so each interpreted call costs several native frames, and
the effective input-nesting limit is meaningfully *lower* than 10,000. The
native engine sidesteps this by growing its stack onto fresh segments; the
self-hosted one inherits the cap.

## What unlocked it: three string builtins (landed)

Three composable builtins in the **Data & Text** category, landed spec-first
per the feature-parity workflow (spec scenario → Swift → Rust → docs), with
verified Swift/Rust parity and byte-identical differential CLI output:

| Builtin | Purpose |
|---|---|
| `slice(value, start, end = len(value))` | dual array/string, 0-based, end-exclusive; out-of-range is a loud error |
| `split(text, separator) -> array` | the single biggest lexer ergonomics win (empty separator errors) |
| `charCode(char)` / `fromCharCode(code)` | char ↔ Unicode code point, restoring ordered class tests (`isDigit`, `isAlpha`) instead of equality tables |

These pass the language's own admission gate ([ANZAN.md](ANZAN.md) §"Design
rules: language vs. library"): they need engine internals (UTF-8 / grapheme
handling), they are arrival vocabulary users type from muscle memory, and they
compose with existing value types. With them, the lexer goes from "brutal" to
ordinary recursive code. (`substring`/`mid`/`left`/`right` were deliberately
*not* added — they're one-line user-space compositions over `slice`, so they
stay out of the registry per the design rules.)

## A roadmap to a proof-of-concept

Not a commitment — the shape a build would take:

1. **Enablers** — add the string builtins (spec + Swift + Rust + docs).
   ✅ **Done** — `slice`, `split`, `charCode`/`fromCharCode`, plus `chars`
   (Phase 1.5: explode a string to an O(1)-indexable array — the scanner's
   backbone) and the short-circuit `&&`/`||` operators (guard ergonomics).
2. **Values & AST as data** — `data` types (or plain maps) for tokens, AST
   nodes, and runtime values; errors-as-values (the real `Result`/`Err`).
   ✅ **Done for the lexer** — `data Token { kind, text, pos }`, `Result` errors.
3. **Lexer in Anzan** — `lex(source) -> [Token]`.
   ✅ **Done** — [`selfhost/lexer.anzan`](../selfhost/lexer.anzan): a
   tail-recursive index-thread scanner over `chars(source)` for the arithmetic
   subset, returning `Ok([Token])` / `Err(msg)`. Runs identically on both engines.
4. **Parser in Anzan** — recursive descent producing the AST records; begin with
   the arithmetic + call + `if` + lambda subset. ← next
5. **Evaluator in Anzan** — `eval(ast, env) -> Value`, threading an immutable
   environment map, inheriting host arithmetic.
6. **Differential verification** — over a corpus of expressions, assert
   `metaEval(src) == <native result>`, using the shared-spec harness as the
   oracle. This mirrors the "derived builtins equal their definitions" proof in
   [`spec/anzan/library.feature`](../spec/anzan/library.feature).

Scope of the PoC is a **functional subset**: no cell references, no host
reflection, and initially no fixed-width / `Decimal` / `Money` types — all
additive later.

## Performance

A self-hosted interpreter is **substantially slower** — but the magnitude only
matters in one place, and it's not the place anyone would use it.

**Why: double interpretation.** The native engine is already a *tree-walker*
(no bytecode — it walks a native `Expression` enum with native `match`
dispatch). Self-hosting adds a second walk: the native engine walks the
Anzan-interpreter's AST, which in turn walks the user program's AST. Every user
operation now costs a whole sub-tree of native operations — the fundamental
~10–100× tax of interpreting an interpreter, per layer.

**What compounds it in Anzan specifically** — choices that are fine natively but
degrade under self-hosting:

- **Environment lookups go O(1) → O(n).** The native environment is a `HashMap`
  (`rust/anzan/src/eval/environment.rs`). An Anzan map is a `Vec<MapEntry>`
  looked up by linear `.find()` (`rust/anzan/src/eval/value.rs`) — so a variable
  reference scans the whole scope, and it slows as more names are defined.
- **Immutable environment = constant reallocation.** "Bind `x`" is
  `concat(env, {…})` (rebuild-and-copy) versus a native in-place insert.
- **AST-as-maps: field access is also a linear scan.** Reading `node.type` /
  `node.left` is the same O(n) `.find()`, versus a near-free native enum match.
- **Call-depth multiplier** — each interpreted call is several native frames.
- **String lexing is the worst offender** — char-by-char with `s[i]` allocating
  fresh one-char strings and `concat` building tokens is naively O(n²) without
  care, and has no fast builtin to lean on.

**What is *not* slower: the arithmetic itself.** Because the meta-interpreter's
numbers *are* native `BigDecimal`s, a multiply costs the same as native — you
pay only for the *dispatch* to it, not the math. It's the plumbing around each
operation that's slow, not the operation.

Realistic magnitude: **1–3 orders of magnitude** (≈10×–1000×) per interpreted
operation, weighted by how much the program leans on lookups and string work.

**Where it matters — and where it doesn't** (the distinction the repo already
drew):

- **REPL / CLI / calculator log — negligible.** A single expression evaluates in
  microseconds natively; even 1000× slower stays sub-millisecond, imperceptible
  to someone typing a line.
- **Spreadsheet recalc — fatal.** Recalc re-walks stored ASTs for potentially
  thousands of cells on every edit, on the interaction hot path. The multiplier
  makes the grid unusable — verbatim the reason in
  [`spec/anzan/library.feature`](../spec/anzan/library.feature): *"an AST walk
  per `avg()` call would tax every recalc."*

Since a self-hosted Anzan is a **proof / teaching artifact**, performance is
irrelevant to its purpose: you'd run it in the REPL to *demonstrate* Anzan
describing itself, never wire it into recalc. The only escape from the penalty
is to stop interpreting and **compile** (a self-hosted Anzan *compiler* emitting
bytecode or native code) — a much larger project that still needs a native
runtime for I/O.

## Why full self-hosting is refused

Replacing the native engines with a self-hosted one contradicts Anzan's stated
identity ("small, no I/O, no loops"), an AST-walk-inside-an-AST-walk is
unacceptable for the spreadsheet recalc engine, user functions can't be
variadic, and the interpreter would still need a native host for I/O regardless.
The value of self-hosting here is **as an executable proof and teaching
artifact** — exactly the framing already in
[`spec/anzan/library.feature`](../spec/anzan/library.feature) ("Self-hosting as
PROOF, not runtime … True self-hosting was considered and refused: user
functions can't be variadic, and an AST walk per `avg()` call would tax every
recalc") and in [STDLIB.md](STDLIB.md).
