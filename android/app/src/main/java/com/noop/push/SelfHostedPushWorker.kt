package com.noop.push

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.work.CoroutineWorker
import androidx.work.ListenableWorker
import androidx.work.WorkerParameters
import com.noop.R
import com.noop.core.CoreShadow
import com.noop.data.SecurePrefs
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.CancellationException

internal const val PUSH_MAX_ATTEMPTS = 32
internal fun shouldRetryPush(runAttemptCount: Int): Boolean = runAttemptCount + 1 < PUSH_MAX_ATTEMPTS
internal fun resultAfterScheduledContinuation(
    current: ListenableWorker.Result,
    scheduled: Boolean,
): ListenableWorker.Result = if (scheduled) ListenableWorker.Result.success() else current
internal fun successorOwnsEnqueueFailure(currentRequestCouldReserve: Boolean): Boolean =
    !currentRequestCouldReserve
internal fun shouldScheduleLatePendingSuccessor(willRetry: Boolean, settlementPending: Boolean): Boolean =
    !willRetry && settlementPending
internal fun isPushNetworkAvailable(
    wifiOnly: Boolean,
    isConnected: Boolean,
    isWifi: Boolean,
    isUnmetered: Boolean,
): Boolean = isConnected && (!wifiOnly || (isWifi && isUnmetered))
internal fun isPushNetworkAvailable(context: Context, wifiOnly: Boolean): Boolean {
    val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return false
    val network = connectivity.activeNetwork ?: return false
    val capabilities = connectivity.getNetworkCapabilities(network) ?: return false
    return isPushNetworkAvailable(
        wifiOnly = wifiOnly,
        isConnected = true,
        isWifi = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI),
        isUnmetered = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED),
    )
}

/** One bounded coordinator run. Unique WorkManager work and the trigger lease keep it serial. */
class SelfHostedPushWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {
    private data class Decision(
        val result: Result,
        val willRetry: Boolean,
        val continueNormally: Boolean = false,
        val status: Status = Status.NONE,
        val message: String? = null,
    )

    private data class ExecutionOutcome(
        val state: Execution,
        val failure: PushFailure? = null,
    )

    private enum class Execution {
        COMPLETE,
        CONTINUE,
        RETRY_FAILURE,
        TERMINAL_FAILURE,
    }
    private enum class Status { NONE, SUCCESS, CONTINUING, RETRYING, FAILED }

    override suspend fun doWork(): Result {
        val settings = SelfHostedPushSettings.from(applicationContext)
        // A stale request after disable exits before lease writes, network checks, Keystore, Room, or HTTP.
        val requestId = id.toString()
        if (settings.enabledEndpoint() == null) {
            PushRunSignal.releaseReservation(applicationContext, requestId)
            return Result.success()
        }
        var ownerFinished = false
        try {
            PushRunSignal.begin(applicationContext, requestId)
            settings.recordRunning()
            var execution = ExecutionOutcome(Execution.COMPLETE)
            var decision = try {
                when (val outcome = PushWorkerGate.run(
                    enabledEndpoint = settings::enabledEndpoint,
                    networkAvailable = {
                        isPushNetworkAvailable(applicationContext, wifiOnly = settings.wifiOnly())
                    },
                    token = settings::token,
                    execute = { endpoint, token ->
                        execution = executeOnce(settings, endpoint, token)
                        execution.state == Execution.RETRY_FAILURE
                    },
                )) {
                    PushWorkerGate.Outcome.DisabledOrInvalid -> Decision(Result.success(), false)
                    PushWorkerGate.Outcome.MissingToken -> Decision(
                        Result.failure(), false, status = Status.FAILED,
                        message = applicationContext.getString(R.string.push_error_missing_token),
                    )
                    PushWorkerGate.Outcome.NetworkUnavailable -> retryOrStop(
                        applicationContext.getString(R.string.push_error_network),
                    )
                    is PushWorkerGate.Outcome.Executed -> when {
                        outcome.retry -> retryOrStop(failureMessage(execution.failure))
                        execution.state == Execution.CONTINUE -> Decision(
                            Result.success(), false, continueNormally = true, status = Status.CONTINUING,
                        )
                        execution.state == Execution.TERMINAL_FAILURE -> Decision(
                            Result.failure(), false, status = Status.FAILED,
                            message = failureMessage(execution.failure),
                        )
                        else -> Decision(Result.success(), false, status = Status.SUCCESS)
                    }
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Throwable) {
                // Deliberately generic: exception strings from TLS/HTTP stacks may include destination data.
                retryOrStop(applicationContext.getString(R.string.push_error_start))
            }
            val settlement = PushRunSignal.settle(
                applicationContext, requestId, willRetry = decision.willRetry,
            ) { pending -> recordSettledStatus(settings, decision, pending) }
            ownerFinished = true
            // Healthy pagination/device rotation is a fresh successful work item. This deliberately
            // avoids WorkManager retry/backoff, which is reserved for real network/HTTP failures.
            val needsContinuation = !decision.willRetry && (decision.continueNormally || settlement.pending)
            if (needsContinuation && !SelfHostedPushScheduler.enqueueContinuation(applicationContext)) {
                // The append Operation itself failed asynchronously. Re-arm THIS WorkRequest so
                // WorkManager's bounded runAttemptCount/backoff handles the infrastructure failure.
                val enqueueRetry = retryOrStop(applicationContext.getString(R.string.push_error_queue))
                val currentCouldReserve = PushRunSignal.reserve(applicationContext, requestId)
                if (successorOwnsEnqueueFailure(currentCouldReserve)) {
                    // The preserved pending trigger already owns QUEUED work. Do not let this old
                    // failure (especially terminal attempt 31) overwrite its status or block it.
                    return Result.success()
                }
                PushRunSignal.begin(applicationContext, requestId)
                val enqueueFailureSettlement = PushRunSignal.settle(
                    applicationContext, requestId, willRetry = enqueueRetry.willRetry,
                ) { pending -> recordSettledStatus(settings, enqueueRetry, pending) }
                if (shouldScheduleLatePendingSuccessor(
                        enqueueRetry.willRetry,
                        enqueueFailureSettlement.pending,
                    )
                ) {
                    val scheduled = SelfHostedPushScheduler.enqueueContinuation(
                        applicationContext,
                        preserveTriggerOnFailure = true,
                    )
                    // A terminal attempt must succeed only when its APPEND prerequisite was actually
                    // installed (or another owner won inside enqueueContinuation). No retry reset.
                    return resultAfterScheduledContinuation(enqueueRetry.result, scheduled)
                }
                return enqueueRetry.result
            }
            // APPEND successors depend on this WorkSpec succeeding. A fresh pending trigger must not
            // be left BLOCKED behind a terminal failure from the snapshot that preceded that trigger.
            return resultAfterScheduledContinuation(decision.result, scheduled = needsContinuation)
        } finally {
            if (!ownerFinished) runCatching {
                PushRunSignal.finish(applicationContext, requestId, willRetry = false)
            }
        }
    }

    /**
     * One run, driven by the shared core (`CorePushBridge`, `docs/AGENT_BRIDGE.md`): the capability GET, then
     * batches until the core says the run is finished and how the cycle stands. Android sends what the core
     * built, adds the token and reports what came back; it decides nothing about streams, cursors or retries.
     */
    private suspend fun executeOnce(
        settings: SelfHostedPushSettings,
        endpoint: PushEndpointPolicy.ValidEndpoint,
        token: String,
    ): ExecutionOutcome {
        val sourceId = settings.sourceId()
        adoptLegacyProgressOnce(settings)
        val http = PushHttpTransport(token)
        val request = CorePushBridge.capabilitiesRequest(endpoint.url)
            ?: return ExecutionOutcome(Execution.RETRY_FAILURE, PushFailure(PushFailureCode.LOCAL_DATABASE))
        val capabilities = http.get(request.url, request.headers, PushHttpTransport.MAX_ACK_BYTES)
        // The store is opened only now, after the stale-work, endpoint, network-policy and token gates; the core
        // reads it only when the receiver advertised a stream.
        if (!CoreShadow.openStore(applicationContext)) {
            return ExecutionOutcome(Execution.RETRY_FAILURE, PushFailure(PushFailureCode.LOCAL_DATABASE))
        }
        val zone = ZoneId.systemDefault()
        val start = CorePushBridge.start(
            url = endpoint.url, sourceId = sourceId, answer = capabilities,
            today = LocalDate.now(zone).toString(), timeZone = zone.id, maxDevices = MAX_DEVICES_PER_RUN,
            food = foodScoreProfile(),
        )
        val outcome = when (start) {
            is CorePushBridge.Start.Settled -> start.outcome
            is CorePushBridge.Start.Session -> {
                runCatching { settings.recordCapabilities(endpoint, start.streams, start.offered) }
                drive(settings, endpoint, http, start.id)
            }
        }
        if (start is CorePushBridge.Start.Settled && outcome is CorePushBridge.Outcome.Complete) {
            // A receiver that accepts nothing is caught up; remember what it said for the screen.
            (CorePushBridge.capabilities(capabilities) as? PushCapabilitiesResult.Available)?.let {
                runCatching {
                    settings.recordCapabilities(endpoint, it.capabilities.wireNames, it.capabilities.offeredCount)
                }
            }
        }
        // The inbox has its own errors and its own switch, so a push that must retry does not hold it back.
        runInbox(settings, endpoint, http)
        FoodBlockPreviewHandOff.drain()
        return when (outcome) {
            CorePushBridge.Outcome.Complete -> ExecutionOutcome(Execution.COMPLETE)
            CorePushBridge.Outcome.Continuing -> ExecutionOutcome(Execution.CONTINUE)
            is CorePushBridge.Outcome.Retry -> ExecutionOutcome(Execution.RETRY_FAILURE, outcome.failure)
            is CorePushBridge.Outcome.Terminal -> ExecutionOutcome(Execution.TERMINAL_FAILURE, outcome.failure)
        }
    }

    private suspend fun drive(
        settings: SelfHostedPushSettings,
        endpoint: PushEndpointPolicy.ValidEndpoint,
        http: PushHttpTransport,
        session: String,
    ): CorePushBridge.Outcome {
        try {
            repeat(MAX_STEPS_PER_RUN) {
                when (val next = CorePushBridge.next(session)) {
                    is CorePushBridge.Next.Finished -> {
                        settings.recordAcceptedBatches(next.acceptedBatches, records = next.acceptedRecords)
                        return next.outcome
                    }
                    is CorePushBridge.Next.Batch -> {
                        // A destination edited mid-run must not receive the rest of a run meant for the old one.
                        if (settings.enabledEndpoint() != endpoint) throw CancellationException("push destination changed")
                        runCatching { settings.recordCurrentStream(next.stream) }
                        CorePushBridge.deliver(session, http.postBatch(endpoint.url, next.headers, next.body))
                    }
                }
            }
        } catch (cancelled: CancellationException) {
            CorePushBridge.cancel(session)
            throw cancelled
        }
        // The core bounds a run itself; this only stops a bridge that stopped answering "finished".
        CorePushBridge.cancel(session)
        return CorePushBridge.Outcome.Retry(PushFailure(PushFailureCode.LOCAL_DATABASE))
    }

    /**
     * The agent inbox (`docs/AGENT_BRIDGE.md`): only with its own switch on, only from this endpoint. The core
     * checks every item, hands food blocks to the preview queue and discards the rest; nothing reaches the diary
     * without the wearer confirming it there. A failure here never fails the push.
     */
    private suspend fun runInbox(
        settings: SelfHostedPushSettings,
        endpoint: PushEndpointPolicy.ValidEndpoint,
        http: PushHttpTransport,
    ) {
        if (!settings.inboxEnabled()) return
        try {
            val request = CorePushBridge.inboxRequest(endpoint.url) ?: return
            val answer = http.get(request.url, request.headers, PushHttpTransport.MAX_INBOX_BYTES)
            val report = CorePushBridge.inboxProcess(endpoint.url, answer) ?: return
            report.log.forEach { android.util.Log.i(TAG, it) }
            report.ack?.let { http.postJson(request.ackUrl, request.ackHeaders, it) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Throwable) {
            android.util.Log.i(TAG, "inbox round skipped")
        }
    }

    /** The profile the Food page scores a day with, for the `foodScore` stream (D6); the core does the rest. */
    private fun foodScoreProfile(): org.json.JSONObject? = runCatching {
        val food = org.json.JSONObject().put("sex", com.noop.ui.ProfileStore.from(applicationContext).sex)
        com.noop.core.CoreDietPlan.load(applicationContext)?.form?.let { food.put("dietForm", it) }
        food
    }.getOrNull()

    /** The progress protocol 1.0 kept in Android's encrypted preferences moves to the core once per install. */
    private fun adoptLegacyProgressOnce(settings: SelfHostedPushSettings) {
        if (settings.legacyProgressAdopted()) return
        val entries = runCatching {
            SecurePrefs.of(applicationContext, LEGACY_PROGRESS_PREFS).all
        }.getOrNull() ?: return
        if (CorePushBridge.adoptLegacy(entries) != null) settings.markLegacyProgressAdopted()
    }

    private fun retryOrStop(message: String): Decision =
        if (!shouldRetryPush(runAttemptCount)) {
            Decision(
                Result.failure(), false, status = Status.FAILED,
                message = applicationContext.getString(R.string.push_error_paused, message),
            )
        } else {
            Decision(
                Result.retry(), true, status = Status.RETRYING,
                message = applicationContext.getString(R.string.push_error_retrying, message),
            )
        }

    private fun failureMessage(failure: PushFailure?): String = pushFailureMessage(
        applicationContext,
        failure ?: PushFailure(PushFailureCode.NETWORK_IO),
    )

    private fun recordSettledStatus(
        settings: SelfHostedPushSettings,
        decision: Decision,
        pending: Boolean,
    ) {
        when {
            pending && !decision.willRetry -> settings.recordContinuation()
            decision.status == Status.SUCCESS -> settings.recordSuccess()
            decision.status == Status.CONTINUING -> settings.recordContinuation()
            decision.status == Status.RETRYING -> settings.recordRetrying(decision.message.orEmpty())
            decision.status == Status.FAILED -> settings.recordError(decision.message.orEmpty())
            else -> Unit
        }
    }

    private companion object {
        const val TAG = "SelfHostedPush"
        const val MAX_DEVICES_PER_RUN = 1
        const val MAX_STEPS_PER_RUN = 10_000
        const val LEGACY_PROGRESS_PREFS = "self_hosted_push_progress"
    }
}
