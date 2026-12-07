# Engineering modes

A mode is a discipline for the person and the agent: what to look at, in what
order, and what evidence to produce before moving on. **A mode is not a
security boundary.** The tools available do not change with the mode, nothing
enforces one, and an agent in "review" mode can do everything an agent in
"improve" mode can do. The value is in the sequence, not in a restriction.

Seven modes, each with the commands that produce its evidence and the sentence
that ends it.

## Discover

Understand the project before changing it.

```sh
apex inspect .
apex context . --focus inventory
apex rules list
apex doctor
```

Ends with: the components, their ecosystems, what this machine can verify, and
which rules would apply. No judgement yet.

## Review

Judge what is there, against rules rather than taste.

```sh
apex audit . --verbose
apex context . --focus findings
apex design audit .          # if the project declares a design system
apex ecosystem validate .    # if it declares a capability policy
```

Ends with: findings with their evidence quality, plus the rules that
established an absence and the rules that established nothing. `skipped` is not
a pass. Absence of a finding is not a pass.

## Plan

Decide what to do, with the limits written down.

```sh
apex context . --focus release --stage internal_testing
apex certify plan .
apex checkpoint create . --objective "…" --next "…"
```

Ends with: an objective, the blockers that are real, and the operations this
host cannot perform. A plan that assumes a device, a Mac or a signing identity
on a host that has none is not a plan.

## Improve

Change the code.

```sh
apex audit . --format json > before.json
# …the change…
apex audit . --format json > after.json
apex diff . --baseline before.json --current after.json
```

Ends with: the findings that went away, the findings that appeared, and the
checks that stopped running. Fewer failures because fewer checks ran is a
regression.

## Debug

Find the cause before the fix.

```sh
apex verify . --checks all --allow-manifest --allow-build --allow-test
apex report . --format markdown
apex experience validate . --metrics      # if there are traces
```

Ends with: what actually ran, what it reported, and the mechanism. A fix whose
mechanism was never observed is a guess with a diff attached.

## Verify

Produce the evidence.

```sh
apex verify . --checks all --allow-manifest --allow-build --allow-test
apex audit .
apex benchmark compare .                  # if budgets are declared
apex context .                            # confirm freshness is `current`
```

Ends with: a stored run at this revision. If `apex context` reports
`stale_revision`, the verification did not happen on this tree, whatever is on
disk.

## Certify

Decide whether it ships.

```sh
apex certify import . --file results/junit.xml --save
apex certify gate . --stage internal_testing --audit-report audit.json
apex certify gate . --stage production
```

Ends with: a gate result and the sentence that a pass is APEX's verdict against
the project's own policy, not store approval. On a host with no Apple or
Android toolchain a `production` gate **cannot** pass, and that is the correct
outcome rather than a limitation to route around.

## Using them with an agent

The `apex-master` skill carries this table and the selection rules. The honest
summary of what it buys: an agent that runs Discover before Improve changes
code it has read, and an agent that runs Verify before Certify has evidence
rather than an opinion. Neither is enforced by anything but the sequence.
