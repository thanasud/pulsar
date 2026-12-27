package com.noop.ai

import android.content.Context
import com.noop.core.CoreCoach
import com.noop.core.SwiftCore

/**
 * Keeps the encrypted copy of the Sign in with ChatGPT credential ([AiKeyStore]) in step with the shared core.
 *
 * The core holds the sign-in in memory for this process and changes it on its own: every refresh rotates the
 * refresh token, and a sign-in OpenAI ended is forgotten there. Any coach call can trigger that, the notes pass or a
 * brief as much as a chat reply, so after each `coach.*` call this reads the core's change counter
 * (`ChatGPTAccount.revision`) and copies the credential only when it moved. The counter is read directly
 * ([SwiftCore.chatGptRevision]) and outside the lock: as a core operation it queued behind whatever the core was
 * computing, and every other coach call on Today waited for it in a row (seen on 2026-12-22 while the app opened). A copy that trailed by one refresh would
 * send a reused refresh token on the next start, which ends the sign-in.
 */
object ChatGptCredentialSync {
    @Volatile private var appContext: Context? = null
    /** The core's counter starts at 0 in every process, and only a change the core made moves it. */
    @Volatile private var seenRevision = 0

    fun install(context: Context) { appContext = context.applicationContext }

    fun afterCoachCall(op: String) {
        if (op == CREDENTIAL_OP) return
        val ctx = appContext ?: return
        if (SwiftCore.chatGptRevision() <= seenRevision) return
        // One reader at a time, read and write together, so two calls finishing side by side cannot store an
        // older credential after a newer one.
        synchronized(this) {
            val (revision, credential) = CoreCoach.chatGptCredential() ?: return
            if (revision <= seenRevision) return
            seenRevision = revision
            AiKeyStore.saveChatGpt(ctx, credential)
        }
    }

    internal const val CREDENTIAL_OP = "coach.chatgpt.credential"
}
