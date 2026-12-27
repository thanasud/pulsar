package com.noop.push

import java.net.UnknownHostException
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import okio.GzipSource
import okio.buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Android's half of the push since the protocol moved into the core (`Packages/StrandPush`): the transport
 * adds the token, compresses, never follows a redirect and bounds what it reads. Parsing the answers, the
 * registry and the retry rules are tested in the core (`PushProtocolTests`, `PushSessionTests`).
 */
class PushHttpTransportPolicyTest {
    private val url = "https://receiver.example/push"

    private fun respond(code: Int, body: ByteArray = ByteArray(0), seen: (okhttp3.Request) -> Unit = {}) =
        OkHttpClient.Builder().addInterceptor { chain ->
            seen(chain.request())
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(code).message("response").body(body.toResponseBody()).build()
        }.build()

    @Test fun dnsFailureReturnsAStructuredSafeCategory() = runBlocking {
        val client = OkHttpClient.Builder()
            .addInterceptor { throw UnknownHostException("canary-secret.example") }
            .build()

        val answer = PushHttpTransport("bearer-canary", client).get(url, emptyMap(), PushHttpTransport.MAX_ACK_BYTES)

        val failed = answer as CorePushBridge.Answer.Failed
        assertEquals(PushFailureCode.DNS_LOOKUP, failed.failure.code)
        assertFalse(failed.failure.safeCode.contains("canary", ignoreCase = true))
        assertFalse(failed.failure.safeCode.contains("receiver.example", ignoreCase = true))
    }

    @Test fun explicitConnectionTestIsGatedByNetworkPolicyBeforeAnyTransportIsCreated() {
        assertFalse(canStartPushConnectionTest(networkAvailable = false, endpointValid = true, tokenAvailable = true))
        assertFalse(canStartPushConnectionTest(networkAvailable = true, endpointValid = false, tokenAvailable = true))
        assertFalse(canStartPushConnectionTest(networkAvailable = true, endpointValid = true, tokenAvailable = false))
        assertTrue(canStartPushConnectionTest(networkAvailable = true, endpointValid = true, tokenAvailable = true))
    }

    @Test fun theTokenIsAddedHereAndTheCoreHeadersAreKept() = runBlocking {
        var method = ""
        var authorization: String? = null
        var acceptedVersions: String? = null
        val client = respond(200) { request ->
            method = request.method
            authorization = request.header("Authorization")
            acceptedVersions = request.header("NOOP-Push-Accept-Version")
        }

        PushHttpTransport("secret", client)
            .get(url, mapOf("NOOP-Push-Accept-Version" to "1.1,1.0", "Authorization" to "Bearer forged"), 1024)

        assertEquals("GET", method)
        assertEquals("Bearer secret", authorization)
        assertEquals("1.1,1.0", acceptedVersions)
    }

    @Test fun gzipEncodingIsDeterministicAndBounded() {
        val decoded = ByteArray(PushHttpTransport.MAX_BODY_BYTES) { index -> (index * 31).toByte() }

        val first = PushHttpTransport.gzip(decoded)
        val retry = PushHttpTransport.gzip(decoded)

        assertTrue(first.size <= PushHttpTransport.MAX_WIRE_BODY_BYTES)
        assertTrue(first.contentEquals(retry))
    }

    @Test fun redirectsAreDisabledInBothDirections() {
        val client = PushHttpTransport.defaultClient()
        assertFalse(client.followRedirects)
        assertFalse(client.followSslRedirects)
    }

    @Test fun definitiveUnsupportedMediaTypeRetriesSameEntityOnceAsIdentity() = runBlocking {
        val encodings = mutableListOf<String?>()
        val decodedBodies = mutableListOf<ByteArray>()
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val encoding = chain.request().header("Content-Encoding")
            encodings += encoding
            val wire = Buffer().also { chain.request().body!!.writeTo(it) }
            decodedBodies += if (encoding == "gzip") {
                GzipSource(wire).buffer().use { it.readByteArray() }
            } else {
                wire.readByteArray()
            }
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(if (encoding == "gzip") 415 else 200).message("response")
                .body(ByteArray(0).toResponseBody()).build()
        }.build()

        val answer = PushHttpTransport("secret", client).postBatch(url, emptyMap(), "{}\n".toByteArray())

        assertEquals(200, (answer as CorePushBridge.Answer.Response).status)
        assertEquals(listOf("gzip", null), encodings)
        assertEquals(2, decodedBodies.size)
        assertTrue(decodedBodies[0].contentEquals(decodedBodies[1]))
    }

    @Test fun fallbackIsNotUsedForTransientErrors() = runBlocking {
        var calls = 0
        val client = respond(500) { calls++ }

        val answer = PushHttpTransport("secret", client).postBatch(url, emptyMap(), "{}\n".toByteArray())

        assertEquals(500, (answer as CorePushBridge.Answer.Response).status)
        assertEquals(1, calls)
    }

    @Test fun redirectIsReturnedWithoutFollowingAndAuthorizationIsHeaderOnly() = runBlocking {
        var calls = 0
        var authorization: String? = null
        var contentEncoding: String? = null
        var contentType: String? = null
        var sentBody = ""
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            calls++
            authorization = chain.request().header("Authorization")
            contentEncoding = chain.request().header("Content-Encoding")
            contentType = chain.request().body!!.contentType().toString()
            sentBody = chain.request().body!!.let { body ->
                val buffer = Buffer()
                body.writeTo(buffer)
                GzipSource(buffer).buffer().use { it.readUtf8() }
            }
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(307).message("redirect").header("Location", "https://elsewhere.example/steal")
                .body(ByteArray(0).toResponseBody()).build()
        }.build()

        val answer = PushHttpTransport("top-secret", client).postBatch(url, emptyMap(), "{}\n".toByteArray())

        assertEquals(307, (answer as CorePushBridge.Answer.Response).status)
        assertEquals(1, calls)
        assertEquals("Bearer top-secret", authorization)
        assertEquals("gzip", contentEncoding)
        assertEquals("application/x-ndjson; charset=utf-8", contentType)
        assertEquals("{}\n", sentBody)
        assertFalse(sentBody.contains("top-secret"))
    }

    @Test fun responseReadIsBoundedForAckAndErrorBodies() = runBlocking {
        val oversized = ByteArray(PushHttpTransport.MAX_ACK_BYTES + 500) { 'x'.code.toByte() }

        val answer = PushHttpTransport("secret", respond(500, oversized)).postBatch(url, emptyMap(), "{}\n".toByteArray())

        assertEquals(PushHttpTransport.MAX_ACK_BYTES + 1, (answer as CorePushBridge.Answer.Response).body.size)
    }

    @Test fun inboxReadIsBoundedByItsOwnLimit() = runBlocking {
        val oversized = ByteArray(PushHttpTransport.MAX_INBOX_BYTES + 500) { 'x'.code.toByte() }

        val answer = PushHttpTransport("secret", respond(200, oversized))
            .get("$url/inbox", emptyMap(), PushHttpTransport.MAX_INBOX_BYTES)

        assertEquals(PushHttpTransport.MAX_INBOX_BYTES + 1, (answer as CorePushBridge.Answer.Response).body.size)
    }
}
