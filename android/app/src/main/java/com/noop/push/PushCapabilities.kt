package com.noop.push

/**
 * What a receiver said it accepts, as the core read it (`push.capabilities`). The registry, the version
 * negotiation and the parsing are the core's (`Packages/StrandPush`); this is only the answer for the screen.
 */
data class PushCapabilities(
    val wireNames: List<String>,
    val protocolVersion: String,
    val receiverStateId: String,
    /** How many streams the negotiated protocol version offers, for "N of M". */
    val offeredCount: Int,
) {
    val isEmpty: Boolean get() = wireNames.isEmpty()
}

/** The explicit "Test connection": one authenticated GET, read by the core; never posts health data. */
internal class PushConnectionTester(
    private val transportFactory: (String) -> PushHttpTransport = { token -> PushHttpTransport(token) },
) {
    suspend fun test(endpoint: PushEndpointPolicy.ValidEndpoint, token: String): PushCapabilitiesResult {
        val request = CorePushBridge.capabilitiesRequest(endpoint.url) ?: return unavailable()
        val answer = try {
            transportFactory(token).get(request.url, request.headers, PushHttpTransport.MAX_ACK_BYTES)
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        }
        return CorePushBridge.capabilities(answer)
    }

    private fun unavailable(): PushCapabilitiesResult {
        val failure = PushFailure(PushFailureCode.LOCAL_DATABASE)
        return PushCapabilitiesResult.Rejected(failure.safeCode, true, failure)
    }
}

internal fun canStartPushConnectionTest(
    networkAvailable: Boolean,
    endpointValid: Boolean,
    tokenAvailable: Boolean,
): Boolean = networkAvailable && endpointValid && tokenAvailable

sealed interface PushCapabilitiesResult {
    data class Available(val capabilities: PushCapabilities) : PushCapabilitiesResult
    data class Rejected(
        val reason: String,
        val retryable: Boolean,
        val failure: PushFailure? = null,
    ) : PushCapabilitiesResult
}
