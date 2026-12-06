# Accessibility, from a design system

Two of the twelve design checks are accessibility checks, and both are
arithmetic over declared values: contrast ratios and touch-target sizes. Both
call `ApexExperience`, which holds the one contrast calculator and the one
touch-target evaluator in APEX.

Everything else on this page is a workflow APEX records and does not run.

## What is established

| Question | Check | From |
| --- | --- | --- |
| Does this declared pair meet this declared standard? | `design.color.contrast` | WCAG 2.2 relative luminance, sRGB |
| Is this declared target at or above this standard's minimum? | `design.layout.touch-targets` | Apple HIG, Material, WCAG 2.2, or the project's own figure |
| Does every icon that carries meaning have a label? | `design.icons.registry` | The declaration |
| Is an Android role that scales with text size written in `sp`? | `design.typography.contracts` | The unit |

That is the whole list. Four questions, each answerable from a file.

## What only a device can settle

Eight workflows are recorded as declarations and reported as unexecuted. None
of them is a pass:

1. **Screen-reader output.** Whether VoiceOver or TalkBack reads a label, in
   what order, and whether the order matches the visual one.
2. **Dynamic Type and font scaling.** Whether a view actually scales, and
   whether the layout survives the largest accessibility size.
3. **Focus order and restoration.** Keyboard and switch-control traversal,
   and where focus lands after a sheet closes.
4. **Reduced motion.** Whether the setting is read and what is substituted.
5. **Reduced transparency and increased contrast.** Whether the system
   settings change what is drawn.
6. **Colour independence.** Whether any state is conveyed by colour alone.
   Every contrast check in this build passes a design that uses red and green
   and nothing else.
7. **Hit areas.** Whether a finger can reach a control: gesture regions,
   insets and overlapping views decide it, and none is in a token file.
8. **Assistive-technology interaction.** Rotor, actions, adjustable values,
   live regions, and anything else an assistive technology does with a view.

For the device-side half of this, `ApexExperience` evaluates an interaction
trace against declared invariants — see
[../experience/accessibility.md](../experience/accessibility.md). A trace is
still evidence somebody else produced, and it still establishes only what it
reports.

## Why no overall accessibility verdict

Because the four checkable questions are a small part of accessibility, and a
green result over them would be read as a green result over the whole subject.
A design system can satisfy every contrast pair and every target size and be
unusable with a screen reader. `apex design audit` prints, every run:

```
- Every verdict is about what .apex/design.json and the token documents
  declare. APEX rendered no screen, opened no image, ran no simulator and ran
  no assistive technology.
```

## Declaring for coverage rather than for a pass

The useful way to use these two checks is to declare the pairs and targets you
are **unsure** about, including the ones you expect to fail. A design system
that declares four comfortable pairs and no borders has a green audit and an
invisible problem; one that declares its disabled text, its placeholder text,
its dividers and its focus ring has a red audit and a list worth working
through.

A pair APEX cannot evaluate — a translucent surface, a gradient, text over an
image — is reported rather than skipped, so declaring it is not a way of
hiding it.
