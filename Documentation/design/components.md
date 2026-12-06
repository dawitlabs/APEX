# Component contracts

A component contract says which states a component must declare and what
tokens each state uses. APEX requires no state of its own: a card with no
pressed state is correct, and a button that requires one and declares none is a
defect.

```json
{
  "id": "button.primary",
  "kind": "button",
  "platforms": ["apple"],
  "requiredStates": ["default", "pressed", "disabled", "loading"],
  "stateOwnership": "ButtonStyle",
  "accessibilityLabel": null,
  "states": [
    {
      "state": "default",
      "tokens": {
        "background": "semantic.color.action.primary",
        "label": "semantic.color.text.on-action",
        "radius": "size.radius.control"
      },
      "motionToken": "motion.duration.press",
      "accessibilityValue": null
    }
  ]
}
```

## The ten states

`default`, `pressed`, `focused`, `selected`, `disabled`, `loading`, `error`,
`success`, `expanded`, `collapsed`.

Ten rather than four because the missing ones are the ones that ship broken: a
button with no `loading` state becomes a spinner somebody added inline, a field
with no `error` state becomes red text with no token behind it, and a
disclosure with no `expanded`/`collapsed` pair becomes two unrelated layouts.

## What is checked

| Defect | Reported as |
| --- | --- |
| A required state with no declaration | `button.primary`, naming the state |
| A state slot naming a token that does not resolve | `button.primary/default/background` |
| `motionToken` naming something that is not a `duration` | `button.primary/default` |
| `icon` naming something the registry does not declare | under `design.icons.registry` |

Only the states the contract requires are counted as inspected. A declaration
for a state that is not required is still checked for resolving tokens — a
dangling token is a dangling token — but its absence is not a defect.

## `stateOwnership`

A free-text note saying which type owns the state machine: `ButtonStyle`,
`InteractionSource`, a view model, a reducer. A component with more than one
required state and no owner named is an **observation**:

```
- observation informational [button.primary]
  declares 4 required states but names no state owner
```

Not a defect, because the owner may legitimately be the framework. The
observation exists because "which type decides whether this is pressed" is the
question that distinguishes a component with four states from a component with
four appearances, and a system that cannot answer it usually has the second.

## What a contract does not establish

- That the states are implemented. A contract is a statement about tokens.
- That the states look different. Two states may declare the same tokens.
- That the transitions between them are correct. A pressed state that never
  releases satisfies every check here; that is a lifecycle question, and
  `ApexExperience` is where an interaction trace answers it.
- That the component is accessible. `accessibilityLabel` and
  `accessibilityValue` are recorded, not verified: whether a screen reader
  reads them is a device question.
