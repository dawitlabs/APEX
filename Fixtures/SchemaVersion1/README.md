# SchemaVersion1

A configuration file and a run record exactly as APEX 0.1.0 wrote them, before
the universal core existed. They are byte-for-byte copies of this repository's
own `.apex/config.json` and of `Examples/report-apex.json` at the Round 01
commit, not reconstructions.

Schema 2 added fields; it removed none. These two files prove that:

- a version 1 configuration still loads, and the fields schema 2 added take
  their documented defaults rather than failing the decode;
- a version 1 run record still renders and still compares, so evidence
  gathered before the change is not orphaned.

Do not regenerate these. Their value is that they predate the change.
