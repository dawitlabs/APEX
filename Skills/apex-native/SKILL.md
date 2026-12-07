---
name: apex-native
description: Engineering guidance for building a premium native mobile application — SwiftUI and UIKit, Jetpack Compose and Android Views, modular architecture, navigation, state ownership, concurrency, image and video pipelines, haptics and animation, offline behaviour, real-time interaction, authentication and account isolation. Use when implementing or restructuring native application code rather than analysing it, and when the question is how to build something well on iOS or Android. This skill is guidance, not a deterministic analyzer: it says so wherever APEX cannot check what it recommends.
---

# APEX native engineering

Most of this skill is **engineering judgement, not a check**. APEX verifies
Swift and Kotlin compilation, evaluates lexical rules, judges declared design
and interaction evidence, and gates a release over evidence. It does not have
an analyzer for navigation structure, state ownership or a video pipeline, and
pretending otherwise is the characteristic failure here.

Wherever a recommendation below can be checked, the check is named. Where it
cannot, it says so.

## Architecture

- **Modularize along product boundaries, not technical layers.** A feature
  module that owns its own models, view models and views is replaceable; a
  `Views` module shared by every feature is a rename of "everything".
  *Checked:* `arch.forbidden-import` and `arch.layer-cycle` enforce the graph
  once the project declares it. Derive the declaration from the build
  manifest rather than maintaining it by hand.
- **One owner per piece of state.** Two sources of truth for the same value is
  the defect behind most "sometimes it shows the old data" reports.
  *Not checked.* `apex design audit` reports a component with no state owner as
  an observation only, and an observation never fails a command.
- **Keep platform code at the edges.** A view model that imports `UIKit` has
  made itself untestable on any other surface.

## SwiftUI and UIKit

- Give every view model a single `@MainActor` boundary and keep async work off
  it explicitly, rather than relying on where a call happens to run.
- In a UIKit subclass, never name a property or method after existing UIKit
  API. An accidental override compiles and then behaves unlike the base class.
- A file using a type from a SwiftUI cross-import overlay must import **both**
  modules. The errors from a missing one land in other files as misleading
  diagnostics.
- Keep view bodies cheap to type-check: typed `let` steps rather than one long
  chained expression. A type-check timeout is a build failure that looks like a
  compiler bug.
  *Checked:* `apex verify --checks all --allow-build` is the only thing that
  establishes any of this compiles.

## Jetpack Compose and Android Views

- Hoist state; keep composables that read state small and the ones that own it
  few.
- Treat recomposition scope as a design decision, not an optimization to do
  later.
- **APEX discovers Android and Kotlin Multiplatform components and verifies
  them not at all** where no JVM or Kotlin toolchain is present. On a host
  without `kotlinc` and Gradle, every Kotlin check reports `skipped`, which
  establishes nothing. Never report an Android module as verified on such a
  host.

## Navigation

Model the navigation state as data the app owns, so a deep link, a restore and
a push notification all take the same path. A navigation stack driven only by
imperative calls cannot be restored. *Not checked.*

## Design systems

A token file the app actually reads, one source for colour, spacing, type and
motion, and themes that override brand values deliberately rather than by
accident. *Checked:* `apex design audit` — tokens, contrast arithmetic,
component contracts, export. Read `apex-design` for what a design verdict is:
APEX renders nothing, decodes no image, and has no score.

## Concurrency

- Make the actor boundaries explicit and few. Swift 6 strict concurrency turns
  the implicit ones into compile errors, which is the point.
- Cancellation is part of the contract: a task that ignores cancellation keeps
  a screen busy after the user left it.
  *Checked:* compilation under strict concurrency, by `apex verify`. Rules
  about concurrency escape hatches were deliberately deferred, because `!` and
  `@unchecked` are ambiguous without type information.

## Image and video pipelines

- Decode off the main thread, at the size you will draw, and cache the decoded
  result rather than the bytes.
- For video, separate the player's lifecycle from the view's. A player
  recreated per scroll event is the commonest cause of a stall.
- Measure on a device. *Not checked here:* APEX reads only the events the app
  chose to emit (`apex-experience`), and an emitted event is not proof of
  physical output.

## Haptics and animation

Request haptics at the moment of state change, not on the gesture that caused
it. Respect reduced motion as a first-class path, not a disabled animation.
*Checked, partly:* a motion declaration silent about reduced motion is reported
as an observation. APEX ships no spring constants and no haptic strength
score, and should not: those are product decisions.

## Offline and real-time

- Decide what is authoritative: the server, the local store, or a merge rule
  you wrote down. "Last write wins" is a decision, not an accident.
- A real-time connection needs a documented reconnect and resync path, and a
  test that exercises it.
  *Not checked.*

## Authentication and account isolation

- Verify ownership server-side on every request. Never trust an identifier the
  client sent.
- Clear every cache, store and in-memory copy on sign-out, and test the switch
  between two accounts. Residual data from the previous account is a privacy
  incident, not a bug.
  *Checked, partly:* the authorization invariants in `apex-experience` judge
  the application's own account of its authorization state — never the
  operating system's actual grant.

## Release

`apex certify gate --stage <stage>`. A pass means the evidence satisfied the
requirements **the project itself declared**. It is not store approval, and no
store API was called. On a host that cannot build for the platform, a
`production` gate cannot pass, and that is correct.

## What this skill will not do

It will not claim a deterministic analyzer exists where one does not, and it
will not recommend a universal number APEX refuses to ship: no touch-target
minimum beyond the published standards, no type scale, no spacing step, no
spring constant, no haptic strength.

Full application engineering playbooks are future work. This skill is the
engineering guidance that pairs with the checks APEX actually has.
