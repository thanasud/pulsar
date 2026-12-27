package com.noop.push

/**
 * Security boundary for the user-supplied destination. The rule itself lives in the shared core
 * (`PushEndpointPolicy.swift` in `Packages/StrandPush`, op `push.validate`) so the iPhone and Android accept and
 * refuse the same addresses: HTTPS always, HTTP only to a local or Tailnet address. Validation happens before DNS
 * or HTTP; without the core every destination is refused.
 */
object PushEndpointPolicy {
    data class ValidEndpoint(val url: String, val host: String)

    /**
     * Why a destination was refused. A code rather than a sentence: [validate] has no Context, and
     * the message is user-facing, so the wording is resolved against string resources at the call
     * site the same way [pushFailureMessage] resolves the transport failure taxonomy. The names are the
     * core's `PushEndpointPolicy.Problem` raw values.
     */
    enum class Problem {
        MALFORMED_URL,
        MISSING_SCHEME,
        UNSUPPORTED_SCHEME,
        USER_INFO_NOT_ALLOWED,
        FRAGMENT_NOT_ALLOWED,
        MISSING_HOST,
        INVALID_HOST,
        INVALID_PORT,
        HTTP_REQUIRES_LOCAL_ADDRESS,
    }

    sealed interface Result {
        data class Valid(val endpoint: ValidEndpoint) : Result
        data class Invalid(val problem: Problem) : Result
    }

    fun validate(raw: String): Result = CorePushBridge.validate(raw)
}
