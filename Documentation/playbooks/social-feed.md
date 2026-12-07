# Playbook: a social feed

For a client that shows a paginated, personalised list of other people's
content, with composition, reactions and notifications on top of it. Instagram,
X and Strava's activity feed are the quality reference; none of their code is
here, and nothing in this file is derived from them.

**Read this when** the product has a list whose contents arrive from a server,
change while the user is looking at them, belong to accounts other than the
signed-in one, and must survive an account switch, a cold start and no network.

**Do not read this for** a static list, a settings screen, or a list the device
owns entirely. Pagination and cache ownership are the expensive parts, and
neither applies there.

## 1. Product and user requirements

| Requirement | What it means in the client |
| --- | --- |
| The feed opens to something | A cold start with no network shows the last page, labelled stale, not an empty state. |
| New content arrives without losing position | An insert above the viewport does not move the row the user is reading. |
| A reaction feels instant | The control changes state on touch, before the request resolves, and reverts visibly if it fails. |
| One account's content never appears under another | A switch empties the list, the image cache and the pending request queue before the new account's first row. |
| A link opens the thing it names | A deep link to a post reaches that post, or a stated reason it cannot. |
| Nothing is unreachable by keyboard or screen reader | Every row, control and overflow action is reachable and named. |

## 2. Architecture options

**One: paging library, server-driven cursors.** `Paging 3` on Android, a
`NSCollectionViewDiffableDataSource`-shaped loader on Apple. The page token is
opaque and comes from the server. Cheapest to get right; the client cannot
reorder or filter locally without breaking the cursor contract.

**Two: local store of record, server reconciles into it.** Room or SQLite holds
the feed; the UI observes the store; the network writes to the store. Offline and
optimistic updates fall out of it. Costs a schema, a migration path and a
conflict policy per field.

**Three: in-memory list, no store.** Right for a feed nobody expects to survive
a process death. Everything in section 1's offline row is then out of scope, and
the product must say so.

Pick two when reactions must survive a cold start. Pick one when they need not.
Picking three and then adding offline later is the rewrite this list exists to
prevent.

### Stable content identity

Every item needs an id the server guarantees stable across pages, and the client
must key its diffing on that and nothing else. Keying on an index, a position or
a composite of mutable fields is the single most common cause of a feed that
duplicates rows after a refresh, loses scroll position, or animates an edit as a
delete and an insert. A reordering server with stable ids is survivable; a
stable server with unstable ids is not.

### Request deduplication

Two triggers for the same page — a prefetch and a scroll — must collapse to one
in-flight request, and the second caller must get the first one's result rather
than a second fetch. Key the in-flight map on the page token, not the screen.
The same applies per item for a reaction: a double tap is one request with the
final state, not two races.

## 3. Native implementation

**Apple.** SwiftUI `List` or `LazyVStack` inside `ScrollView` for a feed whose
rows vary in height; `UICollectionView` with a compositional layout where cell
reuse and prefetching must be controlled precisely, which is most production
feeds. `UICollectionViewDataSourcePrefetching` is the hook for the next page and
for image prefetch. Viewability is `UIScrollView` bounds against cell frames or
`onAppear`/`onDisappear` with a visibility threshold the product states; neither
is a frame measurement. Cancel per-cell work in `prepareForReuse`, keyed to a
generation so a late response cannot populate a reused cell.

**Android.** `LazyColumn` with a stable `key` per item, or `RecyclerView` with
`ListAdapter` and a `DiffUtil.ItemCallback` keyed on the stable id. `Paging 3`'s
`RemoteMediator` is the shape for option two. Viewability comes from
`LazyListState.layoutInfo.visibleItemsInfo`. Hoist state out of composables that
recompose on scroll, and remember the image request by the stable id so a
recomposition does not refetch.

**Both.** The account is a parameter of every read, every write and every cache
key, not an ambient value. A repository method that does not take an account id
is a cross-account bug waiting for a switch.

## 4. Failure scenarios

Each of these is worth a written test before it is worth a line of UI.

- **The page token expires mid-scroll.** The server rejects it. Does the client
  restart the feed from the top, losing position, or does it recover?
- **The account switches while a page is in flight.** The response arrives for
  the previous account. It must be dropped by generation, not applied.
- **An optimistic reaction fails.** The control must return to its real state
  and say so. A silent revert reads as the app ignoring the tap.
- **The same post arrives in two pages.** A server-side insert shifted the
  window. Deduplicate by id; do not render it twice.
- **The process is killed during composition.** A half-written draft is either
  restored or discarded, never half-posted.
- **A notification is tapped after sign-out.** The deep link must not route the
  new session to the old account's content.
- **The image cache is full.** An eviction must not evict the rows currently on
  screen, and admission must not decode above the requested size.

## 5. Performance considerations

The numbers that matter are per-product, and APEX ships none of them. What this
playbook names is **which** quantities to put a figure on, and the figure is the
owner's:

- Time from the feed being opened to the first row being ready to read.
- Time from the request for a thumbnail to it being ready to display.
- Decoded pixels per image against the size actually requested.
- Admitted cache cost per entry, and the cache's own ceiling.
- Count of superseded completions applied — the target for this one is zero.

Scroll smoothness is deliberately absent. A frame is not a quantity a trace can
establish, refresh rates vary by device and mode, and APEX never reports one.
Measure it with Instruments or Macrobenchmark's `FrameTimingMetric`, on a device,
and read [ADR 0015](../decisions/0015-host-process-measurement-boundary.md)
before quoting any of it next to an APEX figure.

## 6. Security and privacy boundaries

- The feed renders other people's text. Treat every string as data: it reaches a
  `Text`, never a format string, a URL built by concatenation, or a web view.
- A cache keyed without the account id is a cross-account read. That includes
  the image cache, the draft store and the pending-request queue.
- A device token identifies an installation. Unregister it on sign-out or the
  next payload reaches the wrong person.
- Nothing about the content belongs in a log. Not the body, not the author, not
  the id, in release or in debug.
- Moderation and reporting are server decisions. The client's job is to make the
  action reachable, to show what was done, and never to decide locally what is
  allowed. A client-side block list that the server does not know about is a
  privacy promise the product cannot keep across devices.

## 7. Design-system requirements

The declarations for this shape are in
[Documentation/design/playbooks/social-feed.md](../design/playbooks/social-feed.md):
a component contract per card type, the feed's flow contract with
`restoration` in it, the colour pairs that are usually too faint, the inline
action's touch target, and the typography contract with `minimumLineHeight`.
Use that list; it is not repeated here.

Three things this playbook adds to it, because they come from the client
architecture rather than from the design system:

- **The composer is a second flow**, not a card type:
  `compose → posting → posted | failed | queued offline`, with `requiredKinds`
  naming `loading`, `failure`, `offline` and `confirmation`. A flow missing a
  recovery path is a finding.
- **A label over a photograph cannot be judged from a token at all.** Declare
  the scrim as the background of the pair, or the contrast check is arithmetic
  over a colour the user never sees.
- **The card's own states and the feed's cursor state are different things.**
  A row that renders `default` while the page it belongs to is being refetched
  is the stale-read defect, and it is the interaction contract in section 9
  that catches it, not the design audit.

## 8. The APEX tools this playbook uses

| Step | Command |
| --- | --- |
| Inventory and layers | `apex inspect`, then `apex audit` with an architecture policy |
| Account isolation and stale completions | `apex experience validate` against a trace |
| Those numbers | `apex experience measure`, then `apex benchmark gate` |
| Tokens, contrast, component states, flows | `apex design audit` |
| Notification and deep-link capabilities | `apex ecosystem validate` |
| Release evidence | `apex certify gate` |

## 9. Verification methodology

Instrument the client to emit the trace format in
[interaction-evidence.md](../experience/interaction-evidence.md), then declare
these contracts. `Fixtures/ReferenceApplication` is a working example of all of
them.

**Scenario `feed.first-page`.** `interaction.started` on the open,
`image.requested`, a cache hit or miss, `image.display.ready`,
`interaction.committed`. Budget `image.readiness.latency`. Requires
`traceDerivedBenchmark: true` on the budget.

**Scenario `feed.switch-account`.** A resource contract on the image cache with
`ownerScope: account`. One run per account: acquire, read, release. A resource
that changes owner inside one run is `ownership.owner-change-without-transfer`,
critical.

**Scenario `feed.react`.** An operation contract on `reaction-*` with
`ownership: latest_intent` and `requireTerminalEvent`. A double tap that applies
the first response last is `ownership.stale-generation`.

**Scenario `feed.compose`.** `requireInteractionTerminalEvent`, and an operation
contract without `allowCompletionAfterCancellation`, so a cancelled post that
completes anyway is `lifecycle.completion-after-cancellation`, critical.

**Images.** `images.maximumDecodedPixels`,
`images.maximumAdmittedCacheCostBytes` and `forbidDecodeAboveRequestedSize` on
the feed contract. All three read the producer's own numbers.

## 10. What needs a device, and is therefore not verified here

- Scroll smoothness, frame timing, jank.
- Whether a notification was delivered, and what it looked like on a lock screen.
- Whether a deep link opened the app rather than the website: that is an
  associated-domains file served over HTTPS and a signed app, and an
  `Info.plist` key is not evidence of it.
- VoiceOver and TalkBack behaviour. Declare the workflows in
  `accessibility.nativeVerification` and run them by hand; APEX reports them as
  unexecuted, which is what they are.
- Memory under real cache pressure.

## 11. Release readiness

Declare in `.apex/release.json`, per stage: `security_rules` naming the
architecture and account-isolation rules, `design_checks` naming the contrast and
component-state checks, `performance_budgets`, `native_integration_evidence`
naming the notification and associated-domains capabilities, and
`physical_device_testing` for production. On a host with no device the last one
is `failed` and the gate refuses the release. That is the correct outcome.

## 12. Limitations of everything above

APEX reads files. It renders nothing, runs no application, drives no assistive
technology and measures no device. A verified trace establishes what the
application recorded about itself, which is not what the framework, the
operating system or the hardware did, and **a portable trace does not establish
production feed performance for anybody**. Backend scalability — fan-out, ranking
cost, cache hit rates at the edge — is entirely outside this playbook and
outside APEX.
