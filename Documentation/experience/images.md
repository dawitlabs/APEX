# Images

## The lifecycle

`image.requested` → `image.cache.hit` or `image.cache.miss` →
`image.decoded` → `image.cache.admitted` or `image.cache.evicted` →
`image.display.ready`.

From it, APEX derives `image.readiness.latency`, `image.decode.duration`,
`image.decoded.bytes` and `image.cache.admitted.cost`, and evaluates three
policies.

## Compressed size is not decoded memory

The single most common error in this area. A 180 KiB JPEG is not 180 KiB of
memory:

```
4032 x 3024 pixels x 4 bytes = 48.7 MiB
```

That is 280 times the file. A screen showing twelve of them has decoded 584 MiB
if nothing downsampled them, and the compressed sizes added up to 2 MiB — a
figure that tells you nothing and reassures you wrongly.

`encodedBytes` and `decodedBytesMeasured` are therefore separate attributes with
separate metrics, and APEX never derives one from the other.

## A measurement and an estimate are different metrics

| Attribute | Metric | Provenance |
| --- | --- | --- |
| `decodedBytesMeasured` | `image.decoded.bytes` | `imported` |
| `decodedBytesEstimated` | `image.decoded.bytes.estimated` | `estimated` |

An estimate — width × height × bytes-per-pixel, which is what most
instrumentation can get — lands in its own metric id with provenance
`estimated`, which `DescriptiveStatistics` excludes from statistics. It cannot
be mistaken for a measurement, and it cannot satisfy a budget written against
the measured metric.

If you record both, the measured one wins and the estimate is reported as
unavailable with the reason.

## A cache limit is not process memory

```json
"images": {
  "maximumDecodedPixels": 2073600,
  "maximumAdmittedCacheCostBytes": 4194304,
  "forbidDecodeAboveRequestedSize": true
}
```

`maximumAdmittedCacheCostBytes` is a ceiling on what one entry may cost the
cache. It is **not** a statement about the process's resident set, and
`image.cache-cost-above-policy` says so in its limitation. A cache with a
100 MiB limit may hold 30 MiB; the process may be using 400 MiB for reasons
having nothing to do with images. Confusing the two produces a memory
investigation that looks at the wrong number for a week.

`NSCache`'s and Coil's cost units are whatever the application passes them, too.
APEX records the figure the event carried and holds it to the ceiling the
project declared, in the project's own unit.

## The three policies

**`maximumDecodedPixels`** — a pixel count, not bytes, so it is independent of
the colour space and bit depth. 2 073 600 is 1920×1080. The usual cause of a
breach is a full-resolution decode for a thumbnail.

**`forbidDecodeAboveRequestedSize`** — the decode was larger than what was
asked for. This is the one that finds the thumbnail decoding the original. It
needs both the `image.requested` with `requestedWidth`/`requestedHeight` and the
`image.decoded` with `decodedWidth`/`decodedHeight`; with only one of them the
invariant is not evaluated.

**`maximumAdmittedCacheCostBytes`** — above. `low` severity, because it is
usually a tuning matter rather than a defect.

## APEX never decodes anything

There is no image decoder here, no format sniffing, no pixel access, and no
file is opened except the trace. APEX does not and will not inspect your
images, videos or recordings. Everything on this page is read off events your
application emitted about work it did itself.

## Instrumenting

```swift
recorder.record(.imageRequested, at: now(), operationID: id,
                attributes: EventAttributes(requestedWidth: 390, requestedHeight: 220))
// ... after decoding
recorder.record(.imageDecoded, at: now(), operationID: id,
                attributes: EventAttributes(
                    requestedWidth: 390, requestedHeight: 220,
                    sourceWidth: source.width, sourceHeight: source.height,
                    decodedWidth: decoded.width, decodedHeight: decoded.height,
                    decodedBytesEstimated: decoded.width * decoded.height * 4,
                    encodedBytes: data.count))
```

`sourceWidth`/`sourceHeight` are the original's dimensions, recorded so the
report can show the full picture: 1560×880 downsampled to 390×220 is correct
behaviour, and 390×220 requested with 4032×3024 decoded is not.
