package com.noop.core

import android.content.Context
import com.noop.ai.AiProvider
import com.noop.ai.ChatMsg
import com.noop.ai.CustomAiAuthHeader
import org.json.JSONObject

/**
 * The shared coach in the Swift core (`CoreCoach.swift`, the Apple app's `AICoachEngine`): Android hands in its
 * settings and the key from its encrypted store, starts a reply, and reads the transcript back while it streams.
 * Blocking JNI calls; run them off the main thread.
 */
object CoreCoach {
    data class State(val messages: List<ChatMsg>, val sending: Boolean, val error: String?, val configured: Boolean,
                     val name: String = "", val recovery: String? = null, val retryAfter: Int? = null,
                     val canDeepen: Boolean = false, val chrome: Chrome = Chrome())

    /** What the chat shows around the turns: the plan dot, the consent hint, card follow-ups, receipt and action labels. */
    data class Chrome(
        val planWaiting: Int = 0, val planLabel: String = "", val dataConsent: Boolean = true,
        val consentOff: String = "", val turnOn: String = "", val cardSuggestions: List<String> = emptyList(),
        val receiptLabels: Map<String, String> = emptyMap(), val actionLabels: Map<String, String> = emptyMap(),
        /** The chat overhaul: waiting questions, the thinking line, and the open chat's own settings. */
        val queued: List<String> = emptyList(), val transcribing: Boolean = false, val thinkingLine: String? = null,
        val isPrivate: Boolean = false, val topic: String? = null, val chatVerbosity: String? = null,
        val acceptsPhotos: Boolean = false, val voiceMessages: Boolean = false,
        val topics: List<Pair<String, String>> = emptyList(), val verbosities: List<Pair<String, String>> = emptyList(),
        /** The new chat parts' words from the iOS catalogue (`chatWords` in the core), and the empty chat's greeting. */
        val words: Map<String, String> = emptyMap(), val greeting: String = "",
        val showSuggestions: Boolean = true,
        /** Under the thinking line: the memory is loading or still being built (iOS `chatStatusLine`). */
        val memoryLine: String? = null,
        /** What leaves the device with the next message: "photo", "voiceMessage", "dictation" (`CoachSendingText`). */
        val sendingHints: Map<String, String> = emptyMap(),
    ) {
        /** One of [words], or the English fallback while the core has not answered yet. */
        fun w(key: String, fallback: String = ""): String = words[key] ?: fallback
    }

    data class Settings(
        val provider: AiProvider, val model: String, val key: String, val consent: Boolean,
        val customBaseUrl: String, val customAuthHeader: CustomAiAuthHeader, val customConnected: Boolean,
    )

    /** Hands the settings and the key to the shared coach; true when it can reach the provider. */
    fun configure(context: Context, settings: Settings, dismissedWorkouts: List<String>): Boolean {
        // The cycle gate first, so the coach never reads the phase on a gate older than the wearer's last choice.
        CoreCycle.syncCoachGate(context)
        val args = JSONObject(CoreGoals.settings(context, dismissedWorkouts))
            .withCoach(settings)
            .put("enabled", com.noop.ui.NoopPrefs.coachEnabled(context))
            .put("hevyKey", CoreHevyImport.apiKey(context) ?: "")
            // The joint-pain reports, so the coach reads them as on iOS (the core keeps its own copy from here).
            // Always sent, "[]" when there are none, so a restore without them cannot leave the core's old copy.
            .put("jointPainReports", com.noop.ui.NoopPrefs.of(context).getString("training.jointPainReports", null) ?: "[]")
        return call("coach.configure", args.toString())?.optBoolean("configured") ?: false
    }

    /** Hands in the settings and key Android has stored, for a caller without the chat's view model (the brief). */
    suspend fun configureFromStores(context: Context): Boolean {
        val ctx = context.applicationContext
        val provider = com.noop.ai.AiKeyStore.readProvider(ctx)
        val settings = Settings(
            provider = provider, model = com.noop.ai.AiKeyStore.readModel(ctx, provider),
            key = com.noop.ai.AiKeyStore.read(ctx, provider).orEmpty(), consent = com.noop.ai.AiKeyStore.readConsent(ctx),
            customBaseUrl = com.noop.ai.AiKeyStore.readCustomBaseUrl(ctx),
            customAuthHeader = com.noop.ai.AiKeyStore.readCustomAuthHeader(ctx),
            customConnected = com.noop.ai.AiKeyStore.readCustomConnected(ctx),
        )
        return configure(ctx, settings, com.noop.ui.forge.dismissedTrainingWorkouts(ctx))
    }

    /**
     * The day's Momentum rows in the coach's own words (`MomentumWords` in the core), written once a day after the
     * feed was read. True when new words were stored, so the screen reads the feed again. Blocking for one model call.
     */
    suspend fun wordMomentum(context: Context): Boolean {
        if (!SwiftCore.available || !configureFromStores(context)) return false
        return call("coach.momentumWords", "{}")?.optBoolean("wrote") ?: false
    }

    /** The coach's words under today's advice [key] and the note they are, or null when there are none for it. */
    fun adviceWords(key: String): Pair<String, String>? {
        if (key.isEmpty()) return null
        val o = call("coach.adviceWords", JSONObject().put("key", key).toString()) ?: return null
        val text = o.optString("text"); val id = o.optString("messageId")
        return if (text.isEmpty() || id.isEmpty()) null else text to id
    }

    /** A Momentum row as the card "Ask coach" hands over (`MomentumCoachContext`): its title and summary. */
    fun momentumContext(m: CoreMomentum.Message): Pair<String, String>? {
        val args = JSONObject().put("kind", m.kind).put("tone", m.tone).put("headline", m.headline)
            .put("detail", m.detail).put("actionLine", m.actionLine).put("deltaText", m.deltaText)
            .put("progress", m.progress).put("progressLabel", m.progressLabel)
        val o = call("coach.momentumContext", args.toString()) ?: return null
        if (o.has("error")) return null
        return o.optString("title") to o.optString("summary")
    }

    /** The morning brief from the shared coach, or null when the core cannot write one (no store, no key, no consent). */
    suspend fun brief(context: Context): String? {
        if (!SwiftCore.available || !configureFromStores(context)) return null
        return call("coach.brief", "{}")?.optString("text")?.takeIf { it.isNotBlank() }
    }

    /** The morning suggestion on Today (`MorningSuggestionCard`), worded by the core; `kind` is hidden, generating, waiting or confirmWake. */
    data class Morning(
        val on: Boolean, val kind: String, val id: String?, val title: String?, val summary: String?, val rationale: String?,
        val wake: Long?, val wakeText: String?, val labels: Map<String, String>,
    )

    /**
     * Reads the card, or first applies [op] (`set` with [on], `decide` with [id] and [accept], `confirmWake`). With
     * [generate] the day's brief runs first, as opening Today does on iOS; that can take as long as a reply.
     */
    fun morning(effortScale: String, op: String? = null, generate: Boolean = false, on: Boolean? = null,
                id: String? = null, accept: Boolean? = null): Morning? {
        val args = JSONObject().put("effortScale", effortScale).put("generate", generate)
        on?.let { args.put("on", it) }; id?.let { args.put("id", it) }; accept?.let { args.put("accept", it) }
        val o = call(if (op == null) "coach.morning" else "coach.morning.$op", args.toString()) ?: return null
        if (!o.has("kind")) return null
        fun opt(k: String) = if (!o.has(k) || o.isNull(k)) null else o.optString(k).takeIf { it.isNotEmpty() }
        val l = o.optJSONObject("labels")
        return Morning(o.optBoolean("on"), o.getString("kind"), opt("id"), opt("title"), opt("summary"), opt("rationale"),
                       if (!o.has("wake") || o.isNull("wake")) null else o.getLong("wake"), opt("wakeText"),
                       l?.keys()?.asSequence()?.associateWith { l.getString(it) } ?: emptyMap())
    }

    fun send(text: String): Boolean = call("coach.send", JSONObject().put("text", text).toString())?.optBoolean("ok") ?: false

    /** Whether the coach can read a photo now (on, and a provider that reads images), as iOS's Log sheet asks. */
    fun acceptsPhotos(): Boolean = call("coach.acceptsPhotos", "{}")?.optBoolean("accepts") ?: false

    /** Sends one PNG (base64) with [question]; the reply lands in the chat. The photo is not kept. */
    fun sendPhoto(pngBase64: String, question: String): Boolean =
        call("coach.sendPhoto", JSONObject().put("image", pngBase64).put("question", question).toString())?.optBoolean("ok") ?: false

    fun state(): State? = call("coach.state", "{}")?.let(::parse)

    // MARK: Sign in with ChatGPT (`ChatGPTLoginFlow` in the core; [com.noop.ai.ChatGPTLogin] runs the listener)

    /** The authorize URL for an attempt whose loopback listener has [port], or null when the core is not up. */
    fun chatGptBegin(port: Int): String? =
        call("coach.chatgpt.begin", JSONObject().put("port", port).toString())?.optString("url")?.takeIf { it.isNotEmpty() }

    /** Whether a loopback request's [target] (path and query) is the attempt's callback. */
    fun chatGptIsCallback(target: String): Boolean =
        call("coach.chatgpt.isCallback", JSONObject().put("target", target).toString())?.optBoolean("callback") ?: false

    /** What the core made of the callback: the outcome and the page to answer the browser with. The credential
     *  itself reaches [com.noop.ai.AiKeyStore] through [com.noop.ai.ChatGptCredentialSync]. */
    data class ChatGptFinish(val outcome: String, val message: String, val page: String)

    fun chatGptFinish(target: String): ChatGptFinish {
        val o = call("coach.chatgpt.finish", JSONObject().put("target", target).toString())
            ?: return ChatGptFinish("failed", "", "")
        return ChatGptFinish(o.optString("outcome", "failed"), o.optString("message"), o.optString("page"))
    }

    /** "Signed in as …" for a stored [credential], as the core words it (`Credential.accountLabel`); null for none. */
    fun chatGptAccount(credential: String): String? =
        call("coach.chatgpt.account", JSONObject().put("credential", credential).toString())
            ?.optString("account")?.takeIf { it.isNotEmpty() }

    /** The core's sign-in and how often this process changed it; see [com.noop.ai.ChatGptCredentialSync]. */
    fun chatGptCredential(): Pair<Int, String>? =
        call("coach.chatgpt.credential", "{}")?.let { it.optInt("revision") to it.optString("credential") }

    fun chatGptCancel() { call("coach.chatgpt.cancel", "{}") }

    /** Revokes the sign-in at OpenAI and forgets the core's copy. */
    fun chatGptSignOut() { call("coach.chatgpt.signOut", "{}") }

    private fun JSONObject.withCoach(settings: Settings) = this
        .put("provider", providerId(settings.provider)).put("model", settings.model).put("key", settings.key)
        .put("consent", settings.consent).put("customBaseUrl", settings.customBaseUrl)
        .put("customAuthHeader", if (settings.customAuthHeader == CustomAiAuthHeader.X_API_KEY) "xAPIKey" else "bearer")
        .put("customConnected", settings.customConnected)

    data class Catalogue(
        val models: List<String> = emptyList(), val selected: String = "",
        val additions: List<String> = emptyList(), val recommended: String? = null,
        val daily: Boolean = false, val follow: Boolean = false,
    )

    enum class ModelAction(val wire: String) {
        CHECK("check"), SIGNED_IN("signedIn"), REFRESH("refresh"), RESET("reset"),
        DAILY("daily"), FOLLOW("follow"), DISMISS("dismiss"), SELECT("select")
    }

    fun models(settings: Settings, action: ModelAction, value: Boolean): Catalogue? {
        val args = JSONObject().withCoach(settings).put("action", action.wire).put("value", value)
        val o = call("coach.models", args.toString()) ?: return null
        if (o.has("badKey")) throw com.noop.ai.AiKeyRejectedException(o.getString("badKey"))
        if (o.has("error")) throw Exception(o.getString("error"))
        val models = o.optJSONArray("models") ?: return null
        val additions = o.optJSONArray("additions") ?: return null
        return Catalogue(List(models.length()) { models.optString(it) }, o.optString("selected"),
                         List(additions.length()) { additions.optString(it) }, o.optString("recommended").ifBlank { null },
                         o.optBoolean("daily"), o.optBoolean("follow"))
    }

    // The chat overhaul (COACH_CHAT_PLAN.md, part B): each op the iOS chat calls on the engine.

    /** Thumbs on a reply: 1, -1, or null to clear. Stays on the device. */
    fun rate(id: String, value: Int?): State? =
        call("coach.rate", JSONObject().put("id", id).put("value", value ?: JSONObject.NULL).toString())?.let(::parse)

    /** Undo of what a reply wrote, or "Not true" on a suggestion it held back (`AICoachEngine.actOnReceipt`). */
    fun actOnReceipt(messageId: String, receiptId: String): State? =
        call("coach.receipt.act", JSONObject().put("id", messageId).put("receipt", receiptId).toString())?.let(::parse)

    /** "Doesn't fit" on a letter: whether it is said, whether to offer it at all (the coach is on) and its words. */
    data class LetterMisfit(val misfit: Boolean, val shown: Boolean, val words: Map<String, String>)

    /** "Doesn't fit" on a letter (`CoachLetterFeedback`): [set] records or takes it back, null only reads. */
    fun letterMisfit(letterId: String, kind: String, set: Boolean? = null): LetterMisfit? {
        val args = JSONObject().put("id", letterId).put("kind", kind)
        if (set != null) args.put("set", set)
        val o = call("coach.letter.misfit", args.toString()) ?: return null
        val w = o.optJSONObject("words")
        return LetterMisfit(o.optBoolean("misfit"), o.optBoolean("shown"),
                            w?.keys()?.asSequence()?.associateWith { w.getString(it) }.orEmpty())
    }

    /** Shows another version of a regenerated reply. */
    fun showVersion(id: String, index: Int): State? =
        call("coach.version", JSONObject().put("id", id).put("index", index).toString())?.let(::parse)

    /** Edits a question: the last one in place, an older one in a new chat branched from this one. */
    fun editQuestion(id: String): Pair<String?, State?> =
        call("coach.editQuestion", JSONObject().put("id", id).toString())?.let { o ->
            (if (o.isNull("question")) null else o.optString("question")) to o.optJSONObject("state")?.let(::parse)
        } ?: (null to null)

    fun newPrivate(): State? = call("coach.newPrivate", "{}")?.let(::parse)

    fun setTopic(topic: String?): State? =
        call("coach.topic", JSONObject().put("topic", topic ?: JSONObject.NULL).toString())?.let(::parse)

    fun setChatVerbosity(verbosity: String?): State? =
        call("coach.chatVerbosity", JSONObject().put("verbosity", verbosity ?: JSONObject.NULL).toString())?.let(::parse)

    /** Keeps a question typed while a reply arrives; it goes out once that reply is done. */
    fun enqueue(text: String): State? = call("coach.enqueue", JSONObject().put("text", text).toString())?.let(::parse)

    fun removeQueued(index: Int): State? = call("coach.removeQueued", JSONObject().put("index", index).toString())?.let(::parse)

    /** A photo (JPEG, base64) with a question into the chat; kept on the device for its bubble. */
    fun sendChatPhoto(jpegBase64: String, question: String): Boolean =
        call("coach.sendChatPhoto", JSONObject().put("image", jpegBase64).put("question", question).toString())
            ?.optBoolean("ok") ?: false

    /** A voice message: 16 kHz mono WAV (base64) and what the phone understood while recording. */
    fun sendVoice(wavBase64: String, transcript: String): Boolean =
        call("coach.sendVoice", JSONObject().put("wav", wavBase64).put("transcript", transcript).toString())
            ?.optBoolean("ok") ?: false

    /** The open chat as Markdown, or with [all] every saved chat (never a private one). */
    fun exportChat(all: Boolean = false): String =
        call("coach.exportChat", JSONObject().put("all", all).toString())?.optString("text").orEmpty()

    /** The chat settings (`CoachChatPrefs`). */
    data class ChatPrefs(
        val keepDays: Int, val keepDaysChoices: List<Int>, val dailyLimit: Int, val dailyLimitChoices: List<Int>,
        val askedToday: Int, val sendAudio: Boolean, val autoReadAloud: Boolean, val showSuggestions: Boolean,
        val voice: String?, val replyLanguage: String?, val replyLanguageChoices: List<String>,
        val providerTranscribes: Boolean, val providerReadsImages: Boolean,
        /** Every word of the Chat, privacy and provider cards, from the iOS catalogue. */
        val labels: Map<String, String> = emptyMap(),
    ) {
        fun w(key: String, fallback: String = ""): String = labels[key] ?: fallback
    }

    /** Reads the chat settings, or first writes the given keys (`coach.chat.*`, as `CoachChatPrefs` names them). */
    fun chatPrefs(set: Map<String, Any?> = emptyMap()): ChatPrefs? {
        val args = JSONObject(); set.forEach { (k, v) -> args.put(k, v ?: "") }
        val o = call(if (set.isEmpty()) "coach.chatPrefs" else "coach.chatPrefs.set", args.toString()) ?: return null
        if (!o.has("keepDays")) return null
        fun ints(k: String) = o.optJSONArray(k)?.let { a -> (0 until a.length()).map { a.getInt(it) } }.orEmpty()
        fun opt(k: String) = if (!o.has(k) || o.isNull(k)) null else o.optString(k).takeIf { it.isNotEmpty() }
        return ChatPrefs(o.optInt("keepDays"), ints("keepDaysChoices"), o.optInt("dailyLimit"), ints("dailyLimitChoices"),
                         o.optInt("askedToday"), o.optBoolean("sendAudio", true), o.optBoolean("autoReadAloud"),
                         o.optBoolean("showSuggestions", true), opt("voice"), opt("replyLanguage"),
                         o.optJSONArray("replyLanguageChoices")?.let { a -> (0 until a.length()).map { a.getString(it) } }.orEmpty(),
                         o.optBoolean("providerTranscribes"), o.optBoolean("providerReadsImages"),
                         o.optJSONObject("labels")?.let { j -> j.keys().asSequence().associateWith { j.getString(it) } }.orEmpty())
    }

    /** One of the coach's own notes for the Today rail (`coach.notes`), already split as iOS splits it. */
    data class Note(
        val id: String, val date: Long, val origin: String, val kicker: String?, val headline: String, val body: String,
        val workoutId: String?, val basis: String?, val replies: List<String>, val followUps: List<Pair<String, String>>,
        val read: List<String>,
    )

    /** The coach's notes of the last [days] days, newest first. */
    fun notes(days: Int = 3): List<Note> {
        val o = call("coach.notes", JSONObject().put("days", days).toString()) ?: return emptyList()
        val a = o.optJSONArray("notes") ?: return emptyList()
        return (0 until a.length()).map { i ->
            val n = a.getJSONObject(i)
            fun opt(k: String) = if (n.isNull(k) || !n.has(k)) null else n.optString(k).takeIf { it.isNotEmpty() }
            val replies = n.optJSONArray("replies"); val fu = n.optJSONArray("followUps"); val read = n.optJSONArray("read")
            Note(n.getString("id"), n.getDouble("date").toLong(), n.getString("origin"), opt("kicker"), n.optString("headline"),
                 n.optString("body"), opt("workoutId"), opt("basis"),
                 replies.jsonStrings(),
                 fu.jsonObjects().map { f -> f.getString("question") to f.getString("answer") },
                 read.jsonStrings())
        }
    }

    /** A message the coach started that the wearer has not seen yet: the dot on the floating button. */
    fun unseen(): Boolean = call("coach.unseen", "{}")?.optBoolean("unseen") ?: false

    /** The chat is on screen, so everything the coach said on its own counts as seen (`markCoachMessagesSeen`). */
    fun seen() { call("coach.seen", "{}") }

    fun newConversation(): State? = call("coach.new", "{}")?.let(::parse)

    fun stop(): State? = call("coach.stop", "{}")?.let(::parse)

    fun regenerate(): State? = call("coach.regenerate", "{}")?.let(::parse)

    /** Asks the deep-analysis model to look at the last answer again. */
    fun deeper(): State? = call("coach.deeper", "{}")?.let(::parse)

    /** "Edit and ask again": the last question, with its exchange removed from the chat. */
    fun reclaim(): Pair<String?, State?> = call("coach.reclaim", "{}")?.let { o ->
        (if (o.isNull("question")) null else o.optString("question")) to o.optJSONObject("state")?.let(::parse)
    } ?: (null to null)

    /** The coach's identity (`CoachIdentity`): name, picture and tone, edited on Android as on iOS. */
    data class Identity(val name: String, val avatarKind: String, val avatarValue: String, val voice: String,
                        val symbols: List<String>)

    fun identity(): Identity? = call("coach.identity", "{}")?.let(::parseIdentity)

    /** Applies a preset (`svea`, `marv`) first, then any of name, tone and picture; returns the identity after. */
    fun setIdentity(preset: String? = null, name: String? = null, voice: String? = null,
                    avatarKind: String? = null, avatarValue: String? = null): Identity? {
        val args = JSONObject()
        preset?.let { args.put("preset", it) }
        name?.let { args.put("name", it) }
        voice?.let { args.put("voice", it) }
        if (avatarKind != null && avatarValue != null) args.put("avatarKind", avatarKind).put("avatarValue", avatarValue)
        return call("coach.identity.set", args.toString())?.let(::parseIdentity)
    }

    internal fun parseIdentity(o: JSONObject): Identity? {
        if (!o.has("name")) return null
        val s = o.optJSONArray("symbols")
        return Identity(o.getString("name"), o.optString("avatarKind"), o.optString("avatarValue"), o.optString("voice"),
                        s.jsonStrings())
    }

    /** The coaching and data-access settings (`CoachSettingsView`), every label worded by the core from iOS. */
    data class Choice(val id: String, val label: String, val detail: String)
    data class Purpose(val id: String, val label: String, val detail: String, val on: Boolean)
    data class CoachSettings(
        val persona: String, val personas: List<Choice>, val verbosity: String, val verbosities: List<Choice>,
        val proactive: String, val proactives: List<Choice>, val emoji: Boolean, val autoSummarize: Boolean,
        val autoSummarizeDetail: String,
        val accessMode: String, val accessModes: List<Choice>, val purposes: List<Purpose>,
        val presets: List<Choice> = emptyList(), val memoryModel: String = "", val cardModel: String = "",
        val deepModel: String = "", val usage: List<Usage> = emptyList(),
        val labels: Map<String, String> = emptyMap(),
        /** The weekly look at a followed Training Studio plan, on unless switched off. */
        val studioReview: Boolean = true,
        /** The coach's morning and evening letters and the morning letter's earliest time (minutes after midnight). */
        val morningLetter: Boolean = true, val eveningLetter: Boolean = true, val letterEarliest: Int = 360,
        /** How detailed both letters are (`CoachDailyLetters.Length`) and its choices. */
        val letterLength: String = "normal", val letterLengths: List<Choice> = emptyList(),
    )
    /** One usage line of the settings (`tokenUsageBar`, `cumulativeUsageBar`). */
    data class Usage(val title: String, val line: String, val detail: String?)

    /** The first-use note and "How Coach works" (`CoachFirstUseSheet`, `CoachInfoView`). */
    data class Info(
        val acknowledged: Boolean, val firstTitle: String, val firstSubtitle: String, val more: String, val gotIt: String,
        val points: List<Pair<String, String>>, val infoTitle: String, val done: String,
        val sections: List<Pair<String, List<String>>>,
    )

    /** Reads the note and the page, or with [acknowledge] first records that the note was read. */
    fun info(acknowledge: Boolean = false): Info? {
        val o = call(if (acknowledge) "coach.info.ack" else "coach.info", "{}") ?: return null
        if (!o.has("points")) return null
        val p = o.getJSONArray("points"); val s = o.getJSONArray("sections")
        return Info(o.optBoolean("acknowledged"), o.optString("firstTitle"), o.optString("firstSubtitle"), o.optString("more"),
            o.optString("gotIt"),
            (0 until p.length()).map { p.getJSONObject(it).let { x -> x.getString("title") to x.getString("body") } },
            o.optString("infoTitle"), o.optString("done"),
            (0 until s.length()).map { s.getJSONObject(it).let { x ->
                val a = x.getJSONArray("paras"); x.getString("title") to (0 until a.length()).map { i -> a.getString(i) } } })
    }

    fun settings(): CoachSettings? = call("coach.settings", "{}")?.let(::parseSettings)

    /** Changes one setting (`persona`, `verbosity`, `proactive`, `emoji`, `autoSummarize`, `accessMode`, or a purpose). */
    fun updateSettings(args: JSONObject): CoachSettings? = call("coach.settings.set", args.toString())?.let(::parseSettings)

    internal fun parseSettings(o: JSONObject): CoachSettings? {
        if (!o.has("persona")) return null
        fun choices(k: String) = o.optJSONArray(k).let { a ->
            a.jsonObjects().map { c -> Choice(c.getString("id"), c.getString("label"), c.optString("detail")) }
        }
        val p = o.optJSONArray("purposes")
        return CoachSettings(
            o.getString("persona"), choices("personas"), o.getString("verbosity"), choices("verbosities"),
            o.getString("proactive"), choices("proactives"), o.optBoolean("emoji"), o.optBoolean("autoSummarize"),
            o.optString("autoSummarizeDetail"),
            o.getString("accessMode"), choices("accessModes"),
            p.jsonObjects().map { c ->
                Purpose(c.getString("id"), c.getString("label"), c.optString("detail"), c.optBoolean("on")) },
            choices("presets"), o.optString("memoryModel"), o.optString("cardModel"), o.optString("deepModel"),
            o.optJSONArray("usage").let { a -> a.jsonObjects().map { u ->
                Usage(u.getString("title"), u.getString("line"), if (u.isNull("detail") || !u.has("detail")) null else u.getString("detail")) } },
            o.optJSONObject("labels")?.let { j -> j.keys().asSequence().associateWith { j.getString(it) } }.orEmpty(),
            studioReview = o.optBoolean("studioReview", true),
            morningLetter = o.optBoolean("morningLetter", true), eveningLetter = o.optBoolean("eveningLetter", true),
            letterEarliest = o.optInt("letterEarliest", 360),
            letterLength = o.optString("letterLength", "normal"), letterLengths = choices("letterLengths"),
        )
    }

    /** A coach message for the messages page (`CoachMessagePlan`, plan C), worded by the shared coach. */
    data class CoachMessage(val kind: String, val id: String, val title: String, val body: String, val mayNotify: Boolean)

    /** Words the coach's message when one is due, at most once a day; null otherwise. Blocking; off the main thread. */
    fun composeMessage(): CoachMessage? {
        val o = call("coach.messages.compose", "{}") ?: return null
        if (!o.has("id")) return null
        return CoachMessage(o.getString("kind"), o.getString("id"), o.optString("title"), o.optString("body"),
                            o.optBoolean("mayNotify"))
    }

    /** The daily letters' switches (`CoachDailyLetters.isEnabled`): morning and evening; both on by default. */
    fun letterSwitches(): Pair<Boolean, Boolean> =
        call("coach.letters", "{}")?.let { it.optBoolean("morning", true) to it.optBoolean("evening", true) } ?: (false to false)

    /** A written letter as the core handed it out, not yet posted (`coach.dailyLetter`). */
    data class DailyLetterDraft(val json: String)

    /** A morning or evening letter posted into [inbox] (`coach.dailyLetter.post`). */
    data class DailyLetter(val inbox: String, val kind: String, val id: String, val title: String, val headline: String,
                           val isNew: Boolean, val notify: Boolean)

    /**
     * The morning or evening letter due now, written by the shared coach (post it with [postDailyLetter]); null when none is due or
     * the coach could not write. [eveningStart] is in epoch seconds and [wakeTomorrow] in minutes after midnight.
     * May wait for the coach to reply. Call off the main thread.
     */
    fun dailyLetter(inbox: String?, eveningStart: Long, wakeTomorrow: Int?, name: String = ""): DailyLetterDraft? {
        // Quiet hours are the core's own rule (`ForgeCoachNotes.isQuiet`), so they are not handed in.
        val args = JSONObject().put("inbox", inbox ?: "").put("eveningStart", eveningStart)
        wakeTomorrow?.let { args.put("wakeTomorrow", it) }
        args.put("name", name)
        val written = call("coach.dailyLetter", args.toString()) ?: return null
        val draft = written.optString("draft").takeIf { !written.isNull("draft") && it.isNotEmpty() } ?: return null
        return DailyLetterDraft(draft)
    }

    /** Puts a written letter into [inbox] as it is now. */
    fun postDailyLetter(inbox: String?, draft: DailyLetterDraft): DailyLetter? {
        val args = JSONObject().put("inbox", inbox ?: "").put("draft", draft.json)
        val o = call("coach.dailyLetter.post", args.toString()) ?: return null
        val d = o.optJSONObject("draft") ?: return null
        return DailyLetter(o.optString("inbox"), d.optString("kind"), d.optString("id"), d.optString("title"),
                           d.optString("headline"), d.optBoolean("isNew"), d.optBoolean("notify"))
    }

    /** Whether a letter may offer "Talk about it": the coach is on and connected (`AICoachEngine.canChat`). */
    fun canChat(): Boolean = call("coach.canChat", "{}")?.optBoolean("ok") ?: false

    /** Whether the coach may write a letter now (`AICoachEngine.canWriteLetter`): on, proactive, connected, allowed. */
    fun canWriteLetter(): Boolean = call("coach.letter.canWrite", "{}")?.optBoolean("ok") ?: false

    /** Whether the provider takes tools (`toolCallingActive`), which the planner's coach entry waits on. */
    fun toolsActive(): Boolean = call("coach.toolsActive", "{}")?.optBoolean("ok") ?: false

    /**
     * On opening the chat, as iOS does: the morning brief, a proactive nudge, a goal look-back or the weekly review,
     * at most one, each behind its own lock. Long-running (it may wait for a reply); off the main thread.
     */
    fun openingTurns(): Boolean = call("coach.openingTurns", "{}")?.optBoolean("spoke") ?: false

    /** The coach's own words for a letter, or null (no key, no consent, or the words did not pass). Blocking. */
    fun writeLetter(kind: String, id: String, body: String): String? =
        call("coach.letter.write", JSONObject().put("kind", kind).put("id", id).put("body", body).toString())
            ?.optString("text")?.takeIf { it.isNotBlank() }

    /** "Talk about it" under a letter: a new chat that opens with it. */
    fun openLetter(title: String, text: String) {
        call("coach.letter.open", JSONObject().put("title", title).put("text", text).toString())
    }

    /** A tap on a coach message: a new chat opening with it and what it rests on; [accepted] takes a plan offer. */
    fun openMessage(id: String, accepted: Boolean = false): Boolean =
        call("coach.messages.open", JSONObject().put("messageId", id).put("accepted", accepted).toString())
            ?.optBoolean("ok") ?: false

    /** "annoying" or "notTrue" on a coach message. */
    fun answerMessage(id: String, feedback: String) {
        call("coach.messages.answer", JSONObject().put("messageId", id).put("feedback", feedback).toString())
    }

    /** "Ask coach" on a metric: the shared coach starts its short read of [summary]; the chat then follows it. */
    fun card(title: String, summary: String, questions: List<String>? = null): Boolean {
        val args = JSONObject().put("title", title).put("summary", summary)
        questions?.let { args.put("suggestions", org.json.JSONArray(it)) }
        return call("coach.card", args.toString())?.optBoolean("ok") ?: false
    }

    /** The coach's tip on a long-term goal's page (iOS `LongTermGoalTipCard`), worded by the core, and the card it opens. */
    data class GoalTip(val text: String, val heading: String, val action: String, val title: String, val summary: String,
                       val questions: List<String>)

    /** The tip kept for today, or with [generate] a new one when due (one model call). Null shows no card. Blocking. */
    fun goalTip(goalId: String, generate: Boolean): GoalTip? {
        val o = call("coach.goalTip", JSONObject().put("goalId", goalId).put("generate", generate).toString()) ?: return null
        val text = o.optString("text").takeIf { it.isNotEmpty() } ?: return null
        val asks = o.optJSONArray("suggestions")
        return GoalTip(text, o.optString("heading"), o.optString("action"), o.optString("title"), o.optString("summary"),
                       (0 until (asks?.length() ?: 0)).map { asks!!.getString(it) })
    }

    /**
     * The chat was opened from a main page's header (`CoachEntryPage`): the page and its day ride the coming
     * questions, [suggestions] (in the app's language) show as chips. Blocking; call off the main thread.
     */
    fun page(kind: String, day: String?, suggestions: List<String>): Boolean {
        val args = JSONObject().put("kind", kind).put("suggestions", org.json.JSONArray(suggestions))
        day?.let { args.put("day", it) }
        return call("coach.page", args.toString())?.optBoolean("ok") ?: false
    }

    /** The coach sheet closed: the page no longer frames the next question. Blocking. */
    fun clearPage() { call("coach.page", "{}") }

    /** Whether a metric may offer "Ask coach": the Data access purposes a card read draws on are on. Blocking. */
    fun cardAllowed(): Boolean = call("coach.card.allowed", "{}")?.optBoolean("allowed") ?: false

    /** "Test connection": whether the provider answered, and the line saying so (`connectionTestRow`). */
    fun testConnection(context: Context, settings: Settings, dismissedWorkouts: List<String>): Pair<Boolean, String>? {
        configure(context, settings, dismissedWorkouts)
        val o = call("coach.test", "{}") ?: return null
        return o.optString("ok").isNotEmpty() to o.optString("line")
    }

    /** The coach card on Today and its launcher's words (`DashboardCoachCard`, `CoachLauncherSheet`). */
    data class TodayCard(val overline: String, val greeting: String, val detail: String, val badge: String,
                         val intro: String, val ask: String, val cancel: String, val title: String)

    fun todayCard(): TodayCard? {
        val o = call("coach.today", "{}") ?: return null
        if (!o.has("overline")) return null
        return TodayCard(o.getString("overline"), o.optString("greeting"), o.optString("detail"), o.optString("badge"),
                         o.optString("intro"), o.optString("ask"), o.optString("cancel"), o.optString("title"))
    }

    /** An agreed session with a time still ahead, and the words of its reminder (`PlanReminder`). */
    data class PlanReminder(val id: String, val at: Double, val title: String, val body: String)

    fun planReminders(effortScale: String): List<PlanReminder> {
        val a = call("coach.plan.reminders", JSONObject().put("effortScale", effortScale).toString())?.optJSONArray("reminders")
            ?: return emptyList()
        return (0 until a.length()).map { a.getJSONObject(it).let { r ->
            PlanReminder(r.getString("id"), r.getDouble("at"), r.getString("title"), r.getString("body")) } }
    }

    /** The daily check-in's words and the wake time it follows in its "When I wake up" mode (`checkInBar`). */
    data class CheckIn(val wakeMinutes: Int?, val labels: Map<String, String>)

    fun checkIn(fixedMinutes: Int): CheckIn? {
        val o = call("coach.checkin", JSONObject().put("fixedMinutes", fixedMinutes).toString()) ?: return null
        val l = o.optJSONObject("labels") ?: return null
        return CheckIn(if (o.has("wakeMinutes") && !o.isNull("wakeMinutes")) o.getInt("wakeMinutes") else null,
                       l.keys().asSequence().associateWith { l.getString(it) })
    }

    /** The coach's memory (`CoachMemory`): facts with category, origin and expiry, and the categories. */
    data class Fact(val id: String, val text: String, val category: String, val categoryLabel: String, val source: String,
                    val active: Boolean, val expires: Double?, val sensitive: Boolean)
    data class Memory(val facts: List<Fact>, val categories: List<Choice>)

    /** Reads the memory, or first applies [op] (`add`, `update`, `remove`, `expire`, `unexpire`, `clear`). */
    fun memory(op: String? = null, id: String? = null, text: String? = null, category: String? = null): Memory? {
        val args = JSONObject()
        id?.let { args.put("id", it) }; text?.let { args.put("text", it) }; category?.let { args.put("category", it) }
        val o = call(if (op == null) "coach.memory" else "coach.memory.$op", args.toString()) ?: return null
        val f = o.optJSONArray("facts") ?: return null
        val c = o.optJSONArray("categories")
        return Memory(
            (0 until f.length()).map { i -> f.getJSONObject(i).let { x ->
                Fact(x.getString("id"), x.getString("text"), x.optString("category"), x.optString("categoryLabel"),
                     x.optString("source"), x.optBoolean("active", true),
                     if (x.isNull("expires") || !x.has("expires")) null else x.getDouble("expires"), x.optBoolean("sensitive")) } },
            c.jsonObjects().map { Choice(it.getString("id"), it.getString("label"), "") },
        )
    }

    /** The coach instructions of the shared coach and whether they differ from its default; [set] changes them. */
    fun prompt(set: String? = null): Pair<String, Boolean>? {
        val o = call(if (set == null) "coach.prompt" else "coach.prompt.set",
                     JSONObject().apply { set?.let { put("prompt", it) } }.toString()) ?: return null
        if (!o.has("prompt")) return null
        return o.getString("prompt") to o.optString("custom").isNotEmpty()
    }

    /** One saved thread in the history (`CoachHistoryView`). */
    data class Conversation(
        val id: String, val title: String, val preview: String, val updatedAt: Long, val pinned: Boolean,
        val archived: Boolean, val active: Boolean, val searchText: String,
    )

    fun conversations(): List<Conversation>? = call("coach.conversations", "{}")?.let(::parseConversations)

    /** Switches to, renames, deletes, archives or pins a thread; returns the history afterwards. */
    fun conversationOp(op: String, id: String, title: String? = null, value: Boolean? = null): List<Conversation>? {
        val args = JSONObject().put("id", id)
        title?.let { args.put("title", it) }
        value?.let { args.put("value", it) }
        return call("coach.$op", args.toString())?.let(::parseConversations)
    }

    internal fun parseConversations(o: JSONObject): List<Conversation>? {
        val list = o.optJSONArray("conversations") ?: return null
        return (0 until list.length()).map { i ->
            val c = list.getJSONObject(i)
            Conversation(c.getString("id"), c.getString("title"), c.optString("preview"),
                         (c.optDouble("updatedAt") * 1000).toLong(), c.optBoolean("pinned"), c.optBoolean("archived"),
                         c.optBoolean("active"), c.optString("searchText"))
        }
    }

    /** The coach's plan book (`CoachPlanView`), every line worded by the core. */
    data class Plan(
        val pending: List<PlanRow>, val agreed: List<PlanRow>, val recent: List<PlanRow>, val empty: Boolean,
        val skipReasons: List<Pair<String, String>>, val feedbacks: List<Pair<String, String>>,
        val intents: List<Pair<String, String>> = emptyList(),
    )
    data class PlanRow(
        val id: String, val summary: String, val rationale: String, val day: String, val dayLabel: String,
        val status: String, val swappedFrom: String?, val statusLine: String, val feedback: String?, val feedbackLabel: String?,
        val sport: String = "", val intent: String = "", val time: Long? = null,
        /** The Effort target on the stored 0 to 100 axis and the length, when the coach gave them. */
        val targetEffort: Double? = null, val durationMin: Int? = null,
    )

    /** Reads the plan, or applies [op] (`accept`, `decline`, `complete`, `skip`, `feedback`) to one proposal first. */
    fun plan(effortScale: String, op: String? = null, id: String? = null, reason: String? = null, feedback: String? = null,
             time: Long? = null, day: String? = null, sport: String? = null, intent: String? = null): Plan? {
        val args = JSONObject().put("effortScale", effortScale)
        time?.let { args.put("time", it) }
        day?.let { args.put("day", it) }
        sport?.let { args.put("sport", it) }
        intent?.let { args.put("intent", it) }
        id?.let { args.put("id", it) }
        reason?.let { args.put("reason", it) }
        feedback?.let { args.put("feedback", it) }
        return call(if (op == null) "coach.plan" else "coach.plan.$op", args.toString())?.let(::parsePlan)
    }

    /**
     * What the wearer's own history says about swapping proposal [id] for [sport] (`PlanSwapSheet.comparison`): the
     * card's title and the shared sentence, null while [sport] is empty.
     */
    fun planCompare(id: String, sport: String): Pair<String, String?>? {
        val o = call("coach.plan.compare", JSONObject().put("id", id).put("sport", sport).toString()) ?: return null
        if (!o.has("title")) return null
        return o.getString("title") to (if (o.isNull("sentence")) null else o.optString("sentence").takeIf { it.isNotEmpty() })
    }

    internal fun parsePlan(o: JSONObject): Plan? {
        if (!o.has("pending")) return null
        fun rows(key: String) = o.optJSONArray(key).let { a ->
            a.jsonObjects().map { r ->
                fun opt(k: String) = if (r.isNull(k)) null else r.optString(k).takeIf { it.isNotEmpty() }
                PlanRow(r.getString("id"), r.getString("summary"), r.optString("rationale"), r.getString("day"),
                        r.optString("dayLabel"), r.getString("status"), opt("swappedFrom"), r.optString("statusLine"),
                        opt("feedback"), opt("feedbackLabel"), r.optString("sport"), r.optString("intent"),
                        if (r.isNull("time") || !r.has("time")) null else r.getDouble("time").toLong(),
                        if (r.isNull("targetEffort") || !r.has("targetEffort")) null else r.getDouble("targetEffort"),
                        if (r.isNull("durationMin") || !r.has("durationMin")) null else r.getInt("durationMin"))
            }
        }
        fun choices(key: String) = o.optJSONArray(key).let { a ->
            a.jsonObjects().map { it.getString("id") to it.getString("label") }
        }
        return Plan(rows("pending"), rows("agreed"), rows("recent"), o.optBoolean("empty"),
                    choices("skipReasons"), choices("feedbacks"), choices("intents"))
    }

    /** The Swift `AIProvider` raw value for a Kotlin provider. */
    internal fun providerId(provider: AiProvider): String = when (provider) {
        AiProvider.OPENAI -> "openAI"
        AiProvider.CHATGPT -> "chatGPT"
        AiProvider.ANTHROPIC -> "anthropic"
        AiProvider.GEMINI -> "gemini"
        AiProvider.CUSTOM -> "custom"
    }

    internal fun parse(o: JSONObject): State? {
        if (o.has("error") && !o.has("messages")) return null
        val list = o.optJSONArray("messages")
        fun opt(x: JSONObject, k: String) = if (!x.has(k) || x.isNull(k)) null else x.optString(k).takeIf { it.isNotEmpty() }
        val messages = list.jsonObjects().map { m ->
            val ev = m.optJSONArray("evidence")
            val chart = m.optJSONObject("chart")?.let { c ->
                val pts = c.optJSONArray("points")
                ChatMsg.Chart(c.getString("title"), c.optString("kind"),
                    pts.jsonObjects().map { p -> p.getDouble("date") to p.getDouble("value") },
                    c.optDouble("lo"), c.optDouble("hi"))
            }
            val card = m.optJSONObject("card")?.let { c ->
                val rows = c.optJSONArray("rows")
                ChatMsg.Card(c.optString("kind"), c.getString("title"), c.optString("value"), opt(c, "caption"),
                    rows.jsonObjects().map { r -> r.getString("label") to r.getString("value") },
                    c.optString("tint"))
            }
            val sv = m.optJSONArray("saved")
            val saved = sv.jsonObjects().map { f ->
                ChatMsg.Saved(f.getString("id"), f.getString("line"), f.optString("text"), f.optBoolean("confirmed")) }
            val receipts = m.optJSONArray("receipts").jsonObjects().map { r ->
                ChatMsg.Receipt(r.getString("id"), r.getString("line"), r.optString("action"), r.optBoolean("undone"),
                                r.optString("undoneLine"), r.optBoolean("held")) }
            ChatMsg(id = m.getString("id"), role = m.getString("role"), text = m.getString("text"), saved = saved,
                    date = m.optDouble("date", 0.0), gotInTouch = opt(m, "gotInTouch"), evidenceHeader = opt(m, "evidenceHeader"),
                    evidence = ev.jsonStrings(), chart = chart, card = card,
                    showMeTarget = m.optJSONObject("showMe")?.optString("target")?.takeIf { it.isNotEmpty() },
                    showMeLabel = o.optString("showMeLabel"),
                    rating = if (m.has("rating") && !m.isNull("rating")) m.optInt("rating") else null,
                    versionIndex = if (m.has("versionIndex") && !m.isNull("versionIndex")) m.optInt("versionIndex") else null,
                    versionCount = m.optInt("versionCount"), photoPath = opt(m, "photoPath"), voicePath = opt(m, "voicePath"),
                    voiceOnDevice = m.optBoolean("voiceOnDevice"), receipts = receipts)
        }
        val error = if (o.isNull("error")) null else o.optString("error").takeIf { it.isNotEmpty() }
        return State(messages, o.optBoolean("sending"), error, o.optBoolean("configured"), o.optString("name"),
                     opt(o, "recovery"), if (o.has("retryAfter") && !o.isNull("retryAfter")) o.optInt("retryAfter") else null,
                     o.optBoolean("canDeepen"), parseChrome(o))
    }

    private fun parseChrome(o: JSONObject): Chrome {
        fun labels(k: String) = o.optJSONObject(k)?.let { j -> j.keys().asSequence().associateWith { j.getString(it) } }.orEmpty()
        val cs = o.optJSONArray("cardSuggestions")
        fun strings(k: String) = o.optJSONArray(k)?.let { a -> (0 until a.length()).map { a.getString(it) } }.orEmpty()
        fun choices(k: String) = o.optJSONArray(k)?.let { a ->
            (0 until a.length()).map { a.getJSONObject(it).let { c -> c.getString("id") to c.getString("label") } }
        }.orEmpty()
        fun opt(k: String) = if (!o.has(k) || o.isNull(k)) null else o.optString(k).takeIf { it.isNotEmpty() }
        return Chrome(o.optInt("planWaiting"), o.optString("planLabel"), o.optBoolean("dataConsent", true),
                      o.optString("consentOff"), o.optString("turnOn"),
                      cs.jsonStrings(), labels("receiptLabels"), labels("actionLabels"),
                      strings("queued"), o.optBoolean("transcribing"), opt("thinkingLine"), o.optBoolean("isPrivate"),
                      opt("topic"), opt("chatVerbosity"), o.optBoolean("acceptsPhotos"), o.optBoolean("voiceMessages"),
                      choices("topics"), choices("verbosities"), labels("chatLabels"), o.optString("greeting"),
                      o.optBoolean("showSuggestions", true), memoryLine = opt("memoryLine"),
                      sendingHints = labels("sendingHints"))
    }

    private fun call(op: String, args: String): JSONObject? {
        if (!SwiftCore.available) return null
        return SwiftCore.call(op, args)?.let { runCatching { JSONObject(it) }.getOrNull() }
    }
}
