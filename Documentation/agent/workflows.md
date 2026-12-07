# Workflows

Ten sequences that have been run against this repository or its fixtures. Each
one names the commands, what the evidence establishes, and what it does not.

Nothing here is automated: there is no workflow runner, no DAG and no state
machine. A workflow is a list of commands in an order that produces evidence
rather than an impression, and the reason it is a document rather than a
feature is that a runner would have to decide what to do when a step fails,
which is the owner's decision.

---

## 1. Onboard to an unfamiliar project

```sh
apex doctor
apex inspect .
apex context . --focus inventory
apex rules list
```

**Establishes:** the components and their ecosystems, which checks this machine
can run at all, and which rules would apply if an audit ran.

**Does not establish:** anything about quality. Nothing was built, run or
judged.

---

## 2. Review a change before committing it

```sh
apex audit . --format json > /tmp/before.json
# the change
apex audit . --format json > /tmp/after.json
apex diff . --baseline /tmp/before.json --current /tmp/after.json
```

**Establishes:** which findings appeared, which went away, and which checks
stopped running.

**Does not establish:** that the change works. A finding count is not a test.

---

## 3. Verify, with the evidence stored

```sh
apex verify . --checks all --allow-manifest --allow-build --allow-test
apex report . --format markdown --output report.md
apex context .            # read verificationFreshness
```

**Establishes:** a run record at this revision, with each check's outcome and
the executed test count.

**Does not establish:** anything about a check that reported `not_executed`.
Seven outcomes exist so that one cannot be rounded up.

---

## 4. Resume a session after the context was cleared

```sh
apex checkpoint inspect .
apex context . --max-bytes 20000
```

**Establishes:** what the previous session was for, what it finished, what is
still failing, and whether the evidence behind that is still current.

**Does not establish:** permission to continue. A recommended next action is a
recommendation.

---

## 5. Hand a project to another engineer

```sh
apex checkpoint create . \
  --objective "ship the offline queue" \
  --completed "schema,writer,retry" \
  --decision "no background sync before the release" \
  --next "measure the flush on a device the owner controls" \
  --uncommitted 4
apex context . --format json --output .apex/agent/context.json
```

**Establishes:** a handoff at a named revision, with the count of uncommitted
paths and no claim about who changed them.

**Does not establish:** that the uncommitted work is the agent's.

---

## 6. Adopt Sentinel on a project with existing findings

```sh
apex audit . --verbose
apex baseline create . --note "accepted when the policy was adopted"
apex audit .
```

**Establishes:** the findings the project has today, accepted explicitly, so
the next new one is visible.

**Does not establish:** that the accepted findings are acceptable. A baseline
records a decision; it does not make one.

---

## 7. Set a performance budget from measurement

```sh
apex benchmark list .
apex benchmark run . --benchmark <id>
apex benchmark run . --benchmark <id>          # a second run, same conditions
apex benchmark compare .
```

**Establishes:** two host-process measurements of a declared workload, and the
difference between them.

**Does not establish:** a device, app, frame, battery or thermal figure
([ADR 0015](../decisions/0015-host-process-measurement-boundary.md)). Two runs
on a loaded machine differ by more than most changes do: see
[measurements.md](../performance/measurements.md) for how much of one
−45.9% was the afternoon rather than the change.

---

## 8. Judge a design system against its own tokens

```sh
apex design inspect .
apex design audit .
apex design contrast --foreground "#767C87" --background "#FFFFFF"
apex design export . --target swift --preview
```

**Establishes:** arithmetic over declarations: contrast ratios, grid
conformance, token resolution, contract completeness.

**Does not establish:** how anything looks. APEX renders nothing — no screen,
no image, no simulator, no assistive technology. The human half is thirteen
questions in
[visual-review.md](../design/visual-review.md), with a verdict each and no
number.

---

## 9. Inventory native capabilities before a privacy review

```sh
apex ecosystem inspect .
apex ecosystem validate .
apex intelligence validate .
apex experience validate . --metrics
```

**Establishes:** which capabilities are declared, at which of the ten evidence
levels, and whether the declared authorization invariants hold in the traces
provided.

**Does not establish:** what the operating system actually granted, or that
nothing was transmitted. A trace reporting local inference is the
application's account of itself.

---

## 10. Gate a release

```sh
apex certify plan .
apex certify import . --file results/junit.xml --save
apex certify gate . --stage internal_testing --audit-report audit.json
apex certify gate . --stage production
```

**Establishes:** whether the evidence satisfies the requirements the project
declared for one stage.

**Does not establish:** store approval. No store API is called. On this host a
`production` gate cannot pass: `physical_device_testing` reports `failed`
(every recorded destination is a simulator or the host) and
`signature_verified` reports `incomplete` (the candidate carries no signature
evidence), and a mandatory requirement that does not pass fails the gate. Read
the outcome rather than assuming `unsupported`: five of the seven outcomes are
not a pass and they do not mean the same thing.

---

## 11. Check that a report is evidence about this release

```sh
apex evidence inspect audit.json
apex evidence validate . --report audit.json      # exits 1 if it does not correspond
apex certify gate . --stage internal_testing --audit-report audit.json
```

**Establishes:** which project, revision, inputs, configuration and policy the
report describes; whether its bytes match the digest the candidate declared;
and the trust a reader of a document on disk can reach for it.

**Does not establish:** authenticity. A matching digest is correspondence with
an expected digest — whoever declared it could have computed it over bytes they
also supplied. `integrity_checked` is the ceiling for anything read from a
path, and `authenticated` is declared and never produced because APEX holds no
keys.

A report written before the envelope existed reads as legacy:
`producer_asserted`, every identity indeterminate. The remedy is to produce it
again; APEX never fills the fields in from the project reading it.

---

## 12. Work a reliability incident

```sh
apex reliability inspect
apex reliability validate . --file incident/trace.json
apex verify . --checks swift.concurrency
```

**Establishes:** whether the attempts, deadlines and durable writes the
producer recorded are consistent with the contract the project declared; and
whether the sources in range compile with data-race checking under a recorded
language mode.

**Does not establish:** that no data was lost, that durability was verified, or
that the retry code implements the policy. `Evaluated: 0` means nothing was
asked, not that nothing is wrong, and an empty denominator is `unavailable`
rather than 100%.
[Documentation/reliability/incident-engineering.md](../reliability/incident-engineering.md)
is the longer version, with the sentences not to write in a review.

---

## Where the agent fits

An agent can read the evidence from every one of these through the MCP server,
and can run none of the commands that produce it. `apex verify`,
`apex benchmark run` and `apex certify gate` are the operator's, on the command
line ([ADR 0023](../decisions/0023-agent-authorization-boundary.md)).

That division is the whole design: the agent gets the evidence, the person
keeps the machine.
