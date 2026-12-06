package com.example.sessions

import androidx.biometric.BiometricManager
import androidx.credentials.CredentialManager
import androidx.health.connect.client.HealthConnectClient
import androidx.work.CoroutineWorker
import androidx.work.WorkManager

/// What a sync decided, so a retry cannot duplicate a write and a cancelled
/// worker cannot commit one.
///
/// This fixture exists so that APEX has a repository declaring real Android
/// capabilities to detect. Nothing here is compiled or run: the file is read as
/// text.
sealed interface SyncOutcome {
    data class Committed(val checkpoint: String, val writtenRecords: Int) : SyncOutcome
    data class Deferred(val reason: String) : SyncOutcome
    data class Refused(val reason: String) : SyncOutcome
}

class SessionSync(
    private val health: HealthConnectClient,
    private val signedInAccountId: String?,
) {
    fun decide(enqueuedForAccountId: String, isStopped: Boolean): SyncOutcome {
        if (isStopped) {
            return SyncOutcome.Deferred("the worker was stopped before anything was written")
        }
        val account = signedInAccountId
            ?: return SyncOutcome.Refused("no session: a worker may not write on nobody's behalf")
        if (account != enqueuedForAccountId) {
            return SyncOutcome.Refused("the account switched while this work was queued")
        }
        return SyncOutcome.Committed(checkpoint = "$account:latest", writtenRecords = 0)
    }
}
