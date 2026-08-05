# Error handling in Anzan — design (errors as values)

> **Status: landed** (both engines, `spec/anzan/errors.feature`). This is the
> design of record for the *recoverable* errors in Anzan — `try`, `iferror`,
> `ifpanic`, and a Rust-style `Result` (`Ok`/`Err`) — with a hard split between
> recoverable **domain errors** and unrecoverable **panics**. It draws directly
> on the sister language *astra* ("all errors are values"), adapted to Anzan's
> pure, expression-only model. Verified at parity: identical Swift/Rust gherkin
> counts and a byte-identical differential CLI compare.

## Why

Anzan errors today are **fatal and uncatchable** — a division by zero, an
out-of-range index, or a type error halts the whole evaluation, and there is no
`try`/`catch`/`iferror` anywhere in the language. That's fine for a calculator,
but it blocks two things:

1. **Self-hosting.** A meta-circular Anzan interpreter must model *its target's*
   errors as ordinary values it can inspect and recover from — see
   [SELF-HOSTING.md](SELF-HOSTING.md) §2. Without recovery it would have to guard
   every primitive defensively and could still be killed by one real error.
2. **Everyday robustness.** Spreadsheet users reach for `IFERROR` by reflex;
   Anzan has the spreadsheet DNA but not the function.

## Principles (borrowed from astra, fitted to Anzan)

astra's standing rule is *"No exceptions — all errors are values (`Result`,
`Option`)."* Recovery is an **expression** (a `match` or a combinator), never a
`catch` statement; propagation is an explicit `?`; and there's a **hard split**
between `Result`/`Option` (expected failure) and `panic()` (unrecoverable bug),
which live in separate channels that can't be mixed.

What transfers to Anzan: **errors-as-values**, **recovery-as-expression**, and
the **panic/error split**. What does *not*: astra's `?` operator and `unwrap`
rely on early `return` and `panic`, and Anzan has **no statements and no early
return** — so we borrow the philosophy, not those mechanics.

The one structural difference: astra operations *return* `Result`; Anzan
operations *raise*. Retrofitting every operator to return `Result` would break
the language and every stored workbook. So Anzan **reifies** a raise into a value
at the point of recovery (a lazy special form), instead of threading `Result`
through every operator.

## The model

### Two error tiers

Every runtime error is one of two tiers:

| Tier | Examples | Recoverable by |
|---|---|---|
| **Domain** | division by zero, index out of range, type mismatch, unknown name, missing map key | `try`, `iferror` |
| **Panic** | the 10,000-frame call-depth guard, the 1,000,000 tail-iteration guard, the 100,000-term reduction-span guard | `ifpanic` **only** |

A **normal `iferror` never swallows a panic** — you must reach for `ifpanic` on
purpose, at an explicit isolation boundary. This is astra's `Result`-vs-`panic`
separation, and it keeps the runaway-recursion guards from being defeated by an
ordinary error handler. (Lex/parse errors are a third, pre-evaluation kind — they
never occur *inside* a `try`, so they aren't in this table.)

### `Result` — `Ok` / `Err`

A new value type, rendered and constructed Rust-style (built-in constructors are
already positional in Anzan — `Money(10, "USD")` — so this needs no special
pleading):

```
Ok(4)                  # a success carrying any value
Err("division by zero")  # a failure carrying a message string
```

`Err` wraps a **message string** in v1. The *kind* (domain vs panic) is already
encoded by *which form caught it*, so it isn't duplicated on the value; carrying
a structured `{message, kind}` error is a later extension if inspection demands
it.

## The forms

All three are **lazy special forms** — like `if(cond, then, else)`, they receive
their guarded expression *unevaluated* and evaluate it themselves. This is
essential: a plain function would evaluate `1/0` *before* it ran, and the error
would escape before it could be caught.

- **`try(expr)`** → evaluates `expr`; returns `Ok(value)` on success, or
  `Err(message)` on a **domain** error. A panic propagates through untouched.
  Use it when you need to inspect *why* something failed.
  ```
  try(2 + 2)        # Ok(4)
  try(1 / 0)        # Err("division by zero")
  ```

- **`iferror(expr, fallback)`** → the Excel-style shortcut: `expr`'s value on
  success, else `fallback` (domain errors only). Pure sugar for
  `unwrapOr(try(expr), fallback)`.
  ```
  iferror(1 / 0, 0)          # 0
  iferror(A:1 / A:2, "n/a")  # "n/a" when A:2 is 0
  ```

- **`ifpanic(expr, fallback)`** → the deliberate isolation-boundary form: catches
  a **panic** (runaway guard) and returns `fallback`. Ordinary `iferror` cannot
  do this. This is precisely what a self-hosted interpreter would wrap around an
  untrusted program that might not terminate.

## Combinators (ordinary registry functions over a `Result`)

Because Anzan has no `match`, recovery uses predicates + the existing `if`:

| Function | Behavior |
|---|---|
| `isOk(r)` / `isError(r)` | 1/0 — branch with `if` |
| `unwrap(r)` | the `Ok` value, or **re-raises** the error if `Err` |
| `unwrapOr(r, default)` | the `Ok` value, or `default` if `Err` |
| `unwrapErr(r)` | the `Err` message, or re-raises if `Ok` |

```
r = try(risky())
if(isOk(r), unwrap(r), "failed: " + unwrapErr(r))
```

(`isError`, not `isErr`, to match the existing `entry.isError` spelling in the
History reflection API — even though the constructor stays the short `Err`, like
Rust.) `mapErr` and a structured error value are deferred until a use appears.

## Deliberately out of scope (and why)

- **Pattern matching / `match`** — a large language feature; combinators +
  `if` cover recovery. Revisit separately.
- **A `?` propagation operator** — needs early `return`, which Anzan doesn't
  have. `unwrap`/`unwrapOr` cover the need without new control flow.
- **Panic reification (`trypanic`)** — `ifpanic` recovers with a fallback; a
  `Result`-returning panic-catcher can come later if needed.
- **Adding I/O / statements / blocks** — Anzan stays expression-only; `try`
  guards one expression (a multi-line bracketed expression is fine), not a
  sequence of statements. This is the one place Anzan is strictly less flexible
  than astra's block-bodied `catchPanic`, and it's inherent to the model.

## Implementation plan (feature-parity: spec → Swift → Rust → verify → docs)

Swift is the reference; Rust mirrors file-for-file. Key sites (Swift; Rust twins
confirmed separately):

1. **Error tier** — add `case panic(message:)` to `EngineError`
   (`Eval/EngineError.swift`); reclassify the three sanity-limit raises from
   `domainError` to `panic`: the combined call-depth/tail-iteration guard
   (`Eval/Evaluator+Recursion.swift`) and the reduction-span guard
   (`Eval/Evaluator+Literals.swift`).
2. **`Result` value** — add a `Value` case; handle the compiler-forced switches
   (`kindName`, `description`/`displayDescription`, `subscriptValue`, `toJson`)
   **and** the silent ones the compiler won't catch: `==`, `Value.literal`
   (persistence round-trip), `asNumber`, the `apply` operator dispatch, and the
   unary-minus/percent tag arms (`Eval/Value.swift`, `Eval/Evaluator+Operators.swift`,
   `Eval/Evaluator.swift`).
3. **Special forms** — parse `try`/`iferror`/`ifpanic` in the identifier→special
   dispatch (`Parser/Parser+Primary.swift`, the `if` branch is the template);
   new `Expression` cases (`Parser/AST.swift`) with `sourceText` re-render
   (`Parser/Expression+Source.swift`); evaluate with `do { try evaluate(...) }
   catch` in the main switch (`Eval/Evaluator.swift`, beside `conditional`),
   catching by tier. Reserve `try`/`iferror`/`ifpanic` in `ReservedNames`
   (`Parser/Parser.swift`).
4. **Constructors + combinators** — `Ok`/`Err` and `isOk`/`isError`/`unwrap`/
   `unwrapOr`/`unwrapErr` as registered builtins (`Functions/DataFunctions.swift`).
5. **Docs** — `man` entries for the special forms (`Documentation.swift`
   `specialForms`); the `Ok`/`Err`/combinator builtins self-document; a §"Errors"
   note in `docs/ANZAN.md` (this *is* a language feature, unlike a plain library
   function).
6. **Spec** — new `spec/anzan/` scenarios (success, domain recovery, panic
   isolation, `try`/`iferror`/`ifpanic` laziness, `Ok`/`Err` rendering &
   round-trip).

## Verification

The full `verify` battery: Swift + Rust + ts gherkin with the scenario-count
check, the differential CLI byte-compare, clippy/fmt, wasm re-vendor, and the
site smoke. Extra care on the **persistence round-trip** (a stored `Ok(...)` /
`Err(...)` must re-parse to an equal value) and on confirming `iferror` does
**not** catch a panic while `ifpanic` does.
