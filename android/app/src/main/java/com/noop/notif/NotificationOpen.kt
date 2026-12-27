package com.noop.notif

import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * A tapped notification opens its page (2026-12-23), as on iPhone (`NavRouter.tappedNotification`): the launch intent
 * says what the notification was about, [accept] keeps it until the app's shell stands, also when the tap started the
 * app, and the shell asks the core for the page (`CoreMessages.route`, the table the message list reads too).
 * Analysis migration required: no.
 */
object NotificationOpen {
    private const val EXTRA_KIND = "noop.open.kind"
    private const val EXTRA_MESSAGE = "noop.open.message"
    private const val EXTRA_VOICE = "noop.open.voice"
    private const val EXTRA_IDENTIFIER = "noop.open.identifier"

    /** What was tapped: a message of the app's list ([kind], [messageId]), a [voice], or a notification that is
     *  neither, by its [identifier]. */
    data class Tap(val kind: String?, val messageId: String?, val voice: String?, val identifier: String?)

    /** The tap waiting for the shell, null once its page is open. */
    val pending = MutableStateFlow<Tap?>(null)

    @Volatile private var lastTapAt = 0L

    /** Whether the app was just opened through a notification: what opens by itself (yesterday's journal, a letter)
     *  waits for the next time then. */
    fun openedJustNow(now: Long = System.currentTimeMillis()): Boolean = now - lastTapAt < 15_000

    fun accept(intent: Intent?) {
        if (intent == null) return
        val tap = Tap(intent.getStringExtra(EXTRA_KIND), intent.getStringExtra(EXTRA_MESSAGE),
                      intent.getStringExtra(EXTRA_VOICE), intent.getStringExtra(EXTRA_IDENTIFIER))
        if (tap.kind == null && tap.voice == null && tap.identifier == null) return
        listOf(EXTRA_KIND, EXTRA_MESSAGE, EXTRA_VOICE, EXTRA_IDENTIFIER).forEach(intent::removeExtra)
        // The recent apps list starts a closed app with the intent that opened it last: that is no new tap.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        lastTapAt = System.currentTimeMillis()
        pending.value = tap
    }

    // Each kind of notification gets its own address: two pending intents that differ only in their extras are one to
    // the system, and the second would take the first one's page.
    private fun Intent.addressed(vararg path: String): Intent = setData(
        Uri.Builder().scheme("noop-open").authority("notification").apply { path.forEach { appendPath(it) } }.build())

    /** The launch intent of a message from the app's one list. */
    fun Intent.opensMessage(kind: String, messageId: String?): Intent =
        addressed("message", kind).putExtra(EXTRA_KIND, kind).putExtra(EXTRA_MESSAGE, messageId)

    /** The launch intent of a notification that speaks for [voice] (`NotificationVoice`). */
    fun Intent.opensVoice(voice: String): Intent = addressed("voice", voice).putExtra(EXTRA_VOICE, voice)

    /** The launch intent of a notification that is no voice (the wake alarm). */
    fun Intent.opensIdentifier(identifier: String): Intent =
        addressed("identifier", identifier).putExtra(EXTRA_IDENTIFIER, identifier)
}
