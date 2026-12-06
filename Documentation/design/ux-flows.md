# Flow contracts

A flow contract is a declared navigation graph. It is the cheapest way to find
the screens a product forgot, because the forgotten ones are missing from the
declaration too — and that is visible.

```json
{
  "id": "checkout",
  "title": "Checkout",
  "entryPoints": ["cart"],
  "requiredKinds": ["loading", "failure", "offline", "confirmation"],
  "destinations": [
    { "id": "cart", "kind": "screen", "transitions": ["address", "empty-cart"] },
    { "id": "empty-cart", "kind": "empty", "transitions": [], "back": "cart" },
    { "id": "address", "kind": "screen", "transitions": ["review"], "back": "cart" },
    { "id": "review", "kind": "screen", "transitions": ["submitting"], "back": "address" },
    { "id": "submitting", "kind": "loading", "transitions": ["receipt", "payment-failed", "offline"] },
    { "id": "receipt", "kind": "confirmation", "transitions": [] },
    { "id": "payment-failed", "kind": "failure", "transitions": ["review"] },
    { "id": "offline", "kind": "offline", "transitions": ["review"] }
  ]
}
```

## The ten destination kinds

`screen`, `loading`, `empty`, `failure`, `offline`, `permission`,
`confirmation`, `destructive`, `account_switch`, `restoration`.

The last four are there because they are the ones nobody designs until
somebody hits them: a permission the user declined, a confirmation for an
irreversible action, a flow interrupted by switching accounts, and state
restored after the app was killed.

## What is checked

| Defect | Means |
| --- | --- |
| An entry point naming no declared destination | `checkout/ghost` |
| A transition to a destination the flow does not declare | Named in the message |
| A `back` to a destination the flow does not declare | Named in the message |
| A destination unreachable from any entry point | `checkout/orphan`, medium severity |
| A `requiredKinds` entry with no destination of that kind | `checkout`, naming the kind |

Reachability is a forward walk from every entry point over `transitions` only.
`back` does not make a destination reachable: arriving somewhere by going back
means you were already there.

`requiredKinds` is empty by default. **APEX requires no recovery path**: a flow
that declares none is checked for dangling references and reachability, and
reported `passed`. Whether a flow needs an offline state is a product decision,
and the field is how a team writes their own answer down so it is checked from
then on.

## What a flow contract does not establish

- That the flow is navigable. Nothing here reads a router, a navigation stack
  or a deep-link table.
- That a declared destination exists in code.
- That the order makes sense. A graph where the receipt precedes the payment
  satisfies every check.
- That the user can get back. `back` is a declaration, not a behaviour; a
  navigation stack that drops it satisfies this check.
- Anything about timing. How long `submitting` takes is a measurement, and the
  `ApexExperience` trace is where that lives.
