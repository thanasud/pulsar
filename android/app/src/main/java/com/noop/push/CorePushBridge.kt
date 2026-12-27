package com.noop.push

import com.noop.core.SwiftCore
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * The self-hosted push's logic lives in the shared core (`Packages/StrandPush`, `CorePush` in NoopCoreJNI) since
 * 2026-12-16 (`docs/AGENT_BRIDGE.md`): the stream registry, NDJSON encoding, cursors, day hashes,
 * acknowledgement checks, the endpoint policy and the cycle bookkeeping. This object only carries the `push.*`
 * operations across JNI. The bearer token never crosses: [PushHttpTransport] adds it to the headers given here.
 */
internal object CorePushBridge {
    /** What came back for one request, or why nothing did. */
    sealed interface Answer {
        data class Response(val status: Int, val body: ByteArray) : Answer
        data class Failed(val failure: PushFailure) : Answer
    }

    data class Request(val url: String, val headers: Map<String, String>)

    /** How a run left the cycle, as the core settled it. */
    sealed interface Outcome {
        data object Complete : Outcome
        data object Continuing : Outcome
        data class Retry(val failure: PushFailure) : Outcome
        data class Terminal(val failure: PushFailure) : Outcome
    }

    sealed interface Start {
        data class Session(val id: String, val streams: List<String>, val protocolVersion: String, val offered: Int) : Start
        data class Settled(val outcome: Outcome) : Start
    }

    sealed interface Next {
        data class Batch(val body: ByteArray, val stream: String, val headers: Map<String, String>) : Next
        data class Finished(val outcome: Outcome, val acceptedBatches: Int, val acceptedRecords: Long) : Next
    }

    data class InboxRequest(val url: String, val headers: Map<String, String>,
                            val ackUrl: String, val ackHeaders: Map<String, String>)

    data class InboxReport(val outcome: String, val handedOver: Int, val discarded: Int, val ack: ByteArray?,
                           val log: List<String>)

    private fun call(op: String, args: JSONObject): JSONObject? {
        if (!SwiftCore.available) return null
        val answer = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { JSONObject(answer) }.getOrNull()?.takeUnless { it.has("error") }
    }

    private fun JSONObject.headers(name: String): Map<String, String> {
        val o = optJSONObject(name) ?: return emptyMap()
        return o.keys().asSequence().associateWith { o.getString(it) }
    }

    private fun JSONObject.putAnswer(answer: Answer): JSONObject = when (answer) {
        is Answer.Failed -> put("failure", answer.failure.code.name)
        is Answer.Response -> put("status", answer.status).put("body", Base64.getEncoder().encodeToString(answer.body))
    }

    fun failure(o: JSONObject?): PushFailure {
        val code = o?.optString("code")?.let { name -> PushFailureCode.entries.firstOrNull { it.name == name } }
            ?: PushFailureCode.NETWORK_IO
        val status = o?.takeIf { it.has("httpStatus") && !it.isNull("httpStatus") }?.optInt("httpStatus")
        val receiver = o?.takeIf { it.has("receiverCode") && !it.isNull("receiverCode") }?.optString("receiverCode")
        return PushFailure(code, status, receiver)
    }

    private fun outcome(o: JSONObject?): Outcome = when (o?.optString("state")) {
        "complete" -> Outcome.Complete
        "continuing" -> Outcome.Continuing
        "retry" -> Outcome.Retry(failure(o?.optJSONObject("failure")))
        else -> Outcome.Terminal(failure(o?.optJSONObject("failure")))
    }

    private fun strings(a: JSONArray?): List<String> = (0 until (a?.length() ?: 0)).map { a!!.getString(it) }

    // MARK: endpoint

    /** The core's endpoint policy; without the core every destination is refused. */
    fun validate(raw: String): PushEndpointPolicy.Result {
        val o = call("push.validate", JSONObject().put("url", raw))
            ?: return PushEndpointPolicy.Result.Invalid(PushEndpointPolicy.Problem.MALFORMED_URL)
        if (o.optBoolean("valid")) {
            val url = o.getString("url")
            val host = runCatching { java.net.URI(url).host?.removePrefix("[")?.removeSuffix("]") }.getOrNull().orEmpty()
            return PushEndpointPolicy.Result.Valid(PushEndpointPolicy.ValidEndpoint(url, host))
        }
        val problem = PushEndpointPolicy.Problem.entries.firstOrNull { it.name == o.optString("problem") }
            ?: PushEndpointPolicy.Problem.MALFORMED_URL
        return PushEndpointPolicy.Result.Invalid(problem)
    }

    // MARK: run

    fun capabilitiesRequest(url: String): Request? =
        call("push.capabilitiesRequest", JSONObject().put("url", url))?.let { Request(it.getString("url"), it.headers("headers")) }

    fun capabilities(answer: Answer): PushCapabilitiesResult {
        val o = call("push.capabilities", JSONObject().putAnswer(answer))
            ?: return PushFailure(PushFailureCode.LOCAL_DATABASE).let { PushCapabilitiesResult.Rejected(it.safeCode, true, it) }
        if (!o.optBoolean("ok")) {
            val f = o.optJSONObject("failure")
            val failure = failure(f)
            return PushCapabilitiesResult.Rejected(failure.safeCode, f?.optBoolean("retryable") == true, failure)
        }
        return PushCapabilitiesResult.Available(PushCapabilities(
            wireNames = strings(o.optJSONArray("streams")),
            protocolVersion = o.getString("protocolVersion"),
            receiverStateId = o.getString("receiverStateId"),
            offeredCount = o.optInt("offered"),
        ))
    }

    /**
     * [food] is the profile the Food page scores a day with (`sex`, `dietForm`, optional `goalKcal`), for the
     * `foodScore` stream; the core works the day notes out itself.
     */
    fun start(url: String, sourceId: String, answer: Answer, today: String, timeZone: String, maxDevices: Int,
              food: JSONObject? = null): Start {
        val args = JSONObject().put("url", url).put("sourceId", sourceId).putAnswer(answer)
            .put("today", today).put("timeZone", timeZone).put("maxDevices", maxDevices)
        food?.let { args.put("food", it) }
        val o = call("push.start", args)
            ?: return Start.Settled(Outcome.Retry(PushFailure(PushFailureCode.LOCAL_DATABASE)))
        o.optJSONObject("settled")?.let { return Start.Settled(outcome(it)) }
        return Start.Session(o.getString("session"), strings(o.optJSONArray("streams")), o.optString("protocolVersion"),
                             o.optInt("offered"))
    }

    fun next(session: String): Next {
        val o = call("push.next", JSONObject().put("session", session))
            ?: return Next.Finished(Outcome.Retry(PushFailure(PushFailureCode.LOCAL_DATABASE)), 0, 0)
        o.optJSONObject("batch")?.let { batch ->
            return Next.Batch(Base64.getDecoder().decode(batch.getString("body")), batch.getString("stream"),
                              batch.headers("headers"))
        }
        val finished = o.optJSONObject("finished")
        return Next.Finished(outcome(finished?.optJSONObject("outcome")), finished?.optInt("acceptedBatches") ?: 0,
                             finished?.optLong("acceptedRecords") ?: 0L)
    }

    fun deliver(session: String, answer: Answer) {
        call("push.deliver", JSONObject().put("session", session).putAnswer(answer))
    }

    fun cancel(session: String) {
        call("push.cancel", JSONObject().put("session", session))
    }

    /** Hands the progress protocol 1.0 kept in Android's encrypted preferences to the core, once. */
    fun adoptLegacy(entries: Map<String, *>): Int? {
        val o = JSONObject()
        entries.forEach { (key, value) ->
            when (value) {
                is String -> o.put(key, value)
                is Long -> o.put(key, value)
                is Int -> o.put(key, value.toLong())
                is Set<*> -> o.put(key, JSONArray(value.filterIsInstance<String>()))
            }
        }
        return call("push.adoptLegacy", JSONObject().put("entries", o))?.optInt("adopted")
    }

    // MARK: inbox

    fun inboxRequest(url: String): InboxRequest? = call("push.inboxRequest", JSONObject().put("url", url))?.let {
        InboxRequest(it.getString("url"), it.headers("headers"), it.getString("ackUrl"), it.headers("ackHeaders"))
    }

    /** The food blocks the inbox accepted for the preview, oldest first; each is handed out once. */
    fun takeFoodBlocks(): List<String> = strings(call("push.inboxTake", JSONObject())?.optJSONArray("texts"))

    /** The food blocks waiting for the preview, oldest first, left in the core's queue until [foodBlockDone]. */
    fun peekFoodBlocks(): List<String> = strings(call("push.inboxPeek", JSONObject())?.optJSONArray("texts"))

    /** Takes one block off the core's queue once its preview closed. */
    fun foodBlockDone(text: String) {
        call("push.inboxDone", JSONObject().put("text", text))
    }

    fun inboxProcess(url: String, answer: Answer): InboxReport? =
        call("push.inboxProcess", JSONObject().put("url", url).putAnswer(answer))?.let { o ->
            InboxReport(
                outcome = o.optString("outcome"),
                handedOver = o.optInt("handedOver"),
                discarded = o.optInt("discarded"),
                ack = o.takeIf { !it.isNull("ack") }?.optString("ack")?.takeIf(String::isNotEmpty)
                    ?.let { Base64.getDecoder().decode(it) },
                log = strings(o.optJSONArray("log")),
            )
        }
}
