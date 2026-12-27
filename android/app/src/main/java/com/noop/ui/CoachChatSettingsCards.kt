package com.noop.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.noop.core.CoreCoach
import com.noop.core.StudioText
import com.noop.ui.forge.ForgePageLoading
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

/*
 * Fork (DX23876), the chat overhaul part C: the Android twins of `CoachSettingsChatCards.swift`. Every value is
 * `CoachChatPrefs` in the core and every word comes from the iOS catalogue through `coach.chatPrefs`.
 */

/** Reads the chat settings once and writes a change back; the third says whether that read has come back. */
@Composable
private fun rememberChatPrefs(): Triple<CoreCoach.ChatPrefs?, (String, Any?) -> Unit, Boolean> {
    var prefs by remember { mutableStateOf<CoreCoach.ChatPrefs?>(null) }
    var read by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) {
        prefs = withContext(Dispatchers.IO) { CoreCoach.chatPrefs() }
        read = true
    }
    val set: (String, Any?) -> Unit = { key, value ->
        scope.launch { withContext(Dispatchers.IO) { CoreCoach.chatPrefs(mapOf(key to value)) }?.let { prefs = it } }
    }
    return Triple(prefs, set, read)
}

@Composable
private fun SettingCard(title: String, detail: String, content: @Composable () -> Unit) {
    NoopCard(padding = 14.dp, tint = Palette.chargeColor) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(title, style = NoopType.subhead, color = Palette.textPrimary)
            if (detail.isNotEmpty()) Text(detail, style = NoopType.footnote, color = Palette.textSecondary)
            content()
        }
    }
}

/** A value picked from a short menu. */
@Composable
private fun MenuPicker(label: String, choices: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        Box {
            Text(choices.firstOrNull { it.first == selected }?.second ?: selected, style = NoopType.subhead,
                 color = Palette.accent, modifier = Modifier.clickable { open = true }.padding(6.dp))
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                choices.forEach { (id, title) ->
                    DropdownMenuItem(text = { Text(title) }, onClick = { open = false; onPick(id) })
                }
            }
        }
    }
}

/** The Chat page: reading aloud, suggestions, how long chats are kept, and exporting them. */
@Composable
internal fun CoachChatSettingsCardsAndroid(vm: CoachViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val (prefs, set, read) = rememberChatPrefs()
    // The page holds only these cards, so it stood empty under its title until the coach had started.
    if (prefs == null && !read) ForgePageLoading(cards = 3)
    val p = prefs ?: return
    var voices by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(p.replyLanguage) {
        CoachSpeakerAndroid.voices(context, p.replyLanguage ?: Locale.getDefault().language) { voices = it }
    }
    SettingCard(p.w(CW.readAloud), p.w(CW.readAloudDetail)) {
        ToggleRow(p.w(CW.readEvery), null, p.autoReadAloud) { set(CoachPrefsKeys.AUTO_READ, it) }
        MenuPicker(p.w(CW.voice), listOf("" to p.w(CW.automatic)) + voices, p.voice ?: "") { set(CoachPrefsKeys.VOICE, it) }
        TextButton(onClick = { CoachSpeakerAndroid.speak(context, "sample", p.w(CW.sample)) }) { Text(p.w(CW.hearSample)) }
    }
    SettingCard(p.w(CW.suggestions), p.w(CW.suggestionsDetail)) {
        ToggleRow(p.w(CW.showSuggestions), null, p.showSuggestions) { set(CoachPrefsKeys.SUGGESTIONS, it) }
    }
    SettingCard(p.w(CW.keep), p.w(CW.keepDetail)) {
        val names = mapOf(0 to p.w(CW.always), 30 to p.w(CW.days30), 90 to p.w(CW.days90), 365 to p.w(CW.year))
        Segmented(p.keepDaysChoices.map { CoreCoach.Choice(it.toString(), names[it] ?: "$it", "") }, p.keepDays.toString()) {
            set(CoachPrefsKeys.KEEP_DAYS, it.toInt())
        }
    }
    SettingCard(p.w(CW.exportAll), p.w(CW.exportDetail)) {
        TextButton(onClick = {
            scope.launch {
                val text = vm.exportChat(all = true)
                if (text.isNotBlank()) {
                    val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                        type = "text/plain"; putExtra(android.content.Intent.EXTRA_TEXT, text)
                    }
                    context.startActivity(android.content.Intent.createChooser(send, null))
                }
            }
        }) { Text(p.w(CW.export)) }
    }
}

/** Data and privacy: whether voice messages leave the phone as audio, and what happens to photos. */
@Composable
internal fun CoachVoicePhotoPrivacyCardAndroid() {
    val (prefs, set) = rememberChatPrefs()
    val p = prefs ?: return
    SettingCard(p.w(CW.voiceMessages), if (p.sendAudio) p.w(CW.audioOn) else p.w(CW.audioOff)) {
        ToggleRow(p.w(CW.sendAudio), null, p.sendAudio) { set(CoachPrefsKeys.SEND_AUDIO, it) }
        if (p.sendAudio && !p.providerTranscribes) {
            Text(p.w(CW.audioMissing), style = NoopType.footnote, color = Palette.textTertiary)
        }
    }
    SettingCard(p.w(CW.photos), p.w(CW.photosDetail)) {}
}

/** Provider and model: what the chosen provider takes besides text. */
@Composable
internal fun CoachProviderCapabilitiesCardAndroid() {
    val (prefs, _) = rememberChatPrefs()
    val p = prefs ?: return
    SettingCard(p.w(CW.understands), p.w(CW.understandsDetail)) {
        listOf(p.w(CW.photos) to p.providerReadsImages, p.w(CW.voiceMessages) to p.providerTranscribes).forEach { (title, yes) ->
            Row(Modifier.fillMaxWidth()) {
                Text(title, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                Text(if (yes) p.w(CW.yes) else p.w(CW.no), style = NoopType.subhead,
                     color = if (yes) Palette.statusPositive else Palette.textTertiary)
            }
        }
    }
}

/** Provider and model: a daily cap on questions. */
@Composable
internal fun CoachDailyLimitCardAndroid() {
    val (prefs, set) = rememberChatPrefs()
    val p = prefs ?: return
    SettingCard(p.w(CW.perDay), p.w(CW.limitDetail)) {
        MenuPicker(p.w(CW.perDay), p.dailyLimitChoices.map { it.toString() to (if (it == 0) p.w(CW.noLimit) else "$it") },
                   p.dailyLimit.toString()) { set(CoachPrefsKeys.DAILY_LIMIT, it.toInt()) }
    }
}

/** Personality: the language the coach answers in and listens for. */
@Composable
internal fun CoachLanguageCardAndroid() {
    val (prefs, set) = rememberChatPrefs()
    val p = prefs ?: return
    SettingCard(p.w(CW.language), p.w(CW.languageDetail)) {
        val choices = listOf("" to p.w(CW.sameAsApp)) + p.replyLanguageChoices.map { tag ->
            tag to Locale.forLanguageTag(tag).let { it.getDisplayName(it).replaceFirstChar { c -> c.titlecase(it) } }
        }
        MenuPicker(p.w(CW.language), choices, p.replyLanguage ?: "") { set(CoachPrefsKeys.LANGUAGE, it) }
    }
}

/** The `CoachChatPrefs` keys, spelled as the core stores them. */
internal object CoachPrefsKeys {
    const val KEEP_DAYS = "coach.chat.keepDays"
    const val SEND_AUDIO = "coach.chat.sendAudio"
    const val AUTO_READ = "coach.chat.autoReadAloud"
    const val VOICE = "coach.chat.voiceIdentifier"
    const val DAILY_LIMIT = "coach.chat.dailyQuestionLimit"
    const val LANGUAGE = "coach.chat.replyLanguage"
    const val SUGGESTIONS = "coach.chat.showSuggestions"
}

/**
 * The hub's page names and lines, from the iOS catalogue: the keys and texts of `ChatPrefs.words` in the core. Read
 * through [StudioText], which answers at once; `coach.chatPrefs` waits for the coach to start, and for more than ten
 * seconds after a cold start the hub's rows showed an icon and a chevron without a word.
 */
internal fun coachPageWords(): Map<String, String> = mapOf(
    CW.personality to StudioText.t("Personality"),
    CW.personalityDetail to StudioText.t("Who the coach is, how it talks, and your own instructions."),
    CW.chat to StudioText.t("Chat"),
    CW.chatDetail to StudioText.t("Reading aloud, suggestions and how long chats are kept."),
    CW.contact to StudioText.t("When the coach gets in touch"),
    CW.contactDetail to StudioText.t("Morning brief, check-ins and reminders."),
    CW.memory to StudioText.t("Memory"),
    CW.memoryDetail to StudioText.t("What the coach remembers."),
    CW.privacy to StudioText.t("Data and privacy"),
    CW.privacyDetail to StudioText.t("What the coach may read, voice messages and photos."),
    CW.connection to StudioText.t("Provider and model"),
    CW.connectionDetail to StudioText.t("API key, models, usage and a daily limit."),
)

/** A settings page's title in the iOS wording, or null where the page keeps its Android string. */
internal fun coachSectionTitle(section: CoachSettingsSection): String? {
    val words = coachPageWords()
    return when (section) {
        CoachSettingsSection.Coaching -> words["personality"]
        CoachSettingsSection.Chat -> words["chat"]
        CoachSettingsSection.Contact -> words["contact"]
        CoachSettingsSection.Privacy -> words["privacy"]
        CoachSettingsSection.Connection -> words["connection"]
        else -> null
    }
}

/** The keys of the core's chat words (`chatWords`, `ChatPrefs.words`), so no literal sits in a Text call. */
@Suppress("ConstPropertyName")
internal object CW {
    const val addPhoto = "addPhoto"
    const val always = "always"
    const val anyTopic = "anyTopic"
    const val asSettings = "asSettings"
    const val audioMissing = "audioMissing"
    const val audioOff = "audioOff"
    const val audioOn = "audioOn"
    const val automatic = "automatic"
    const val cancel = "cancel"
    const val chat = "chat"
    const val chatDetail = "chatDetail"
    const val connection = "connection"
    const val connectionDetail = "connectionDetail"
    const val contact = "contact"
    const val contactDetail = "contactDetail"
    const val copy = "copy"
    const val days30 = "days30"
    const val days90 = "days90"
    const val deeper = "deeper"
    const val discardVoice = "discardVoice"
    const val done = "done"
    const val earlier = "earlier"
    const val earlierChats = "earlierChats"
    const val editBranch = "editBranch"
    const val export = "export"
    const val exportAll = "exportAll"
    const val exportDetail = "exportDetail"
    const val hearSample = "hearSample"
    const val helpful = "helpful"
    const val intro = "intro"
    const val jumpLatest = "jumpLatest"
    const val keep = "keep"
    const val keepDetail = "keepDetail"
    const val language = "language"
    const val languageDetail = "languageDetail"
    const val later = "later"
    const val length = "length"
    const val limitDetail = "limitDetail"
    const val memory = "memory"
    const val memoryDetail = "memoryDetail"
    const val newPrivate = "newPrivate"
    const val nextMatch = "nextMatch"
    const val no = "no"
    const val noLimit = "noLimit"
    const val notHelpful = "notHelpful"
    const val pauseVoice = "pauseVoice"
    const val perDay = "perDay"
    const val personality = "personality"
    const val personalityDetail = "personalityDetail"
    const val photo = "photo"
    const val photoLibrary = "photoLibrary"
    const val photos = "photos"
    const val photosDetail = "photosDetail"
    const val playVoice = "playVoice"
    const val previousMatch = "previousMatch"
    const val privacy = "privacy"
    const val privacyDetail = "privacyDetail"
    const val privateIntro = "privateIntro"
    const val privateLine = "privateLine"
    const val quote = "quote"
    const val readAloud = "readAloud"
    const val readAloudDetail = "readAloudDetail"
    const val readEvery = "readEvery"
    const val regenerate = "regenerate"
    const val remove = "remove"
    const val sameAsApp = "sameAsApp"
    const val sample = "sample"
    const val search = "search"
    const val sendAudio = "sendAudio"
    const val sendVoice = "sendVoice"
    const val share = "share"
    const val shareChat = "shareChat"
    const val showSuggestions = "showSuggestions"
    const val stopReading = "stopReading"
    const val suggestions = "suggestions"
    const val suggestionsDetail = "suggestionsDetail"
    const val takePhoto = "takePhoto"
    const val topic = "topic"
    const val understands = "understands"
    const val understandsDetail = "understandsDetail"
    const val voice = "voice"
    const val voiceMessages = "voiceMessages"
    const val waiting = "waiting"
    const val year = "year"
    const val yes = "yes"
}
