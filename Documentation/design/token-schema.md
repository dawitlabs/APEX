# Token resolution

Resolution turns a set of parsed token documents into typed values. It is
deterministic: the same documents produce the same output, in the same order,
every time, whatever order the keys were written in. Object key order is not
preserved anywhere — every traversal sorts — because a diff that moves when a
formatter runs is not a diff.

## The one rule that matters

**A missing token never becomes a value.** Not black, not white, not zero, not
an empty string. An unresolved reference produces a diagnostic and no token,
and the resolution outcome says how many did not resolve.

```
Tokens:   58 of 61 resolved — PARTIAL
```

Four outcomes:

| Outcome | Means | Establishes resolution |
| --- | --- | --- |
| `complete` | Every declared token resolved | yes |
| `partial` | Some did, some did not, and each failure is named | no |
| `failed` | Nothing resolved, or a limit was exceeded | no |
| `empty` | The documents declared no token | no |

## Aliases

A DTCG alias is a whole string value of the form `{group.token}`:

```json
{ "semantic": { "$type": "color", "text": { "primary": { "$value": "{color.ink.900}" } } } }
```

Resolution follows the chain and records it, so a resolved token knows where
its value came from:

```
semantic.color.text.primary   #101114   via color.ink.900
```

A string that merely contains braces is a string, not a reference:
`"prefix {a.b}"`, `"{a}{b}"` and `"{}"` are all values. Partial interpolation
is not supported, because resolving it would mean deciding how to concatenate
a dimension with a colour.

A whole-value alias must agree in type. A slot alias inside a composite is
checked against the slot's own type, because a typography `fontSize`
legitimately aliases a `dimension`.

An alias to a composite token substitutes that composite's own slots too. (It
did not in the first implementation, which produced a `fontFamily` named
`{family.text}` — a value that type-checks and is wrong. The regression test
for it is `DesignCompositeResolutionTests`.)

## Cycles

```
reference cycle: cycle.a -> cycle.b -> cycle.c -> cycle.a.
No value was produced for any token on it.
```

Every token on the cycle is marked failed, the cycle is printed in the order it
was walked, and resolution continues with the rest of the graph. A token that
aliases itself is a cycle of length one.

## Diagnostics

Sixteen codes, each either an error (no value is produced) or a note:

| Code | Error | Means |
| --- | --- | --- |
| `invalid-name` | yes | The name contains `{`, `}`, `.` or `$`, which DTCG reserves |
| `undeclared-type` | yes | No `$type` on the token or any group above it |
| `unknown-type` | yes | A `$type` the format does not define |
| `unsupported-type` | yes | A DTCG type this build does not implement |
| `missing-value` | yes | A token object with no `$value` |
| `invalid-value` | yes | The value does not match its declared type |
| `invalid-unit` | yes | A unit this build does not accept, or a bare number where a dimension is required |
| `unsupported-color-space` | yes | A colour space other than sRGB |
| `unknown-alias` | yes | A reference to a token nothing declares, or one that did not itself resolve |
| `reference-cycle` | yes | The token is on a cycle |
| `type-mismatch` | yes | A whole-value alias to a token of another type |
| `chain-too-long` | yes | More alias links than `maximumChainLength` |
| `unknown-override` | yes | A theme overrides a token no document declares |
| `duplicate-token` | yes | The same id in two documents; the first is kept and both are named |
| `ignored-key` | no | A reserved `$` key this build does not read |

Fifteen of the sixteen are errors; `ignored-key` is the only note. The two
remaining limits — value depth and token count — are reported as
`invalid-value` with the limit named in the message, because exceeding one is a
statement about the value rather than a new kind of defect.

An error is never silently dropped. `apex design tokens validate` lists every
one with its source file and JSON pointer.

## Provenance

Every resolved token carries where it came from:

```json
{
  "id": "semantic.color.text.primary",
  "referenceChain": ["color.ink.900"],
  "provenance": { "source": "tokens/semantic.json", "pointer": "/semantic/color/text/primary", "theme": "dark" }
}
```

`theme` and `platform` are filled in when an override supplied the value. The
JSON export carries this for every token, which is what makes a generated
constant traceable to a line in a document.

## Merging documents

Documents are merged in the order `tokenFiles` lists them. A token declared
twice keeps the **first** declaration and reports the second with both sources
named. Nothing is overwritten by load order, because a design system whose
values depend on file order is a design system nobody can reason about.

## Limits

| Limit | Default | Exceeding it |
| --- | --- | --- |
| `maximumChainLength` | 32 | `chain-too-long`, and that chain resolves no further |
| `maximumValueDepth` | 16 | `invalid-value`, naming the level limit |
| `maximumTokens` | 100000 | `invalid-value`, naming the token limit; resolution fails entirely |

A document is also bounded at parse: four mebibytes by default, refused rather
than read. A number outside `Double`'s range is refused at parse rather than
rounded to infinity.

## `$extensions`

Kept verbatim, in the JSON export, and never interpreted. APEX executes nothing
a token document contains, and nothing in `$extensions` changes how a value is
read. It is data a reviewer or another tool may want, not configuration.
