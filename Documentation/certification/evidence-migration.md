# Reports written before the evidence envelope

Every report `apex audit`, `apex design audit`, `apex benchmark gate`,
`apex experience accessibility` and `apex ecosystem validate` writes now
carries an evidence envelope: what the evidence is about, and the trust its
producer claims. Reports written by an earlier APEX do not.

**They still work.** Nothing refuses to read one, and nothing deletes one. What
changes is what a gate can establish from one.

## What a legacy report establishes

```
$ apex evidence inspect old-audit.json
Verdict:   legacy
Trust:     producer_asserted (established here)
Identity
  n/a  project
      the evidence names no project, so it cannot be shown to be about this one
  ...
```

Every identity field is `indeterminate` or `not_applicable`. The trust is
`producer_asserted`: every number in the report is the producer's claim and
nothing in it was checked.

The payload digest is the exception. It is computed from the bytes on disk
against the digest the candidate declared, so an old report can be known to be
**unmodified** while nothing is known about what produced it.

## What that means at a gate

A mandatory requirement has a trust floor of `imported` unless its policy says
otherwise, and `producer_asserted` is below it. So:

```
INCOMPLETE   security_rules  (mandatory)
    the audit report carries 'producer_asserted' trust and this requirement
    needs at least 'imported'
```

`incomplete` rather than `failed`, because nothing is wrong with the report —
it was produced before the envelope existed. The remedy is to produce it again.

## The migration is to regenerate, and that is deliberate

```sh
apex audit . --format json --output audit.json
apex design audit . --format json --output design.json
apex benchmark gate . --format json --output performance.json
apex experience accessibility . --format json --output accessibility.json
apex ecosystem validate . --format json --output capability.json
```

Each run stamps an envelope describing the run that produced it.

**There is no `apex evidence migrate`, and there will not be one.** A command
that added identity fields to an existing report would have to get them from
the project it was pointed at, and a report would then always correspond to
whatever it was compared against — which is the substitution defect with a
sanctioning command in front of it. The fields describe a run; only running
produces them.

The same reasoning applies to the fields themselves. APEX never fills a missing
one in. An absent `sourceRevision` stays absent and reads as
`revision_unknown`, not as the revision of the tree reading the report.

## Lowering a floor, where regenerating is not possible

Evidence from a machine that no longer exists cannot be regenerated. A policy
can accept it explicitly:

```json
{
  "requirement": "native_integration_evidence",
  "mandatory": true,
  "minimumEvidenceTrust": "producer_asserted",
  "rationale": "The signing evidence came from the build machine retired in October. It cannot be reproduced, and the gate says so rather than pretending it corresponds."
}
```

That is a decision recorded in the policy, in the repository, with a reason —
visible in every report the gate writes. It is not a flag on the command line,
because a lowered floor that lives in a CI invocation is a lowered floor nobody
reads.

A waiver is the other route, and it means something different: a waiver is
applied *after* a requirement is judged and only to a result that did not pass,
so the record always carries what the outcome would have been. Lower the floor
when the evidence is genuinely weaker than the default; waive when the
requirement was not met.

## Reading a mixed set

During a migration some reports carry an envelope and some do not. Every
verdict names its own report's trust, so the two are never averaged:

```
  PASS         security_rules  (mandatory)
      4 required rule(s) ran and reported no findings (audit.json)
      evidence: imported
  INCOMPLETE   design_checks  (mandatory)
      the design report carries 'producer_asserted' trust ...
      evidence: imported
```

`apex evidence validate . --report <path>` answers the same question for one
report at a time and exits 1 when it does not correspond, which is the form a
pipeline wants while it is working through them.

## A newer envelope than this build understands

A report whose envelope declares a schema version above this build's is read as
far as it is understood, and the limitation says so:

> The evidence declares schema version 2 and this build understands 1. The
> fields above were read; any identity the newer schema adds was not, so a
> requirement it would have bound is unenforced here.

Reading it is better than refusing it, and claiming to have enforced a field
this build cannot see would be worse than either.
