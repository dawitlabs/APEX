// UNCOMPILED AND UNEXECUTED on the host that produced this repository.
//
// There is no kotlinc, no Gradle, no Android SDK and no JVM here. Read
// Documentation/decisions/0010-kotlin-toolchain-strategy.md before describing
// this file as anything stronger than a reference sketch: it has never been
// built and may not compile as written.
//
// It shows where each trace event belongs in Compose's pointer input and
// ExoPlayer's listener, and it writes the same schema-1 document the Swift
// producer writes. Nothing here is a device measurement.

package com.example.apexinstrumentation

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.media3.common.Player
import java.io.File
import java.util.UUID

/**
 * The minimum producer: a list of events and one write at the end.
 *
 * No dependency on APEX, no network, no SDK. The trace format is in
 * Documentation/experience/interaction-evidence.md and emitting it needs
 * nothing but string building, which is what this does rather than pulling in
 * a JSON library.
 */
class TraceRecorder(
    private val traceId: String = "android-" + UUID.randomUUID(),
    private val producerName: String = "example-compose-instrumentation",
) {
    private data class Event(
        val id: String,
        val kind: String,
        val timestampNanoseconds: Long,
        val sequence: Int,
        val interactionId: String? = null,
        val operationId: String? = null,
        val resourceId: String? = null,
        val generation: Int? = null,
        val phase: String? = null,
    )

    private val events = mutableListOf<Event>()

    /**
     * System.nanoTime() is monotonic, so the clock is declared monotonic and
     * differences are durations. Its origin is arbitrary, which is what
     * epochDescription records. System.currentTimeMillis() is a wall clock and
     * would yield no durations at all.
     */
    private fun now(): Long = System.nanoTime()

    fun record(
        kind: String,
        interactionId: String? = null,
        operationId: String? = null,
        resourceId: String? = null,
        generation: Int? = null,
        phase: String? = null,
    ) {
        events += Event(
            id = "e" + (events.size + 1),
            kind = kind,
            timestampNanoseconds = now(),
            sequence = events.size + 1,
            interactionId = interactionId,
            operationId = operationId,
            resourceId = resourceId,
            generation = generation,
            phase = phase,
        )
    }

    /**
     * Writes schema version 1. declaredProvenance is "recorded" because the
     * application watched itself; APEX will still reason with "imported",
     * because it read a file rather than instrumenting anything.
     */
    fun writeTo(file: File, scenarioId: String, contractId: String) {
        fun quoted(value: String?) = if (value == null) "null" else "\"$value\""
        val body = events.joinToString(",\n") { event ->
            """      {
        "id": "${event.id}",
        "kind": "${event.kind}",
        "timestampNanoseconds": ${event.timestampNanoseconds},
        "clockID": "monotonic",
        "sequence": ${event.sequence},
        "interactionID": ${quoted(event.interactionId)},
        "operationID": ${quoted(event.operationId)},
        "resourceID": ${quoted(event.resourceId)},
        "generation": ${event.generation ?: "null"},
        "phase": ${quoted(event.phase)}
      }"""
        }
        file.writeText(
            """{
  "schemaVersion": 1,
  "traceID": "$traceId",
  "producer": { "name": "$producerName", "version": "1.0.0" },
  "declaredProvenance": "recorded",
  "scenarios": [
    {
      "scenarioID": "$scenarioId",
      "contractID": "$contractId",
      "clocks": [
        { "id": "monotonic", "kind": "monotonic",
          "epochDescription": "System.nanoTime, an arbitrary origin" }
      ],
      "events": [
$body
      ]
    }
  ]
}
"""
        )
    }
}

/**
 * One interactionId per gesture, stable across every drag update. A fresh id
 * per update makes every gesture look like one that never terminated.
 *
 * onDragCancel records cancellation as cancellation. Mapping it to a failure
 * would report ordinary use as defective.
 */
fun Modifier.instrumentedDrag(recorder: TraceRecorder): Modifier = pointerInput(Unit) {
    var interactionId: String? = null
    detectDragGestures(
        onDragStart = {
            interactionId = UUID.randomUUID().toString()
            recorder.record("interaction.started", interactionId = interactionId, phase = "began")
        },
        onDrag = { _, _ ->
            recorder.record("interaction.updated", interactionId = interactionId, phase = "changed")
        },
        onDragEnd = {
            recorder.record("interaction.committed", interactionId = interactionId, phase = "ended")
            interactionId = null
        },
        onDragCancel = {
            recorder.record(
                "interaction.cancelled", interactionId = interactionId, phase = "cancelled"
            )
            interactionId = null
        },
    )
}

/**
 * ExoPlayer's state machine maps onto the playback events directly, and the
 * one decision worth making is where playback.started goes: it divides initial
 * buffering from rebuffering, so emitting it late moves time from one figure
 * into the other. See Documentation/experience/media-playback.md.
 */
class PlaybackInstrumentation(
    private val recorder: TraceRecorder,
    private val resourceId: String,
    private val generation: Int,
) : Player.Listener {
    private var buffering = false
    private var started = false

    override fun onPlaybackStateChanged(state: Int) {
        when (state) {
            Player.STATE_BUFFERING -> if (!buffering) {
                buffering = true
                recorder.record("playback.buffering.started", resourceId = resourceId)
            }
            Player.STATE_READY -> {
                if (buffering) {
                    buffering = false
                    recorder.record("playback.buffering.ended", resourceId = resourceId)
                }
                // READY is a callback, not a displayed frame.
                recorder.record(
                    "playback.ready", resourceId = resourceId, generation = generation
                )
            }
            Player.STATE_ENDED -> recorder.record(
                "playback.completed", resourceId = resourceId, phase = "ended"
            )
        }
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        when {
            isPlaying && !started -> {
                started = true
                recorder.record(
                    "playback.started", resourceId = resourceId, generation = generation
                )
            }
            isPlaying -> recorder.record("playback.resumed", resourceId = resourceId)
            // A pause is in neither term of the rebuffering ratio: a user who
            // pauses for an hour has not experienced an hour of good playback.
            else -> recorder.record("playback.paused", resourceId = resourceId)
        }
    }
}
