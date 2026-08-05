Feature: Error handling — try, iferror, ifpanic, and the Result type
  As a user (and, one day, a self-hosted interpreter)
  I want to recover from errors as values
  So that a failure can be inspected or defaulted instead of halting

  # `try` reifies a raised DOMAIN error into a Result value — Ok on success,
  # Err(message) on failure — so errors become ordinary, inspectable values.
  Scenario Outline: try turns success and domain errors into a Result
    When I calculate "<expression>"
    Then the result is "<result>"

    Examples:
      | expression          | result                                                   |
      | try(2 + 2)          | Ok(4)                                                    |
      | try(1 / 0)          | Err("division by zero")                                  |
      | try("abc"[9])       | Err("index 9 is out of range (string has 3 characters)") |
      | try(fromJson("invalidJson")) | Err("fromJson: unexpected character 'i' at character 1") |
      | Ok(4)               | Ok(4)                                                    |
      | Err("nope")         | Err("nope")                                              |
      | try(2 + 2) == Ok(4) | 1                                                        |
      | Ok(4) == Ok(4)      | 1                                                        |
      | Ok(4) == Ok(5)      | 0                                                        |
      | Ok(4) == Err("x")   | 0                                                        |

  # Recovery without pattern matching: predicates + combinators + the if() form.
  Scenario Outline: Result combinators read and default a Result
    When I calculate "<expression>"
    Then the result is "<result>"

    Examples:
      | expression                | result             |
      | isOk(try(2 + 2))          | 1                  |
      | isError(try(1 / 0))       | 1                  |
      | isOk(try(1 / 0))          | 0                  |
      | isError(try(2 + 2))       | 0                  |
      | unwrap(try(2 + 2))        | 4                  |
      | unwrapOr(try(1 / 0), -1)  | -1                 |
      | unwrapOr(try(2 + 2), -1)  | 4                  |
      | unwrapErr(try(1 / 0))     | "division by zero" |
      | if(isOk(try(9)), unwrap(try(9)), 0) | 9        |

  # iferror is the Excel-style shortcut over try + unwrapOr — domain errors only.
  Scenario Outline: iferror recovers a domain error with a fallback
    When I calculate "<expression>"
    Then the result is "<result>"

    Examples:
      | expression          | result |
      | iferror(1 / 0, 0)   | 0      |
      | iferror(2 + 2, 0)   | 4      |
      | iferror("x"[9], -1) | -1     |

  # Laziness: like if(), the fallback is NOT evaluated when the guarded
  # expression succeeds (a plain function would evaluate both eagerly).
  Scenario: iferror does not evaluate its fallback on success
    When I calculate "iferror(42, 1 / 0)"
    Then the result is "42"

  # The panic/error split: sanity-limit guards (here the 100,000-term reduction
  # span) are PANICS — iferror and try must NOT swallow them; only ifpanic does.
  Scenario: iferror does not catch a panic (runaway guard)
    When I calculate "iferror(sigma_i=1^200000(i), -1)"
    Then the calculation fails mentioning "100,000 terms"

  Scenario: try does not catch a panic either
    When I calculate "try(sigma_i=1^200000(i))"
    Then the calculation fails mentioning "100,000 terms"

  Scenario: ifpanic catches a panic and returns its fallback
    When I calculate "ifpanic(sigma_i=1^200000(i), -1)"
    Then the result is "-1"

  # ...and ifpanic is the wrong tool for a domain error — it re-raises it.
  Scenario: ifpanic does not catch a domain error (wrong tier)
    When I calculate "ifpanic(1 / 0, -1)"
    Then the calculation fails mentioning "division by zero"

  Scenario Outline: Result mistakes explain themselves
    When I calculate "<expression>"
    Then the calculation fails mentioning "<message>"

    Examples:
      | expression         | message          |
      | unwrap(try(1 / 0)) | division by zero |
      | unwrap(5)          | Result           |
      | unwrapErr(Ok(4))   | Ok               |
