# Deep links

## When this is the right choice

When something outside the app needs to point at something inside it: an email,
a shared link, a notification, a search result, another app, a QR code. A
universal or app link is the right shape whenever the destination also exists
on the web, because the same URL then works for a user who does not have the
app.

A custom scheme (`myapp://`) is the wrong shape for anything but
development and OAuth callbacks: any app can claim a scheme, so a link arriving
over one is not even weakly attributable.

## What each platform offers

**Apple.** Universal Links, through the `com.apple.developer.associated-domains`
entitlement listing `applinks:` domains, and an
`apple-app-site-association` file served over HTTPS from the domain. The system
verifies the association and then delivers the URL to your app without a
browser round trip. A domain you do not control cannot be claimed.

**Android.** App Links, through an `intent-filter` with
`android:autoVerify="true"`, an `https` scheme and a host, plus a
`assetlinks.json` at `/.well-known/` on the domain. Unverified, the same filter
still works but shows a chooser, which most users dismiss.

The failure modes differ. An unverified Apple association means the link opens
Safari; an unverified Android one means a disambiguation dialog. Neither is an
error your code sees.

## Declare these

| Apple | Android |
| --- | --- |
| `com.apple.developer.associated-domains` with `applinks:<host>` | `intent-filter` with `autoVerify`, `VIEW`, `BROWSABLE`, `https` and a host |
| `apple-app-site-association` on the domain | `/.well-known/assetlinks.json` on the domain |

APEX detects the entitlement as `apple.associated-domains` and the intent
filter as `android.app-links`. It cannot fetch either domain file, so the
server half is outside what any inventory establishes.

## Ownership

**A link is an untrusted instruction from outside the app.** Treat it exactly
as you would a request body:

1. **Parse, do not trust.** Every path component and query parameter is
   attacker-controlled. An id in a link is a claim about what to show, not
   permission to show it.
2. **Resolve authorization server-side.** The client decides which screen; the
   server decides whether this account may see that resource. A link naming
   another account's resource must produce a refusal, not a fetch.
3. **A link cannot bypass authentication.** If the destination needs a session,
   the link leads to sign-in and the destination is resumed afterwards — and
   the resume re-checks, because the account that signed in may not be the
   account the link was for.
4. **An expired or revoked link is a designed state.** Invitations, password
   resets and share links all expire, and the screen that says so is part of
   the feature.

## What fails

- **The association file is missing, stale, or served with the wrong content
  type.** The link silently opens a browser or a chooser.
- **The app is not installed.** The web page has to work.
- **The link arrives while nobody is signed in.**
- **The link arrives while a *different* account is signed in.** The leak case.
- **The resource is gone, private, or was never visible to this account.**
- **The link is malformed, truncated by an email client, or double-encoded.**
- **The link is replayed** — an expired invitation tapped a week later.
- **Cold start versus warm start.** A link delivered before the app's state is
  ready, which is where "it works on second tap" bugs live.

## Privacy

A URL is not a private channel. It appears in server logs, in browser history,
in `Referer` headers, in email provider scanners and in any analytics the page
loads. Never put a token, a session id, an email address or a health value in a
link's path or query — a one-time opaque code redeemed server-side is the only
safe shape. APEX's own `supply.credential-in-url` rule exists because this
mistake is so common.

## Performance

Cold start dominates. A link that arrives before the app has resolved its
session forces either a wait or a wrong screen, and the correct design is a
deterministic resolution step with a visible loading state rather than a race.

## What APEX can verify portably

- The capability is declared and configured: `apex ecosystem validate`.
- **That a protected route is not reachable without a grant**, over an
  interaction trace: the route records `authorization.used` with its scope, and
  `authorization.use-without-grant` fires where the scenario records no grant.
  This is the invariant a deep-link design most needs and most rarely has.
- **That the link's account matches the session**, with
  `authorization.grant-owner-mismatch`.
- **That an expired action does not commit**, as an operation contract: a
  completion after a cancellation is
  `lifecycle.completion-after-cancellation`.
- **That no credential is in a URL anywhere in the source**, with the
  mandatory `supply.credential-in-url` rule.

What APEX does not do is prove that every route in your application is
authorized. It evaluates the routes a trace exercises. Source-only analysis
cannot establish that, and nothing in APEX claims it.

## What needs a device

Whether the association verified at all. Whether the link opens the app or a
browser. Whether a cold start preserves the URL. What the chooser looks like
when verification failed. How an email client rewrites your link.

## Physical device requirements

Universal Link verification does not work the same way on a simulator, and the
association file is fetched by Apple's CDN rather than by the device, so a
freshly published file can take time to take effect. Android App Link
verification needs the app installed from a signed build whose certificate
matches `assetlinks.json`, which a debug build does not. Both cases therefore
need a real device and a real signed build, and a link tapped from a real email
in a real mail client — not pasted into a browser, which takes a different
path.
