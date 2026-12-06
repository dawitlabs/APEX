# Accounts and resource ownership

The defect this exists for: a cached avatar, a decoded image, a draft or a
session fetched under one account and served to another. It is a correctness
bug and a privacy bug at once, and it is invisible in source because the cache
is doing exactly what a cache does.

## Owners and scopes

```json
{ "id": "e4", "kind": "resource.acquired", "resourceID": "avatar-cache",
  "resourceOwner": { "scope": "account", "identifier": "<an account id>" } }
```

`scope` is one of `process`, `session`, `account`, `device`, `window`,
`component` or `unspecified`. `identifier` is whatever the application uses, and
APEX never needs to understand it — only whether two of them are the same.

```json
"resources": [
  { "resources": "avatar-cache", "ownerScope": "account" }
]
```

With `ownerScope` declared, `ownership.owner-change-without-transfer` (critical)
reports a resource whose holder changed with no `resource.transferred` event
between the two.

## An absent identifier is not evidence of sharing

This is the part that is easy to get wrong in the generous direction.

If the events carry no owner identifier, APEX reports
**inconclusive**, naming how many owner-bearing events were missing one:

```
? ownership.owner-change-without-transfer [avatar-cache]
  2 of 2 owner-bearing event(s) carry no owner identifier. An absent
  identifier is not evidence that the resource was shared
```

Two events with no identifier are not two events with the same identifier. The
scenario's outcome is `inconclusive`, which fails the command — a missing fact
is not a pass. Nor is it a violation: reporting one would be inventing a defect
from an absence.

## Identifiers do not reach a report

Every owner printed anywhere is a token:

```
account:1c8f262020cc
```

Twelve hex digits of an FNV-1a 64-bit hash of the scope and the identifier
together. Properties, all tested:

- **Stable** — the same owner is the same token in every report, so a reader can
  follow one owner through a scenario.
- **Distinct** — two owners in one trace do not collide in practice.
- **Scope-bound** — the same identifier under a different scope is a different
  token, because they are different owners.
- **Not an identifier** — the account id is not in the token, in any format.
  Terminal, JSON and Markdown are all checked for it in the suite.

An absent identifier reads as `account:unidentified`, which is distinguishable
from any real owner and is not mistaken for one. An empty string reads the same
way, because an empty identifier is not an identifier.

FNV-1a is not a cryptographic hash and the token is not a security control
against a determined attacker who already knows the identifier set. It is a
control against the ordinary accident: an account identifier pasted into an
issue, a CI log or a shared report. For a document leaving the machine
entirely, `--redact` is stronger.

## `--redact`

```sh
apex experience validate . --file traces/checkout.json --redact
```

Strips every owner identifier from the trace *before* verification, keeping the
scopes. The consequence is stated rather than hidden: every ownership invariant
then reports inconclusive, and the limitation appears in every output format
including JSON, so a consumer cannot mistake a withheld verdict for a passing
one.

That is the honest trade. You cannot both remove the owners and verify
ownership, and a tool that appeared to do both would be lying about one of them.

## Device identifiers

`ScenarioEnvironment` records `platform`, `platformVersion`, `deviceClass`,
`buildMode`, `displayRefreshHz`, `reducedMotionEnabled` and
`dynamicTextScale`. There is no device identifier, no advertising identifier,
no serial number, no IDFV and no installation id, and there is no field to put
one in.

The environment exists so a report can say which class of device a trace came
from. Anything narrower is unnecessary for that, and data you do not collect
cannot leak.
