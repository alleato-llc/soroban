Feature: Short-circuit logical operators — && and ||
  As someone writing guards
  I want && and || to skip the right side when the left already decides
  So that `x != 0 && 100/x > 5` is safe and reads naturally

  # NB: || cases are written as standalone scenarios, not table rows — a bare |
  # is the Gherkin column separator, so it can't appear inside a cell.

  # && basics, short-circuit, and precedence — return 1/0, matching and()/or().
  Scenario Outline: && evaluates, short-circuits, and nests
    When I calculate "<expression>"
    Then the result is "<result>"

    Examples:
      | expression         | result |
      | 1 && 1             | 1      |
      | 1 && 0             | 0      |
      | 0 && 1             | 0      |
      | 5 && 3             | 1      |
      | 1 && 1 && 1        | 1      |
      | 1 && 1 && 0        | 0      |
      | 0 && 1 / 0         | 0      |
      | 0 && "x"           | 0      |
      | 1 < 2 && 3 < 4     | 1      |
      | 1 < 2 && 3 > 4     | 0      |
      | 1 < 2 && 2 < 3     | 1      |
      | 2 < 1 && 1 / 0 > 0 | 0      |

  Scenario Outline: when the right side of && IS reached, its errors propagate
    When I calculate "<expression>"
    Then the calculation fails mentioning "<message>"

    Examples:
      | expression | message           |
      | 1 && 1 / 0 | division by zero  |
      | "x" && 1   | expected a number |
      | 1 && "x"   | expected a number |

  # || — basics and short-circuit (standalone; || can't sit in a table cell).
  Scenario: or is true when either side is
    When I calculate "0 || 0"
    Then the result is "0"
    When I calculate "1 || 0"
    Then the result is "1"
    When I calculate "0 || 5"
    Then the result is "1"
    When I calculate "0 || 0 || 7"
    Then the result is "1"

  Scenario: or short-circuits — a true left skips the right
    When I calculate "1 || 1 / 0"
    Then the result is "1"

  Scenario: but a reached || right side still errors
    When I calculate "0 || 1 / 0"
    Then the calculation fails mentioning "division by zero"

  # Precedence: && binds tighter than ||.
  Scenario: && binds tighter than ||
    When I calculate "1 || 0 && 0"
    Then the result is "1"
    When I calculate "0 && 1 || 1"
    Then the result is "1"

  # && / || are logical in every mode (unlike & / | which are Programmer bitwise).
  Scenario: && works in programmer mode alongside bitwise &
    Given the calculator is in programmer mode
    When I calculate "5 & 3 && 1"
    Then the result is "1"
