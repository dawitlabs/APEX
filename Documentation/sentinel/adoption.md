# Adopting a policy

A policy nobody can turn on is worth nothing, and a policy that hides what it
accepted is worse than none. This is how to introduce Sentinel into a project
that already has findings.

## 1. See what is there

```sh
apex audit --fail-on never
```

Nothing is gated, every finding is printed. Read `apex rules explain <id>` for
anything surprising: each rule states what its finding does not establish, and
some of what it reports will be correct for your project.

## 2. Declare only what you mean

Most rules are on by default. Three need configuration, and they report
`skipped` rather than passing until they get it, because a rule that was never
enabled has established nothing:

```jsonc
{
  "sentinel": {
    "architecture": {
      "layers": [
        { "name": "ui",      "paths": ["Sources/UI"],      "modules": ["UI"] },
        { "name": "domain",  "paths": ["Sources/Domain"],  "modules": ["Domain"] },
        { "name": "storage", "paths": ["Sources/Storage"], "modules": ["Storage"] }
      ],
      "forbidden": [
        { "from": "ui", "to": "storage", "reason": "the UI goes through the domain" }
      ],
      "detectCycles": true
    },
    "requiredVerificationChecks": ["swift.syntax", "swiftpm.test"],
    "ruleSettings": {
      "supply.gradle-wrapper-checksum": { "requireChecksum": true },
      "supply.missing-lockfile": { "requireLockfileFor": ["swift"] }
    }
  }
}
```

A source directory name is not a boundary. `arch.forbidden-import` will not
infer one from your tree: if you do not declare the layers and the forbidden
edges, it skips. That is deliberate, and it is why the rule's findings are
worth reading when they do appear.

The policy is validated before any rule runs. An unknown rule id, a rule both
enabled and disabled, a mandatory rule that is also disabled, a setting a rule
does not accept, a forbidden edge naming an undeclared layer, a suppression
with no reason: each is exit 2 with the offending value named. A typo never
silently narrows what runs.

`"enabledRules": []` is refused too. Present and empty means an allow-list
naming nothing, which would audit zero rules and print a clean report. Omit the
key to run everything.

## 3. Accept what you are not fixing today

```sh
apex baseline create --note "accepted when the policy was adopted, 2026-12-05"
git add .apex/sentinel-baseline.json
```

The baseline records `(rule id, fingerprint)` pairs. From then on, those
findings do not fail the gate, and **they are still in every report**, under
"Accepted and suppressed", with the reason and the fact that a baseline is
holding them. A structured report that omitted them could not be audited, and
the SARIF output carries them as `suppressions` of kind `external` rather than
dropping them.

Four things the baseline deliberately will not do:

- **It will not be written by `apex audit`.** Only `baseline create` writes it.
  An audit that added its own findings to the baseline would make the gate
  permanently green and would look exactly like a tool that works.
- **It will not be created from an incomplete audit.** If a rule was
  inconclusive, `baseline create` refuses, because the entries would freeze a
  scope nobody knows and everything the run missed would arrive later as new.
  `--force` overrides it and says so.
- **It will not silently accept a critical finding.** Criticals accepted into a
  baseline are listed back to you on creation.
- **It will not survive a change it does not cover.** A baseline from a
  different project, taken under a different policy, or recording a different
  version of a rule does not apply: every finding is reported as new and the
  incompatibility is named. `apex baseline inspect` tells you before CI does.

A finding in the baseline that is gone this run is `resolved` only if its rule
completed. If the rule skipped, it is `unverified`, and the report says so: a
finding that vanished because its rule stopped running is not a fix.

## 4. Suppress the individual exceptions

A baseline is for "not today". A suppression is for "this one is correct and
here is why".

```jsonc
{
  "sentinel": {
    "suppressions": [
      {
        "ruleID": "supply.insecure-repository",
        "path": "tools/localmirror",
        "reason": "an on-premise mirror reachable only inside the build network",
        "issueReference": "INFRA-421",
        "expiresOn": "2027-06-30",
        "approvedBy": "platform-team"
      }
    ]
  }
}
```

Every suppression needs a reason; the validator refuses one without. An expiry
is optional, but:

- an expired suppression stops suppressing, and becomes a finding of its own
  (`policy.expired-suppression`);
- an expiry that cannot be parsed is treated as **expired**, never as absent, so
  a typo in a date cannot become a permanent silencer;
- a suppression with no `path`, no `componentID` and no `fingerprint` is flagged
  as broad, because it silences a rule across the whole project;
- a **critical** finding is never suppressed by a path-scoped suppression. It
  requires the fingerprint, so accepting one is a decision about a single
  finding and not about a directory.

## 5. Gate it in CI

```sh
apex audit --fail-on high --format sarif --output apex.sarif
```

Exit 1 means a new finding at or above the threshold, or a mandatory rule that
did not complete. Exit 2 means the policy or the invocation is wrong, which is
a build error rather than a code finding. Exit 3 means APEX itself failed.

Name the rules you actually depend on:

```jsonc
{ "sentinel": { "mandatoryRules": ["arch.forbidden-import", "supply.credential-in-url"] } }
```

A mandatory rule must reach `passed` or `findings`. Every other outcome fails
the build, `not_applicable` included: declaring a rule mandatory asserts that
this project is one the rule applies to, so a rule that found nothing to
inspect has not met that assertion. Without this, the most dangerous regression
in any analysis tool — the rule that quietly stopped running, or whose sources
moved out from under it — looks identical to a clean project.

Mark a rule mandatory only where you mean that. `supply.gradle-wrapper-checksum`
is mandatory in a Gradle repository and nonsense in a Swift-only one, and the
gate will tell you so rather than passing.

Two more habits worth having:

- Commit the baseline, and review changes to it in code review. A diff that
  adds entries is somebody accepting findings.
- Run `apex audit --no-baseline` on a schedule, not on every push, so the full
  debt stays visible without blocking anyone.

## What a reduction in findings does not mean

Fewer findings than last week is not an improvement if a rule stopped
executing, files were excluded, an input became unreadable, the scope changed,
a rule was disabled, or a tool went missing. The report separates `resolved`
from `unverified` for exactly this reason, and `apex baseline inspect` names a
policy or rule-version change before it can be mistaken for progress.
