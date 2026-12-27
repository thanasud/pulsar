package com.noop.push

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.RequestBody
import okio.Buffer
import okio.BufferedSink
import okio.GzipSink
import okio.buffer
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Android's HTTP for the self-hosted push: no redirects, no logging, bounded reads. The core
 * (`CorePushBridge`) says what to send where and reads every answer; this class only adds the bearer token,
 * which never reaches the core, compresses batch bodies, and turns a socket failure into a safe category.
 */
internal class PushHttpTransport(
    private val bearerToken: String,
    private val client: OkHttpClient = defaultClient(),
) {
    /** A GET (capabilities, inbox). Reads at most [maxBytes] + 1 bytes, so the core can tell an oversized answer. */
    suspend fun get(url: String, headers: Map<String, String>, maxBytes: Int): CorePushBridge.Answer =
        answer(maxBytes) {
            Request.Builder().url(url).withHeaders(headers).get().build()
        }

    /**
     * A batch POST, gzip first. Protocol 1.0 allowed identity requests: a definitive 415 is the only signal
     * that permits one more attempt with the exact same decoded entity, uncompressed.
     */
    suspend fun postBatch(url: String, headers: Map<String, String>, body: ByteArray): CorePushBridge.Answer {
        val compressed = answer(MAX_ACK_BYTES) {
            Request.Builder().url(url).withHeaders(headers).header("Content-Encoding", "gzip")
                .post(FixedRequestBody(gzip(body), NDJSON)).build()
        }
        if ((compressed as? CorePushBridge.Answer.Response)?.status != 415) return compressed
        return answer(MAX_ACK_BYTES) {
            Request.Builder().url(url).withHeaders(headers).post(FixedRequestBody(body, NDJSON)).build()
        }
    }

    /** A small JSON POST (the inbox acknowledgement), uncompressed. */
    suspend fun postJson(url: String, headers: Map<String, String>, body: ByteArray): CorePushBridge.Answer =
        answer(MAX_ACK_BYTES) {
            Request.Builder().url(url).withHeaders(headers).post(FixedRequestBody(body, JSON)).build()
        }

    private fun Request.Builder.withHeaders(headers: Map<String, String>): Request.Builder = apply {
        headers.forEach { (name, value) -> header(name, value) }
        header("Authorization", "Bearer $bearerToken")
    }

    private suspend fun answer(maxBytes: Int, build: () -> Request): CorePushBridge.Answer = try {
        client.newCall(build()).await().use { response ->
            val bytes = response.body?.byteStream()?.use { input ->
                val bounded = ByteArray(maxBytes + 1)
                var total = 0
                while (total < bounded.size) {
                    val read = input.read(bounded, total, bounded.size - total)
                    if (read < 0) break
                    total += read
                }
                bounded.copyOf(total)
            } ?: ByteArray(0)
            CorePushBridge.Answer.Response(response.code, bytes)
        }
    } catch (cancelled: kotlinx.coroutines.CancellationException) {
        throw cancelled
    } catch (failure: PushTransportException) {
        CorePushBridge.Answer.Failed(failure.failure)
    } catch (io: IOException) {
        CorePushBridge.Answer.Failed(classifyPushTransportFailure(io))
    } catch (_: IllegalArgumentException) {
        // OkHttp refuses a URL or header it cannot send; the destination was validated, so this is local.
        CorePushBridge.Answer.Failed(PushFailure(PushFailureCode.LOCAL_DATA))
    } catch (_: IllegalStateException) {
        CorePushBridge.Answer.Failed(PushFailure(PushFailureCode.LOCAL_DATA))
    }

    /** Cancelling WorkManager cancels the active socket instead of waiting for the blocking timeout. */
    @OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun Call.await(): Response = suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation { cancel() }
        enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                if (continuation.isActive) {
                    continuation.resume(response) { response.close() }
                } else {
                    response.close()
                }
            }
        })
    }

    companion object {
        /** The protocol's bounds (`PushProtocol.swift`); the core checks them again on what it receives. */
        const val MAX_BODY_BYTES = 4 * 1024 * 1024
        const val MAX_WIRE_BODY_BYTES = MAX_BODY_BYTES + 64 * 1024
        const val MAX_ACK_BYTES = 16 * 1024
        const val MAX_INBOX_BYTES = 256 * 1024
        private val NDJSON = "application/x-ndjson; charset=utf-8".toMediaType()
        private val JSON = "application/json; charset=utf-8".toMediaType()
        internal fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .callTimeout(15, TimeUnit.SECONDS)
            .build()

        /** Compresses only the already bounded decoded entity and rejects unexpected wire expansion. */
        internal fun gzip(decoded: ByteArray): ByteArray {
            require(decoded.size <= MAX_BODY_BYTES) { "decoded push body exceeds limit" }
            val buffer = Buffer()
            GzipSink(buffer).buffer().use { it.write(decoded) }
            check(buffer.size <= MAX_WIRE_BODY_BYTES) { "gzip push body exceeds wire limit" }
            return buffer.readByteArray()
        }

        private class FixedRequestBody(private val bytes: ByteArray, private val type: MediaType) : RequestBody() {
            override fun contentType() = type
            override fun contentLength(): Long = bytes.size.toLong()
            override fun writeTo(sink: BufferedSink) {
                sink.write(bytes)
            }
        }
    }
}
