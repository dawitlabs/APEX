# Playbooks

Six product shapes, each with the design decisions that shape it and the
`.apex/design.json` contracts worth declaring for it.

These are **advisory**. Nothing here is a check, nothing is enforced, and APEX
ships none of these values. They are written from the engineering constraints
each shape imposes — what has to be declared so the audit catches the failure
modes that shape is prone to — not from any particular product's
implementation.

| Playbook | The shape |
| --- | --- |
| [social-feed.md](social-feed.md) | An infinite list of heterogeneous cards |
| [short-form-video.md](short-form-video.md) | A full-screen vertical pager of autoplaying media |
| [messaging.md](messaging.md) | A bidirectional list with optimistic sends |
| [fitness-and-health.md](fitness-and-health.md) | Dense numbers, long sessions, sensitive data |
| [audio-streaming.md](audio-streaming.md) | Background playback with a persistent now-playing surface |
| [productivity.md](productivity.md) | Dense tables, multi-select, keyboard and pointer |

Three of the six shapes also have an **engineering** playbook in
[Documentation/playbooks/](../../playbooks/) — the client architecture, the
native implementation, the failure scenarios and the commands that judge them.
It points back here for the declarations rather than restating them, so this
directory stays the one list of what to declare per shape.

## How to use one

1. Read the shape's failure modes. They are the states that ship broken.
2. Declare the contracts it lists in `.apex/design.json`. Most are component
   states and flow destinations, because those are the declarations whose
   absence is the defect.
3. Run `apex design audit`. The point is not a green result; it is that the
   states you forgot are now named.
4. Take the shape's review notes into [the visual review](../visual-review.md),
   because each shape has judgements that no file settles.

## What a playbook never contains

- A number APEX endorses. No duration, no touch-target size beyond the
  published standards, no type scale, no spacing step.
- A copy of anybody's product. These are the constraints of a shape, which are
  public engineering facts, not a reproduction of a particular app's design
  system.
- A claim that following it makes a product good.
