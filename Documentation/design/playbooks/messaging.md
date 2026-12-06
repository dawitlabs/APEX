# Messaging

A bidirectional, mostly-reverse-chronological list with optimistic sends,
delivery state per item, and a composer that changes height.

## What makes the shape hard

- **Send state is the design.** Sending, sent, delivered, read, failed and
  retrying are six states of one bubble, and every one of them needs a token
  and a label. A failed send that looks like a sent one is the defining defect
  of the shape.
- **Composer growth.** The input grows with content and shrinks on send, and
  the list must stay anchored while it does.
- **Position preservation.** Loading older messages must not move the visible
  ones.
- **Grouping and timestamps.** Consecutive messages group; a gap breaks the
  group. The rules are invisible when right and obvious when wrong.
- **Right-to-left and mixed direction.** A conversation with mixed-direction
  text is normal, and bubble alignment is a direction question, not a sender
  question.

## Declare these

**Component contracts** — the one shape where the state list is the whole
design:

| Component | Required states |
| --- | --- |
| `bubble.outgoing` | `default`, `loading`, `success`, `error`, `selected` |
| `bubble.incoming` | `default`, `selected`, `pressed` |
| `composer` | `default`, `focused`, `disabled`, `loading`, `error` |
| `attachment` | `default`, `loading`, `error`, `pressed` |
| `receipt` | `default`, `success`, `error` |

`loading` on an outgoing bubble is "sending", `success` is "delivered or read",
`error` is "failed, tap to retry". Declaring all three is what makes the
failure visible in the audit when one is missing.

**Flow contract** with `requiredKinds` including `empty` (a new conversation),
`failure` (send failed), `offline` (queued), `permission` (camera, photos,
microphone, contacts) and `destructive` (delete for everyone, leave, block).
`destructive` matters here more than in most shapes: the irreversible actions
are frequent and adjacent to ordinary ones.

**Colour pairs** for: outgoing text on outgoing bubble, incoming text on
incoming bubble, timestamp on each bubble, receipt icon on each bubble, and
link text on each bubble. Declare both appearances. The timestamp-on-bubble
pair is the one that is usually around 2:1.

**Icons** with labels for every receipt state. A double tick with no
accessibility label is the commonest unlabelled icon in the shape, and it
carries the meaning.

**Typography contracts** for message body and timestamp, with
`scalesWithUserTextSize` declared — a conversation is read at every text size
there is.

## Review notes

- Whether a failed send is unmistakable without colour. Red is not enough;
  many users will not see it as red.
- Whether the grouping rules read as intentional.
- Whether the list stays anchored when the composer grows and when older
  messages load.
- Whether a mixed-direction conversation aligns correctly.
- Whether a destructive action can be hit by accident from the ordinary path.
