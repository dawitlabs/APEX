# Health data

## When this is the right choice

When the product's value depends on the user's own health or fitness records:
reading what other apps and devices recorded, or writing what this one
measured. Not for anything that can be done with the product's own data, and
never as an engagement feature.

This is the most sensitive data a consumer product can hold. The right default
is not to touch it.

## What each platform offers

**Apple.** HealthKit, with the `com.apple.developer.healthkit` entitlement,
separate read and write authorization per data type, and
`NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription` strings
that the user actually reads. A critical detail: **the app cannot tell whether
read authorization was denied.** Apple deliberately makes a denied read
indistinguishable from no data, so that an app cannot infer that the user hid
something. Write authorization can be queried; read authorization cannot.

**Android.** Health Connect, which has no Apple equivalent in shape: a separate
platform component with its own permission set
(`android.permission.health.READ_*`, `WRITE_*`), a required rationale activity
responding to `androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE`, and
availability that depends on the platform version and on the component being
present at all. Permissions can be revoked outside the app, and are revoked
automatically after a period of non-use.

The asymmetry matters for design: on Apple you cannot know a read was denied;
on Android you can, and you must also handle Health Connect not being available
at all.

## Declare these

| Apple | Android |
| --- | --- |
| `com.apple.developer.healthkit` entitlement | one `android.permission.health.*` per record type, read and write separately |
| `NSHealthShareUsageDescription` for reads | the rationale activity with its intent filter |
| `NSHealthUpdateUsageDescription` for writes | — |

APEX detects `apple.healthkit` and `android.health-connect`, including the
privacy manifest. Declare the capability `required` with
`requireConfigurationEvidence: true`: an `import HealthKit` with no usage
strings is an app that will crash on first use, and that is precisely the
mismatch the flag catches.

## Ownership

Health records belong to a person, and an app that holds them holds them on
behalf of one account:

1. **Consent is explicit, per type, and per direction.** Read and write are
   separate decisions, and "health data" is not one permission.
2. **Revocation is a state you reach, not an error you catch.** On Android it
   is observable; on Apple a read that returns nothing may mean denial or may
   mean no data, and the design has to be correct either way.
3. **Imported records have an identity and are deduplicated by it.** A record
   imported twice is a double-counted day, and the user notices.
4. **Reads and writes stay distinguishable in your own store.** What this app
   wrote, it may delete; what it read, it must not.
5. **Account isolation is absolute.** One account's health records must never
   be visible to another, which means the local store is account-scoped and
   sign-out deletes it rather than hiding it.
6. **Deletion means deletion.** A user who disconnects health data expects the
   local copy gone, including derived aggregates and caches.
7. **Reauthentication for sensitive actions.** Exporting or sharing health data
   is worth a biometric prompt, and that prompt is a grant with a lifetime.

## What fails

- **Consent was never granted.**
- **Consent was withdrawn** between a sync being queued and run.
- **A read returns nothing** and you cannot tell why (Apple).
- **Health Connect is not installed or not available** (Android).
- **A sync is interrupted mid-import,** leaving a partial day.
- **The same record is imported twice** from two sources.
- **The account switched** with a sync in flight.
- **The user asked for deletion** and a derived aggregate survived.
- **A written record conflicts** with one from another app.

## Privacy

Treat every value as if it were a diagnosis, because sometimes it is. Concrete
rules:

- **Never log a health value, a record identifier or a date range.** Not at any
  level, not in a crash report, not in an analytics event.
- **Never put one in a notification payload** — a lock screen is a public
  surface ([notifications](notifications.md)).
- **Never send health data to a third party**, including an analytics or crash
  provider, and declare the prohibited boundary explicitly if a model touches
  it ([on-device intelligence](on-device-intelligence.md)).
- **Both platforms forbid using health data for advertising.** That is a
  platform rule as well as the right answer.
- **Fixtures and test data are synthetic.** Every health fixture in this
  repository is invented; none describes a real person, and none should.

## Performance

Health queries can return very large series — years of samples at high
frequency. Query a bounded window, aggregate on the platform's own side where
it offers it, and checkpoint so an interrupted import resumes rather than
restarting. An unbounded query on a long-lived account is how a health feature
becomes a five-second spinner.

## What APEX can verify portably

- The capability, its entitlement, its usage strings and its permissions are
  declared, not merely imported.
- **Consent as an authorization contract**, with the scope naming the type and
  direction (`health.read.steps`, `health.write.workouts`):
  `authorization.use-without-grant` catches a read with no consent recorded,
  `authorization.use-after-revocation` catches a withdrawn consent being spent
  afterwards, and `authorization.grant-owner-mismatch` catches one account's
  consent being used for another.
- **Deduplication and checkpoint ordering**, as operation and resource
  contracts: `lifecycle.duplicate-completion` for a double import,
  `ownership.stale-generation` for an older checkpoint replacing a newer one.
- **Interrupted sync**, as `lifecycle.operation-terminal-missing`.
- **Sign-out cleanup**, as `ownership.release-missing`.

Two limits stated plainly. APEX distinguishes **the application's observed
authorization state from the system's actual state**, and only ever evaluates
the former: an app that believes it is authorized when it is not emits a
satisfying trace. And **nothing in APEX is a claim about health regulation.**
Not HIPAA, not GDPR special-category processing, not any platform's health
policy.

## What needs a device

Every authorization prompt, every revocation, the real behaviour of a denied
read, Health Connect's availability, what another app's records look like, and
what happens when the user disconnects.

## Physical device requirements

HealthKit is not available in the iOS simulator for all types and the
authorization sheet behaves differently, so a real device is needed — and a
real device with another app writing data, because reading only your own
records hides the deduplication problem entirely. Health Connect needs a device
or emulator image with the component present; the revocation path is best
exercised by revoking in system settings while a sync is queued, which no
simulator reproduces. **Use a test account with synthetic records. Do not use
anyone's real health data, including your own, and do not ask APEX to read
health data on anybody's behalf: it cannot and will not.**
