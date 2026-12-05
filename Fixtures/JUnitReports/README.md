# JUnitReports

Structured test-report fixtures for `kotlin.gradle.test`. Each one isolates a
way a report can mislead a reader:

| File | What it proves |
| --- | --- |
| `valid-suite.xml` | three executed cases are counted once each |
| `failing-suite.xml` | a failure and an error both count as failed |
| `zero-tests-suite.xml` | a suite that ran nothing is never a pass |
| `all-skipped-suite.xml` | skipped cases are not executed cases |
| `duplicate-aggregate.xml` | the same suite inside a `testsuites` roll-up is not counted twice |
| `malformed.xml` | a truncated report is rejected, not partially believed |
| `external-entity.xml` | an external entity is refused; no host file is read |
| `entity-expansion.xml` | declared entities are refused before they can expand |
| `not-a-test-report.xml` | an XML file that is not a test report is ignored |

Staleness has no fixture file: it is a property of the file's modification
time against the run's start, so the tests write a file and backdate it.
