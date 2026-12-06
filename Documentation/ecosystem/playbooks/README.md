# Native integration playbooks

Seven shapes of native integration, each written the same way: when it is the
right choice, what each platform actually offers, what has to be declared, who
owns the state, what fails, what it costs, what APEX can verify portably, and
what needs a device you are holding.

They are independent of any product. Nothing in them is copied from a
particular application, and none of the code sketched in them has been
compiled: there is no Xcode, no iOS SDK, no `kotlinc`, no Gradle and no JVM on
the host that produced this repository.

| Playbook | The hard part |
| --- | --- |
| [Notifications and action routing](notifications.md) | a notification belongs to an account, and the app that receives it may not be signed into that account |
| [Deep links](deep-links.md) | a link is an untrusted instruction from outside the app |
| [Widgets and Live Activities](widgets.md) | a separate process, no access to your memory, visible on a locked device |
| [Background synchronization](background-sync.md) | the OS decides when, and the work can be killed mid-write |
| [Wearables](wearables.md) | two devices, two clocks, and a message whose claimed sender is not authenticated |
| [Health data](health.md) | the most sensitive data a product can hold, behind per-type consent that can be withdrawn |
| [On-device intelligence](on-device-intelligence.md) | a model is a large versioned artifact with a privacy boundary and no accuracy you can claim |

## The three things every one of them repeats

**Everything belongs to an account.** Every playbook has a section on ownership
because every one of these integrations can show one user another user's data,
and the mechanism is always the same: state that outlived a sign-out.

**The OS is not a scheduler you control.** Background execution, notification
delivery, widget refresh, watch connectivity and health sync are all
best-effort. Code that assumes an interval is code that displays stale data.

**APEX verifies the portable half.** A capability declaration, a policy, and a
lifecycle contract over a trace. The other half needs a device, and each
playbook names exactly which parts.
