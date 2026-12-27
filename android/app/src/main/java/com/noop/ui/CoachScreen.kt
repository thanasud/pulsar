package com.noop.ui

import com.noop.core.StudioText
import androidx.compose.foundation.lazy.LazyColumn
import com.noop.R
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.rounded.CheckCircleOutline
import androidx.compose.material.icons.rounded.PauseCircleOutline
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material.icons.filled.TrackChanges
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.SportsGymnastics
import androidx.compose.material.icons.filled.Warning
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.EditCalendar
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.offset
import com.noop.core.CoreCoach
import androidx.compose.ui.graphics.Brush
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Label
import androidx.compose.material.icons.filled.ShortText
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.noop.ai.AiProvider
import com.noop.ai.ChatMsg
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import kotlinx.coroutines.launch
import com.noop.ai.CustomAiAuthHeader

/**
 * Coach setup offers ChatGPT sign-in, a provider key or a custom server. Once connected,
 * the chat shows the transcript, suggestions, composer and any newly available models.
 *
 * Everything is composed from the locked design system (ScreenScaffold / NoopCard / NoopType /
 * Palette / StatePill / SegmentedPillControl), dark Material3.
 */
@Composable
fun CoachScreen(vm: CoachViewModel = viewModel(), onOpenSettings: () -> Unit = {},
                trailing: (@Composable () -> Unit)? = null, onOpenPlan: (() -> Unit)? = null,
                onOpenHistory: (() -> Unit)? = null, onOpenBreathe: (() -> Unit)? = null,
                onOpenLive: (() -> Unit)? = null, onOpenGoals: (() -> Unit)? = null,
                onGoalOnboarding: (() -> Unit)? = null, onReviewDraft: ((String, String?) -> Unit)? = null) {
    val context = LocalContext.current
    val keyVersion by vm.keyVersion.collectAsStateWithLifecycle()
    val provider by vm.provider.collectAsStateWithLifecycle()
    val customConnected by vm.customConnected.collectAsStateWithLifecycle()
    // Re-evaluate the gate whenever the stored key, provider, or custom-connect state changes.
    val configured = remember(keyVersion, provider, customConnected) { vm.isConfigured(context) }
    // #1862: a question handed over by the Today launcher sheet. Consumed once — `consume()` clears it —
    // so a recomposition cannot resend it, and only when the coach can actually send, so an unconfigured
    // handoff degrades to showing setup rather than a failed request. Swift twin: CoachView's task.
    // Opening the chat shows what the coach sent on its own (`markCoachMessagesSeen`).
    LaunchedEffect(Unit) { vm.markSeen() }
    // Closing it too, as iOS does since 2026-11-22: what arrived while the chat was open (a brief written as it
    // opened) has been read, so the floating button's dot does not outlive it.
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { vm.markSeen() } }
    LaunchedEffect(configured) {
        val handed = CoachHandoff.consume()
        // A page's question opens a chat of its own; appended to the last thread it read as part of an older talk
        // (photo round 2026-12-08).
        if (handed != null && configured) {
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { com.noop.core.CoreCoach.newConversation() }
            vm.send(context, handed)
        }
        val card = CoachHandoff.consumeCard()
        val questions = CoachHandoff.consumeCardQuestions()
        if (card != null && configured) vm.askAboutCard(context, card.first, card.second, questions)
        // Nothing handed over: the coach may open with what is due today, as on the iPhone.
        if (handed == null && card == null && configured) vm.runOpeningTurns(context)
    }
    // Same day-cycle gate as the liquid Today: the time-of-day sky settles behind the top content when the
    // user hasn't opted out; otherwise the scaffold paints the plain dark canvas.
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(context) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(context) }

    ScreenScaffold(
        // The connected chat opens on its own header row, as on iOS; the setup keeps the page title.
        title = if (configured) null else uiString(R.string.l10n_coach_screen_coach_b32c9ad3),
        trailing = trailing,
        // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the liquid sky sits behind the
        // header and the cards float over the flat canvas below. Reuses the shared LiquidScreenSky() slot
        // verbatim; when the day-cycle background is off, the scaffold paints the plain surface instead.
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way
        // down (Today / Trends / Sleep / metric-detail parity - same two prefs, same two behaviours).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
        scrollable = !configured,
    ) {
        if (!configured) {
            CoachSetup(vm = vm)
        } else {
            LaunchedEffect(provider) { vm.checkModels() }
            NewModelNotice(vm)
            CoachChat(vm = vm, onOpenSettings = onOpenSettings, onOpenPlan = onOpenPlan, onOpenHistory = onOpenHistory,
                      onOpenBreathe = onOpenBreathe, onOpenLive = onOpenLive, onOpenGoals = onOpenGoals,
                      onGoalOnboarding = onGoalOnboarding, onReviewDraft = onReviewDraft)
        }
    }
}

// MARK: - Setup (no key saved)

@Composable
internal fun CoachSetup(vm: CoachViewModel) {
    val context = LocalContext.current
    val provider by vm.provider.collectAsStateWithLifecycle()
    val model by vm.model.collectAsStateWithLifecycle()
    val catalogue by vm.catalogue.collectAsStateWithLifecycle()
    val refreshingModels by vm.refreshingModels.collectAsStateWithLifecycle(initialValue = false)
    val customBaseUrl by vm.customBaseUrl.collectAsStateWithLifecycle()
    val customAuthHeader by vm.customAuthHeader.collectAsStateWithLifecycle()
    // The setup card had no error line at all, so every way this screen can fail before a key is
    // committed failed silently: a Refresh the provider turned away, a Connect to a server that wants
    // auth. The wearer saw a button do nothing. The chat has had one since the beginning; this is the
    // half that was missing.
    val error by vm.error.collectAsStateWithLifecycle()
    var keyInput by remember(provider) { mutableStateOf("") }
    val isCustom = provider == AiProvider.CUSTOM
    val openAIKey = stringResource(R.string.coach_openai_key)

    NoopCard(padding = 20.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.Lock, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(18.dp))
                Text(uiString(R.string.l10n_coach_screen_connect_a_provider_6967f288), style = NoopType.headline, color = Palette.textPrimary)
            }
            if (provider != AiProvider.CHATGPT) Text(
                stringResource(if (isCustom) R.string.coach_connect_custom
                               else R.string.coach_connect_key),
                style = NoopType.subhead, color = Palette.textSecondary,
            )

            // Provider choice.
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Overline(stringResource(R.string.coach_setup_provider))
                // Five providers do not fit one phone width: the row scrolls, so "Custom" stays reachable.
                SegmentedPillControl(
                    modifier = Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
                    items = listOf(AiProvider.CHATGPT) + AiProvider.entries.filter { it != AiProvider.CHATGPT },
                    selection = provider,
                    label = { if (it == AiProvider.OPENAI) openAIKey else it.displayName },
                    onSelect = { vm.selectProvider(context, it) },
                )
            }

            // ChatGPT signs in through the browser instead of a key; the plan supplies its own models.
            if (provider == AiProvider.CHATGPT) {
                ChatGptAccountSection(vm)
            }

            // Server URL, Custom (local LLM) only.
            if (isCustom) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(stringResource(R.string.coach_setup_server_url))
                    OutlinedTextField(
                        value = customBaseUrl,
                        onValueChange = { vm.setCustomBaseUrl(context, it) },
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics { contentDescription = uiString(R.string.l10n_coach_screen_server_url_1d5d1eff) },
                        placeholder = { Text("http://localhost:11434/v1", style = NoopType.body, color = Palette.textTertiary) },
                        textStyle = NoopType.mono(13f),
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                        colors = coachFieldColors(),
                        shape = RoundedCornerShape(14.dp),
                    )
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.l10n_coach_screen_key_header_3f2a9b10))
                    SegmentedPillControl(
                        items = CustomAiAuthHeader.entries,
                        selection = customAuthHeader,
                        label = { it.displayName },
                        onSelect = { vm.setCustomAuthHeader(context, it) },
                    )
                    Text(
                        uiString(R.string.l10n_coach_screen_use_bearer_for_most_local_servers_4429ab64),
                        style = NoopType.footnote,
                        color = Palette.textSecondary,
                    )
                }
            }

            // Only local servers can list models before a key is saved.
            if (isCustom) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Overline(stringResource(R.string.coach_setup_model))
                    Spacer(Modifier.weight(1f))
                    RefreshModelsButton(
                        refreshing = refreshingModels,
                        enabled = customBaseUrl.isNotBlank(),
                        onClick = vm::refreshModels,
                    )
                }
                ModelPicker(
                    models = catalogue.models,
                    selected = model,
                    onSelect = vm::selectModel,
                )
            }

            // Masked key field, optional for a local Custom server.
            if (provider != AiProvider.CHATGPT) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Overline(stringResource(if (isCustom) R.string.coach_setup_key_optional else R.string.coach_setup_key))
                CoachKeyField(
                    value = keyInput,
                    onValueChange = { keyInput = it },
                    placeholder = if (isCustom) uiString(R.string.cx_only_if_your_server_requires)
                                  else stringResource(R.string.coach_paste_key, provider.displayName),
                )
            }

            // Connect (Custom) / Save key (cloud).
            if (isCustom) {
                CoachPrimaryButton(
                    label = uiString(R.string.l10n_coach_screen_connect_b65463cb),
                    enabled = customBaseUrl.isNotBlank(),
                    onClick = {
                        if (keyInput.isNotBlank()) vm.saveKey(context, keyInput)
                        vm.connectCustom(context)
                    },
                )
            } else if (provider != AiProvider.CHATGPT) {
                CoachPrimaryButton(
                    label = uiString(R.string.l10n_coach_screen_save_key_f5216b3a),
                    enabled = keyInput.isNotBlank(),
                    onClick = { vm.saveKey(context, keyInput) },
                )
            }

            // Whatever the last attempt from THIS card ran into. No repair affordance beside it:
            // unlike the chat, the key field is already on screen, which is the whole point of the card.
            val errorMsg = error
            if (errorMsg != null) {
                Text(
                    errorMsg,
                    style = NoopType.subhead,
                    color = Palette.statusCritical,
                    modifier = Modifier.semantics {
                        contentDescription = uiString(R.string.l10n_coach_screen_coach_error_error_ad9c8c46, errorMsg)
                    },
                )
            }

            // Privacy note, one line, always visible.
            PrivacyNote(local = isCustom)
        }
    }
}

// MARK: - Chat (key saved)

@Composable
private fun CoachChat(vm: CoachViewModel, onOpenSettings: () -> Unit, onOpenPlan: (() -> Unit)? = null,
                      onOpenHistory: (() -> Unit)? = null, onOpenBreathe: (() -> Unit)? = null,
                      onOpenLive: (() -> Unit)? = null, onOpenGoals: (() -> Unit)? = null,
                      onGoalOnboarding: (() -> Unit)? = null, onReviewDraft: ((String, String?) -> Unit)? = null) {
    val context = LocalContext.current
    val messages by vm.messages.collectAsStateWithLifecycle()
    val sending by vm.sending.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    // Also controls the editor's rejection hint when the wearer opens Update key manually.
    val keyRejected by vm.keyRejected.collectAsStateWithLifecycle()
    val provider by vm.provider.collectAsStateWithLifecycle()
    val model by vm.model.collectAsStateWithLifecycle()
    val suggestions by vm.suggestions.collectAsStateWithLifecycle()
    val coachName by vm.coachName.collectAsStateWithLifecycle()
    val recovery by vm.recovery.collectAsStateWithLifecycle()
    val canDeepen by vm.canDeepen.collectAsStateWithLifecycle()
    val chrome by vm.chrome.collectAsStateWithLifecycle()
    // The first-use note, once, before the first conversation (`CoachFirstUseSheet`); "more" opens the full page.
    val info by vm.info.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { vm.loadInfo() }
    var infoOpen by remember { mutableStateOf(false) }
    info?.takeIf { !it.acknowledged }?.let { i ->
        if (infoOpen) {
            androidx.compose.ui.window.Dialog(onDismissRequest = { infoOpen = false }) {
                // Done stays below the scrolling text, so it is reachable without reading to the end.
                Column(Modifier.clip(RoundedCornerShape(18.dp)).background(Palette.surfaceBase).padding(20.dp)) {
                    Column(Modifier.weight(1f, fill = false).verticalScroll(androidx.compose.foundation.rememberScrollState())) {
                        CoachInfoPage(vm)
                    }
                    TextButton(onClick = { infoOpen = false }, modifier = Modifier.align(Alignment.End)) { Text(i.done) }
                }
            }
        } else {
            CoachFirstUseNote(i, onMore = { infoOpen = true }, onGotIt = { vm.loadInfo(acknowledge = true) })
        }
    }
    // The drafts the coach left for review (`hasPendingDraft`), read again whenever a reply finishes.
    var drafts by remember { mutableStateOf<com.noop.core.CoreCoachDrafts.Drafts?>(null) }
    LaunchedEffect(sending) {
        if (!sending) drafts = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreCoachDrafts.drafts(context)
        }
    }
    // The goal setup, offered once to a coach with no goal yet, after the first-use note (`goalOnboarding`).
    val acknowledged = info?.acknowledged == true
    LaunchedEffect(acknowledged) {
        if (!acknowledged || onGoalOnboarding == null) return@LaunchedEffect
        val offer = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreGoalOnboarding.run(com.noop.core.CoreGoalOnboarding.Draft(), 0.0)?.offer
        }
        if (offer == true) onGoalOnboarding()
    }
    // The plan dot and the consent hint change on the pages this chat opens, so read them again on every return.
    LaunchedEffect(Unit) { vm.loadCoachName(); vm.refreshChrome() }
    // K15: the composer draft is persisted to SharedPreferences so it survives an app relaunch.
    // Restored on first composition, saved on every change. Keyed identically to the iOS twin.
    val draftPrefs = remember { context.getSharedPreferences("noop_coach_draft", android.content.Context.MODE_PRIVATE) }
    // A sentence handed over to finish (the planner's "Tell the coach about you") replaces the stored draft.
    var input by remember { mutableStateOf(CoachHandoff.consumeComposer() ?: draftPrefs.getString("draft", "") ?: "") }
    // K2: confirmation gate for the destructive "Clear conversation" action.
    var showClearConfirm by remember { mutableStateOf(false) }
    // The corrected key, typed into the editor the rejection message opens. Separate from `input` so a
    // half-typed question is not lost while fixing the key, and cleared on save so a secret does not
    // sit in composition state after it has been stored.
    var keyFix by remember { mutableStateOf("") }
    var showKeyEditor by remember { mutableStateOf(false) }

    // Refresh the contextual chips whenever the chat empties (so a fresh sync updates them) and
    // once on first show. Best-effort; the VM falls back to the generic set on any failure.
    LaunchedEffect(messages.isEmpty()) {
        if (messages.isEmpty()) vm.refreshSuggestions()
    }

    // K14: vibrate when a reply arrives (sending goes true → false with messages present).
    var wasSending by remember { mutableStateOf(false) }
    LaunchedEffect(sending) {
        if (wasSending && !sending && messages.isNotEmpty()) {
            val vibrator = context.getSystemService(android.content.Context.VIBRATOR_SERVICE)
                as android.os.Vibrator
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                vibrator.vibrate(
                    android.os.VibrationEffect.createOneShot(50, android.os.VibrationEffect.DEFAULT_AMPLITUDE)
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(50)
            }
        }
        wasSending = sending
    }

    // K2 + K5 ordering matters and both gate on an EMPTY transcript, so this is ONE coroutine,
    // sequential: restore whatever the prior launch persisted FIRST, retire it if it belongs to an
    // earlier day, THEN surface a brief the scheduled notification already generated (if any) — so K5
    // never overwrites K2's restore, and never appends a duplicate brief onto a transcript K2 just
    // repopulated.
    LaunchedEffect(Unit) {
        vm.loadPersistedMessagesIfNeeded()
        // The load runs once per PROCESS, so on a process kept alive overnight it returns without
        // re-checking the day and leaves yesterday's chat in memory, which K5 then refuses to replace.
        // Retiring here is what lets today's brief reach the screen at all (#2087).
        vm.retireStaleConversationIfNeeded()
        // loadBriefSettings is NOT called here any more: it only populates the brief's UI state, which
        // CoachSettingsScreen owns since #2243, and consumeScheduledBriefIfAny reads storage directly.
        vm.consumeScheduledBriefIfAny(context)
    }

    val identity by vm.identity.collectAsStateWithLifecycle()
    // The transcript scrolls under a still header and composer, as on iOS, and follows the newest words while
    // the wearer is at the bottom; scrolled up to read, it stays put and a button jumps back (A8).
    val transcript = androidx.compose.foundation.rememberScrollState()
    val atBottom = transcript.maxValue - transcript.value < 240
    var followLatest by remember { mutableStateOf(true) }
    LaunchedEffect(atBottom) { if (atBottom) followLatest = true }
    LaunchedEffect(transcript.isScrollInProgress) { if (transcript.isScrollInProgress && !atBottom) followLatest = false }
    LaunchedEffect(messages.size, messages.lastOrNull()?.text?.length, sending, transcript.maxValue) {
        if (followLatest) transcript.animateScrollTo(transcript.maxValue)
    }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    // B7: search in the open chat; matches stay bright, the rest dims, and the arrows step through them.
    var searching by remember { mutableStateOf(false) }
    var searchText by remember { mutableStateOf("") }
    var searchIndex by remember { mutableStateOf(0) }
    val offsets = remember { mutableMapOf<String, Int>() }
    val matches = if (searching && searchText.isNotBlank())
        messages.filter { it.text.contains(searchText.trim(), ignoreCase = true) }.map { it.id } else emptyList()
    fun jumpToMatch(index: Int) {
        if (matches.isEmpty()) return
        searchIndex = ((index % matches.size) + matches.size) % matches.size
        followLatest = false
        offsets[matches[searchIndex]]?.let { y -> scope.launch { transcript.animateScrollTo((y - 120).coerceAtLeast(0)) } }
    }
    // B10: the passage being quoted, the reply it is picked from, and B1: the photo waiting to go.
    var quotedPassage by remember { mutableStateOf<String?>(null) }
    var passageSource by remember { mutableStateOf<ChatMsg?>(null) }
    var pendingPhoto by remember { mutableStateOf<ByteArray?>(null) }
    // B2: read a new reply aloud when the wearer asked for that in the Chat settings.
    var autoRead by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        autoRead = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { CoreCoach.chatPrefs()?.autoReadAloud } ?: false
    }
    var readWasSending by remember { mutableStateOf(false) }
    LaunchedEffect(sending) {
        if (readWasSending && !sending && autoRead) {
            messages.lastOrNull()?.takeIf { it.role == "assistant" && it.text.isNotBlank() }
                ?.let { CoachSpeakerAndroid.speak(context, it.id, it.text) }
        }
        readWasSending = sending
    }
    val shareChat: () -> Unit = {
        scope.launch {
            val text = vm.exportChat()
            if (text.isNotBlank()) {
                val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"; putExtra(android.content.Intent.EXTRA_TEXT, text)
                }
                context.startActivity(android.content.Intent.createChooser(send, null))
            }
        }
    }
    androidx.compose.runtime.CompositionLocalProvider(LocalCoachIdentity provides identity) {
    Column(Modifier.fillMaxSize().imePadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {

        // One compact glass row, as the iOS chat header: the coach's avatar (breathing while a reply is
        // written), its name with "Thinking…" in place of the provider line, New chat, and the rest in an
        // overflow menu. The plan book and history come in through the host's `trailing` slot.
        CoachHeaderRow(
            sending = sending,
            title = coachName.ifEmpty { uiString(R.string.l10n_coach_screen_coach_b32c9ad3) },
            providerLine = stringResource(R.string.coach_your_coach),
            canStartNew = messages.isNotEmpty() && !sending,
            onPlan = onOpenPlan,
            planWaiting = chrome.planWaiting,
            planLabel = chrome.planLabel,
            onHistory = onOpenHistory,
            onGoals = onOpenGoals,
            onNew = { vm.clearConversation() },
            onSettings = onOpenSettings,
            onUpdateKey = { showKeyEditor = !showKeyEditor; if (!showKeyEditor) keyFix = "" },
            onDisconnect = { vm.disconnect(context) },
            showPortrait = transcript.value > 420,
            chrome = chrome,
            onSearch = if (messages.isEmpty()) null else ({ searching = !searching; searchText = ""; searchIndex = 0 }),
            onTopic = { vm.setTopic(it) },
            onLength = { vm.setChatVerbosity(it) },
            onShareChat = if (messages.isEmpty() || chrome.isPrivate) null else shareChat,
            onNewPrivate = { vm.newPrivateChat() },
        )
        if (searching) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedTextField(
                    value = searchText, onValueChange = { searchText = it; searchIndex = 0 }, singleLine = true,
                    placeholder = { Text(chrome.w(CW.search)) },
                    leadingIcon = { Icon(Icons.Filled.Search, null) },
                    modifier = Modifier.weight(1f), colors = coachFieldColors(),
                )
                val counter = if (matches.isEmpty()) "0" else "${searchIndex + 1}/${matches.size}"
                Text(counter, style = NoopType.caption,
                     color = Palette.textSecondary)
                Icon(Icons.Filled.KeyboardArrowUp, contentDescription = chrome.w(CW.previousMatch),
                     tint = Palette.textSecondary,
                     modifier = Modifier.clip(CircleShape).clickable(enabled = matches.isNotEmpty()) { jumpToMatch(searchIndex - 1) }.padding(4.dp))
                Icon(Icons.Filled.KeyboardArrowDown, contentDescription = chrome.w(CW.nextMatch),
                     tint = Palette.textSecondary,
                     modifier = Modifier.clip(CircleShape).clickable(enabled = matches.isNotEmpty()) { jumpToMatch(searchIndex + 1) }.padding(4.dp))
                TextButton(onClick = { searching = false; searchText = "" }) { Text(chrome.w(CW.done)) }
            }
            LaunchedEffect(searchText) { if (matches.isNotEmpty()) jumpToMatch(0) }
        }

        if (showClearConfirm) {
            AlertDialog(
                onDismissRequest = { showClearConfirm = false },
                title = { Text(stringResource(R.string.coach_clear_conversation_confirm)) },
                text = { Text(stringResource(R.string.coach_clear_conversation_message)) },
                confirmButton = {
                    TextButton(onClick = { vm.clearConversation(); showClearConfirm = false }) {
                        Text(stringResource(R.string.coach_clear_action), color = Palette.statusCritical)
                    }
                },
                dismissButton = {
                    TextButton(onClick = { showClearConfirm = false }) { Text(stringResource(R.string.l10n_coach_screen_cancel_77dfd213)) }
                },
            )
        }

        Box(Modifier.weight(1f).fillMaxWidth()) {
        Column(Modifier.fillMaxSize().verticalScroll(transcript), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        // A1: the large portrait at the top of every chat; the header's small one takes over once it scrolled away.
        val shownName = coachName.ifEmpty { uiString(R.string.l10n_coach_screen_coach_b32c9ad3) }
        CoachChatHeroAndroid(
            name = shownName,
            line = if (chrome.isPrivate) chrome.w(CW.privateLine)
                   else stringResource(R.string.coach_your_coach),
            isPrivate = chrome.isPrivate, breathing = sending,
        )
        // Transcript or empty-state with suggested prompts.
        if (messages.isEmpty()) {
            // A7: the greeting question, what the chat is for, a topic to start in, and the starters.
            Column(
                Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(chrome.greeting.ifEmpty { stringResource(R.string.coach_hi_im, shownName) },
                     style = NoopType.headline, color = Palette.textPrimary,
                     textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                Text(if (chrome.isPrivate) chrome.w(CW.privateIntro)
                     else chrome.w(CW.intro, stringResource(R.string.coach_empty_intro)),
                     style = NoopType.subhead, color = Palette.textSecondary,
                     textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                CoachTopicChipsAndroid(chrome) { vm.setTopic(it) }
            }
            if (sending) CoachThinkingLineAndroid(chrome.thinkingLine ?: uiString(R.string.l10n_coach_screen_thinking_a60d9c9c), chrome.memoryLine)
            // A page's own questions (its header's coach button) come before the general starters, as on iOS.
            if (chrome.showSuggestions) SuggestedPrompts(prompts = chrome.cardSuggestions.ifEmpty { suggestions }, onPick = { input = it })
            if (onOpenHistory != null && !chrome.isPrivate) {
                TextButton(onClick = onOpenHistory, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                    Text(chrome.w(CW.earlierChats))
                }
            }
        } else {
            Column(Modifier.fillMaxWidth()) {
                val lastAssistant = messages.lastOrNull { it.role == "assistant" }?.id
                val lastUser = messages.lastOrNull { it.role == "user" }?.id
                messages.forEachIndexed { index, msg ->
                    val previous = messages.getOrNull(index - 1)
                    val continuation = msg.role == "assistant" && previous?.role == "assistant"
                    if (index > 0) Spacer(Modifier.height(if (continuation) 6.dp else 16.dp))
                    // A time stamp before the first turn and wherever more than half an hour passed (`timeSeparator`).
                    if (msg.date > 0 && (previous == null || previous.date <= 0 || msg.date - previous.date > 30 * 60)) {
                        TimeSeparator(msg.date)
                        Spacer(Modifier.height(10.dp))
                    }
                    val dimmed = searching && searchText.isNotBlank() && msg.id !in matches
                    Box(Modifier
                        .onGloballyPositioned { offsets[msg.id] = it.positionInParent().y.toInt() }
                        .graphicsLayer { alpha = if (dimmed) 0.3f else 1f }) {
                        ChatBubble(
                            msg, vm, groupStart = msg.role == "assistant" && !continuation,
                            isLastAssistant = msg.id == lastAssistant, isLastUser = msg.id == lastUser,
                            sending = sending, canDeepen = canDeepen, onReclaim = { q -> input = q },
                            receiptLabels = chrome.receiptLabels, chrome = chrome, coachName = shownName,
                            onQuote = { passageSource = msg },
                        )
                    }
                }
                // A5: what the coach is doing until the reply's first words arrive; then the reply itself streams.
                if ((sending || chrome.transcribing) && messages.lastOrNull()?.role != "assistant") {
                    Spacer(Modifier.height(16.dp))
                    CoachThinkingLineAndroid(chrome.thinkingLine ?: uiString(R.string.l10n_coach_screen_thinking_a60d9c9c), chrome.memoryLine)
                }
                Spacer(Modifier.height(10.dp))
                // K7: follow-up suggestion chips after each assistant reply (when not mid-send); right after a
                // card read the engine's metric-specific ones come first, as on iOS.
                if (!sending && messages.isNotEmpty() && messages.last().role == "assistant") {
                    ActionRow(chrome.actionLabels, onBreathe = onOpenBreathe, onLive = onOpenLive, onSchedule = onOpenPlan,
                              drafts = drafts, onReview = onReviewDraft)
                    Spacer(Modifier.height(10.dp))
                    if (chrome.showSuggestions) {
                        // Never offer what this chat already asked (photo round 2026-12-08).
                        val asked = messages.filter { it.role == "user" }.map { it.text.trim() }.toSet()
                        SuggestedPrompts(prompts = chrome.cardSuggestions.ifEmpty { vm.followUpSuggestions }.filterNot { it.trim() in asked },
                                         onPick = { input = it })
                    }
                }
            }
        }

        // Error line (red). Capture into a stable local first: `error` is a state-backed nullable, and
        // the `semantics {}` contentDescription is a DEFERRED closure run later during the accessibility
        // pass — by then a recomposition can have cleared `error`, so `error!!` inside the lambda would
        // NPE (#1074). The local `errorMsg` is a fixed non-null snapshot the lambda can't null out from
        // under it.
        // The standing hint that answers are generic while data access is off (`consentOffBanner`).
        if (!chrome.dataConsent && chrome.consentOff.isNotEmpty()) ConsentOffBanner(chrome, onOpenSettings)

        val errorMsg = error
        if (errorMsg != null) {
            // As the iOS error banner: what went wrong, then the way forward the typed error offers.
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Filled.Warning, contentDescription = null, tint = Palette.statusCritical, modifier = Modifier.size(18.dp))
                    // The red stays on the mark, as iOS (calm-chrome round, 2026-12-14).
                    Text(
                        errorMsg,
                        style = NoopType.subhead,
                        color = Palette.textPrimary,
                        modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_coach_screen_coach_error_error_ad9c8c46, errorMsg) },
                    )
                }
                when (recovery?.first) {
                    "reauthenticate" -> Text(
                        stringResource(R.string.coach_enter_key_again), style = NoopType.footnote, color = Palette.accent,
                        modifier = Modifier.clip(RoundedCornerShape(50)).clickable { showKeyEditor = true }.padding(vertical = 4.dp),
                    )
                    "retry", null -> RetryButton(recovery?.second, enabled = !sending) { vm.regenerate() }
                    else -> Unit
                }
            }
        }
        if (keyRejected || showKeyEditor) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (keyRejected) {
                    Text(
                        uiString(R.string.coach_key_rejected_hint),
                        style = NoopType.footnote,
                        color = Palette.textSecondary,
                    )
                }
                CoachKeyField(
                    value = keyFix,
                    onValueChange = { keyFix = it },
                    placeholder = uiString(R.string.coach_key_rejected_placeholder, provider.displayName),
                )
                CoachPrimaryButton(
                    label = uiString(R.string.coach_key_rejected_action),
                    enabled = keyFix.isNotBlank(),
                    onClick = {
                        vm.saveKey(context, keyFix)
                        keyFix = ""
                        showKeyEditor = false
                    },
                )
                if (showKeyEditor && !keyRejected) {
                    TextButton(onClick = { showKeyEditor = false; keyFix = "" }) {
                        Text(stringResource(R.string.l10n_coach_screen_cancel_77dfd213))
                    }
                }
            }
        }

        }
        // A8: back to the newest message after scrolling up to read.
        if (!atBottom && messages.isNotEmpty()) {
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = chrome.w(CW.jumpLatest),
                 tint = Palette.textPrimary,
                 modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 8.dp).size(40.dp).clip(CircleShape)
                     .background(Palette.surfaceBase.copy(alpha = 0.9f))
                     .border(1.dp, Palette.textPrimary.copy(alpha = 0.16f), CircleShape)
                     .clickable { followLatest = true; scope.launch { transcript.animateScrollTo(transcript.maxValue) } }
                     .padding(8.dp))
        }
        }

        passageSource?.let { source ->
            CoachPassagePickerAndroid(source.text, chrome, onPick = { quotedPassage = it; passageSource = null },
                                      onDismiss = { passageSource = null })
        }

        // B14, B10, B1: what waits over the composer: questions to send after this reply, a quote, a photo.
        if (chrome.queued.isNotEmpty() || quotedPassage != null || pendingPhoto != null) {
            Row(Modifier.fillMaxWidth().horizontalScroll(androidx.compose.foundation.rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                chrome.queued.forEachIndexed { i, q ->
                    CoachComposerChipAndroid("${chrome.w(CW.waiting)}: $q", chrome.w(CW.remove)) {
                        vm.removeQueued(i)
                    }
                }
                quotedPassage?.let { CoachComposerChipAndroid("“$it”", chrome.w(CW.remove)) { quotedPassage = null } }
                if (pendingPhoto != null) {
                    CoachComposerChipAndroid(chrome.w(CW.photo), chrome.w(CW.remove)) { pendingPhoto = null }
                }
            }
        }
        // What leaves the device with the photo, said while it is about to leave (iOS `sendingNotice`).
        if (pendingPhoto != null) SendingHint(chrome.sendingHints["photo"])

        // A6: one pill: plus (photos), the field, the mic (voice message or dictation), and send, stop or queue.
        MicComposerRow(
            input = input,
            onInputChange = {
                input = it
                // K15: persist the draft so it survives an app relaunch.
                draftPrefs.edit().putString("draft", it).apply()
                if (error != null) vm.clearError()
            },
            sending = sending,
            chrome = chrome,
            hasAttachment = pendingPhoto != null || quotedPassage != null,
            onPhoto = { pendingPhoto = it },
            onVoiceMessage = { wav -> vm.sendVoice(context, wav, "") },
            onStop = { vm.stopReply() },
            onSend = {
                val typed = input.trim()
                val photo = pendingPhoto
                val quote = quotedPassage
                when {
                    sending && typed.isNotEmpty() -> vm.enqueue(typed)
                    photo != null -> vm.sendPhoto(context, photo, typed)
                    quote != null -> vm.send(context, coachQuoted(quote, typed.ifEmpty { "?" }))
                    else -> vm.send(context, typed)
                }
                pendingPhoto = null
                quotedPassage = null
                input = ""
                followLatest = true
                // K15: clear the persisted draft on send.
                draftPrefs.edit().remove("draft").apply()
            },
        )

        // K12: rough token estimate shown when the draft is non-empty.
        if (input.isNotBlank()) {
            vm.estimatedTokens(input)?.let { tokens ->
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
                    horizontalArrangement = Arrangement.Start,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        imageVector = Icons.Filled.Speed,
                        contentDescription = null,
                        modifier = Modifier.size(10.dp),
                        tint = Palette.textTertiary,
                    )
                    Spacer(modifier = Modifier.width(4.dp))
                    Text(
                        stringResource(R.string.coach_token_estimate, tokens),
                        style = NoopType.caption,
                        color = Palette.textTertiary,
                    )
                    if (tokens > 8000) {
                        Text(
                            stringResource(R.string.coach_token_warning),
                            style = NoopType.caption,
                            color = Palette.textTertiary,
                        )
                    }
                }
            }
        }

        // Privacy note repeated under the input so it's always on screen.
        PrivacyNote(local = provider == AiProvider.CUSTOM)
    }
    }
}

// MARK: - Chat bubbles

/** The coach's face, breathing while a reply is written, from the identity the chat provides. */
@Composable
internal fun CoachAvatar(size: androidx.compose.ui.unit.Dp, breathing: Boolean = false) {
    // Held still under battery saver or reduced motion, as iOS holds the avatar still under Reduce Motion.
    val pulse = if (breathing && !rememberPoseStill()) {
        val transition = androidx.compose.animation.core.rememberInfiniteTransition(label = "coachBreath")
        transition.animateFloat(
            initialValue = 1f, targetValue = 1.06f,
            animationSpec = androidx.compose.animation.core.infiniteRepeatable(
                androidx.compose.animation.core.tween(1100), androidx.compose.animation.core.RepeatMode.Reverse),
            label = "coachBreathScale",
        ).value
    } else 1f
    Box(Modifier.graphicsLayer { scaleX = pulse; scaleY = pulse }) {
        CoachIdentityAvatar(LocalCoachIdentity.current, size)
    }
}

/** The iOS chat header: avatar, the chat's name with what the coach is doing under it, New chat, overflow. */
@Composable
private fun CoachHeaderRow(
    sending: Boolean,
    title: String,
    providerLine: String,
    canStartNew: Boolean,
    onPlan: (() -> Unit)?,
    planWaiting: Int = 0,
    planLabel: String = "",
    onHistory: (() -> Unit)?,
    onGoals: (() -> Unit)? = null,
    onNew: () -> Unit,
    onSettings: () -> Unit,
    onUpdateKey: () -> Unit,
    onDisconnect: () -> Unit,
    showPortrait: Boolean = true,
    chrome: CoreCoach.Chrome = CoreCoach.Chrome(),
    onSearch: (() -> Unit)? = null,
    onTopic: (String?) -> Unit = {},
    onLength: (String?) -> Unit = {},
    onShareChat: (() -> Unit)? = null,
    onNewPrivate: (() -> Unit)? = null,
) {
    var menu by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(28.dp))
            .background(Palette.surfaceBase.copy(alpha = 0.32f))
            .border(1.dp, Palette.textPrimary.copy(alpha = 0.18f), RoundedCornerShape(28.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // A1: the portrait moves into the header once the large one at the top of the chat scrolled away.
        val portraitAlpha by androidx.compose.animation.core.animateFloatAsState(if (showPortrait) 1f else 0f, label = "portrait")
        Box(Modifier.graphicsLayer { alpha = portraitAlpha }.clip(CircleShape).clickable(onClick = onSettings)
                .semantics { contentDescription = uiString(R.string.coach_settings) }) {
            CoachAvatar(size = 36.dp, breathing = sending)
        }
        Column(Modifier.weight(1f)) {
            // The page title already says "Coach"; the row names what answers: the model, then its provider.
            Text(title, style = NoopType.headline, color = Palette.textPrimary, maxLines = 1,
                 overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)

            // One fixed-height line: "Thinking…" takes the provider line's place, so the header never grows.
            Text(if (sending) uiString(R.string.l10n_coach_screen_thinking_a60d9c9c)
                 else if (chrome.isPrivate) chrome.w(CW.privateLine) else providerLine,
                 style = NoopType.footnote, color = if (sending || chrome.isPrivate) Palette.accent else Palette.textTertiary,
                 maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
        if (onPlan != null) {
            // The dot means a suggestion waits for the wearer's answer, as on iOS.
            Box(Modifier.clip(CircleShape).clickable(onClick = onPlan).padding(6.dp)
                    .semantics { contentDescription = planLabel.ifEmpty { uiString(R.string.forge_cp_title) } }) {
                Icon(Icons.Filled.CalendarMonth, contentDescription = null,
                     tint = if (planWaiting > 0) Palette.accent else Palette.textSecondary, modifier = Modifier.size(22.dp))
                if (planWaiting > 0) {
                    Box(Modifier.align(Alignment.TopEnd).offset(x = 3.dp, y = (-2).dp).size(6.dp).clip(CircleShape)
                            .background(Palette.accent))
                }
            }
        }
        if (onSearch != null) {
            Icon(Icons.Filled.Search, contentDescription = chrome.w(CW.search), tint = Palette.textSecondary,
                 modifier = Modifier.clip(CircleShape).clickable(onClick = onSearch).padding(6.dp).size(22.dp))
        }
        Icon(
            Icons.Filled.EditNote,
            contentDescription = stringResource(R.string.coach_new_chat),
            tint = if (canStartNew) Palette.statusPositive else Palette.textTertiary.copy(alpha = 0.5f),
            modifier = Modifier.clip(CircleShape)
                .clickable(enabled = canStartNew, onClick = onNew).padding(6.dp).size(22.dp),
        )
        Box {
            Icon(
                Icons.Filled.MoreHoriz,
                contentDescription = stringResource(R.string.coach_more_actions),
                tint = Palette.textSecondary,
                modifier = Modifier.clip(CircleShape).clickable { menu = true }.padding(6.dp).size(22.dp),
            )
            var sub by remember { mutableStateOf<String?>(null) }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false; sub = null }) {
                // B5, B6, B13, B12: the open chat's topic and reply length, sharing it, a private chat.
                when (sub) {
                    "topic" -> {
                        DropdownMenuItem(text = { Text(chrome.w(CW.anyTopic)) }, onClick = { menu = false; sub = null; onTopic(null) },
                                         trailingIcon = { if (chrome.topic == null) Icon(Icons.Filled.Check, null) })
                        chrome.topics.forEach { (id, label) ->
                            DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; sub = null; onTopic(id) },
                                             trailingIcon = { if (chrome.topic == id) Icon(Icons.Filled.Check, null) })
                        }
                        return@DropdownMenu
                    }
                    "length" -> {
                        DropdownMenuItem(text = { Text(chrome.w(CW.asSettings)) },
                                         onClick = { menu = false; sub = null; onLength(null) },
                                         trailingIcon = { if (chrome.chatVerbosity == null) Icon(Icons.Filled.Check, null) })
                        chrome.verbosities.forEach { (id, label) ->
                            DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; sub = null; onLength(id) },
                                             trailingIcon = { if (chrome.chatVerbosity == id) Icon(Icons.Filled.Check, null) })
                        }
                        return@DropdownMenu
                    }
                }
                DropdownMenuItem(text = { Text(chrome.w(CW.topic)) }, onClick = { sub = "topic" },
                                 leadingIcon = { Icon(Icons.Filled.Label, null) },
                                 trailingIcon = { chrome.topics.firstOrNull { it.first == chrome.topic }?.let { Text(it.second, style = NoopType.caption) } })
                DropdownMenuItem(text = { Text(chrome.w(CW.length)) }, onClick = { sub = "length" },
                                 leadingIcon = { Icon(Icons.Filled.ShortText, null) })
                if (onShareChat != null) {
                    DropdownMenuItem(text = { Text(chrome.w(CW.shareChat)) }, onClick = { menu = false; onShareChat() },
                                     leadingIcon = { Icon(Icons.Filled.Share, null) })
                }
                if (onNewPrivate != null) {
                    DropdownMenuItem(text = { Text(chrome.w(CW.newPrivate)) }, onClick = { menu = false; onNewPrivate() },
                                     leadingIcon = { Icon(Icons.Filled.VisibilityOff, null) })
                }
                androidx.compose.material3.HorizontalDivider()
                if (onHistory != null) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.coach_history)) }, onClick = { menu = false; onHistory() })
                }
                // The goal and its journey, as the iOS chat's overflow offers them.
                if (onGoals != null) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.coach_goals_journey)) }, onClick = { menu = false; onGoals() })
                }
                DropdownMenuItem(text = { Text(uiString(R.string.coach_settings)) }, onClick = { menu = false; onSettings() })
                DropdownMenuItem(text = { Text(uiString(R.string.coach_key_rejected_action)) }, onClick = { menu = false; onUpdateKey() })
                DropdownMenuItem(text = { Text(uiString(R.string.l10n_coach_screen_disconnect_ed28e068)) },
                                 onClick = { menu = false; onDisconnect() })
            }
        }
    }
}

/**
 * One turn, in the iOS chat's shape. The question is a bubble in the accent colour with its sender-side
 * corner pulled tight; the coach's reply has NO bubble, it is text to read beside the coach's avatar, shown
 * once at the top of a run of replies. Long-press for Copy, Share and (on a reply) Save to journal.
 */
@Composable
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private fun ChatBubble(msg: ChatMsg, vm: CoachViewModel, groupStart: Boolean = true, isLastAssistant: Boolean = false,
                       isLastUser: Boolean = false, sending: Boolean = false, canDeepen: Boolean = false,
                       onReclaim: (String) -> Unit = {}, receiptLabels: Map<String, String> = emptyMap(),
                       chrome: CoreCoach.Chrome = CoreCoach.Chrome(), coachName: String = "", onQuote: () -> Unit = {}) {
    val isUser = msg.role == "user"
    val context = LocalContext.current
    val clipboardManager = androidx.compose.ui.platform.LocalClipboardManager.current
    var showMenu by remember { mutableStateOf(false) }
    val longPress = Modifier.combinedClickable(
        interactionSource = remember { MutableInteractionSource() }, indication = null,
        onClick = {}, onLongClick = { showMenu = true },
    )
    val menu: @Composable () -> Unit = {
        DropdownMenu(expanded = showMenu, onDismissRequest = { showMenu = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.coach_copy_action)) },
                onClick = {
                    clipboardManager.setText(androidx.compose.ui.text.AnnotatedString(msg.text))
                    showMenu = false
                },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.coach_share_action)) },
                onClick = {
                    val sendIntent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(android.content.Intent.EXTRA_TEXT, msg.text)
                    }
                    context.startActivity(android.content.Intent.createChooser(sendIntent, "Share Coach advice"))
                    showMenu = false
                },
            )
            if (!isUser) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.coach_save_to_journal)) },
                    onClick = { vm.saveAdviceToJournal(msg.text); showMenu = false },
                )
            }
            // Only the last reply can be regenerated and only the last question taken back, as on iOS: doing
            // either further up would silently drop every exchange after it.
            if (!isUser && isLastAssistant && !sending) {
                DropdownMenuItem(text = { Text(stringResource(R.string.coach_regenerate)) },
                                 onClick = { showMenu = false; vm.regenerate() })
                if (canDeepen) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.coach_look_closer)) },
                                     onClick = { showMenu = false; vm.regenerate(deeper = true) })
                }
            }
            if (!isUser) {
                DropdownMenuItem(text = { Text(chrome.w(CW.quote)) },
                                 onClick = { showMenu = false; onQuote() })
            }
            // B8: any question can be edited; an older one opens a new chat from there, so this one stays.
            if (isUser && !sending && msg.voicePath == null && msg.photoPath == null) {
                DropdownMenuItem(
                    text = { Text(if (isLastUser) stringResource(R.string.coach_edit_ask_again)
                                  else chrome.w(CW.editBranch)) },
                    onClick = { showMenu = false; vm.editQuestion(msg.id, onReclaim) },
                )
            }
        }
    }
    if (isUser) {
        val shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp, bottomEnd = 6.dp, bottomStart = 20.dp)
        Row(Modifier.fillMaxWidth()) {
            Spacer(Modifier.weight(1f).widthIn(min = 32.dp))
            // A3: a calm tint of the accent with the ordinary text colour, so the coach's words lead the page.
            Box(
                Modifier
                    .widthIn(max = 340.dp)
                    .clip(shape)
                    .background(Palette.accent.copy(alpha = 0.14f))
                    .then(longPress)
                    .padding(horizontal = 16.dp, vertical = 12.dp)
                    .semantics { contentDescription = uiString(R.string.coach_you_said, msg.text) },
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    msg.photoPath?.let { CoachPhotoThumbAndroid(it) }
                    msg.voicePath?.let { CoachVoiceBubbleAndroid(it, chrome) }
                    coachQuotedPassage(msg.text)?.let { quote ->
                        val quoted = "“$quote”"
                        Text(quoted, style = NoopType.footnote, color = Palette.textSecondary, maxLines = 3,
                             overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                             modifier = Modifier.padding(start = 8.dp))
                    }
                    Text(coachShownQuestion(msg.text), style = NoopType.body, color = Palette.textPrimary)
                }
                menu()
            }
        }
    } else {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            // "The coach got in touch": an unprompted message would otherwise read as a reply to nothing.
            msg.gotInTouch?.let {
                Text(it, style = NoopType.caption, color = Palette.textTertiary, modifier = Modifier.padding(start = 48.dp))
            }
            // A2: a bigger portrait and the coach's name at the start of a run of replies.
            if (groupStart && coachName.isNotEmpty()) {
                Text(coachName, style = NoopType.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                     color = Palette.textSecondary, modifier = Modifier.padding(start = 48.dp))
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (groupStart) CoachAvatar(size = 40.dp) else Spacer(Modifier.width(40.dp))
                Box(Modifier.weight(1f).widthIn(max = 640.dp).then(longPress).padding(vertical = 2.dp)) {
                    when {
                        msg.chart != null -> ChatChart(msg.chart)
                        msg.card != null -> ChatCard(msg.card)
                        // Render the Coach's Markdown (bold/lists/headings) instead of raw symbols (#149), with the
                        // caret under the reply while it is still being written (`CoachStreamCaret`).
                        else -> Column {
                            CoachMarkdown(msg.text, color = Palette.textPrimary)
                            if (sending && isLastAssistant) StreamCaret()
                        }
                    }
                    menu()
                }
            }
            // "Show me" (onboarding round 7): the place the reply named, through the one help funnel.
            if (msg.showMeTarget != null && !(sending && isLastAssistant)) {
                androidx.compose.material3.TextButton(onClick = { com.noop.ui.forge.ForgeHelpRequest.target = msg.showMeTarget },
                                                      modifier = Modifier.padding(start = 40.dp)) {
                    Text(msg.showMeLabel, style = NoopType.caption, color = Palette.accent)
                }
            }
            if (msg.evidence.isNotEmpty()) EvidenceChain(msg, Modifier.padding(start = 48.dp))
            if (msg.saved.isNotEmpty()) MemoryReceipt(msg, vm, receiptLabels, Modifier.padding(start = 48.dp))
            if (msg.receipts.isNotEmpty()) WriteReceipts(msg, vm, Modifier.padding(start = 48.dp))
            // A4: the icon row under every finished reply.
            if (msg.text.isNotBlank() && !(sending && isLastAssistant) && msg.chart == null && msg.card == null) {
                CoachReplyActionsAndroid(msg, chrome, vm, canRegenerate = isLastAssistant && !sending,
                                         canDeepen = canDeepen, onQuote = onQuote)
            }
        }
    }
}

/** The blinking accent bar under a reply being written; it holds still under battery saver or reduced motion. */
@Composable
private fun StreamCaret() {
    val still = rememberPoseStill()
    val alpha = if (still) 1f else androidx.compose.animation.core.rememberInfiniteTransition(label = "caret").animateFloat(
        1f, 0.15f, androidx.compose.animation.core.infiniteRepeatable(
            androidx.compose.animation.core.tween(600), androidx.compose.animation.core.RepeatMode.Reverse), label = "caret",
    ).value
    Box(Modifier.padding(top = 4.dp).size(width = 2.dp, height = 15.dp).graphicsLayer { this.alpha = alpha }
            .clip(RoundedCornerShape(1.dp)).background(Palette.accent))
}

/** A time stamp between turns, as the iOS chat's `timeSeparator`: the time today, the date before. */
@Composable
private fun TimeSeparator(epochSeconds: Double) {
    val instant = java.time.Instant.ofEpochSecond(epochSeconds.toLong())
    val zone = java.time.ZoneId.systemDefault()
    val day = instant.atZone(zone).toLocalDate()
    val text = if (day == java.time.LocalDate.now(zone))
        java.time.format.DateTimeFormatter.ofLocalizedTime(java.time.format.FormatStyle.SHORT).format(instant.atZone(zone))
    else java.time.format.DateTimeFormatter.ofLocalizedDateTime(java.time.format.FormatStyle.MEDIUM, java.time.format.FormatStyle.SHORT)
        .format(instant.atZone(zone))
    Text(text, style = NoopType.caption, color = Palette.textTertiary, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.fillMaxWidth())
}

/**
 * What this reply saved to memory, with the iOS receipt's controls: confirm a fact that waits for it, correct it
 * (which confirms it too) or forget it. Facts are looked up by id in the core, so a forgotten one drops out.
 */
@Composable
private fun MemoryReceipt(msg: ChatMsg, vm: CoachViewModel, labels: Map<String, String>, modifier: Modifier = Modifier) {
    var editing by remember(msg.id) { mutableStateOf<ChatMsg.Saved?>(null) }
    var draft by remember(msg.id) { mutableStateOf("") }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        msg.saved.forEach { fact ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Filled.Psychology, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(14.dp))
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(fact.line, style = NoopType.caption, color = Palette.textTertiary)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (!fact.confirmed) ReceiptControl(labels["confirm"], Palette.accent) { vm.receipt("confirm", fact.id) }
                        ReceiptControl(labels["edit"], Palette.textTertiary) { draft = fact.text; editing = fact }
                        ReceiptControl(labels["forget"], Palette.textTertiary) { vm.receipt("remove", fact.id) }
                    }
                }
            }
        }
    }
    editing?.let { fact ->
        AlertDialog(
            onDismissRequest = { editing = null },
            title = { Text(labels["editTitle"].orEmpty()) },
            text = { OutlinedTextField(draft, { draft = it }, colors = noopFieldColors()) },
            confirmButton = {
                TextButton(onClick = { vm.receipt("update", fact.id, draft); editing = null }) { Text(labels["save"].orEmpty()) }
            },
            dismissButton = { TextButton(onClick = { editing = null }) { Text(labels["cancel"].orEmpty()) } },
        )
    }
}

/**
 * What this reply wrote into the wearer's data (a weigh-in, a journal answer, a coffee, a lab value) or held back
 * because of their feedback, one line each with its one control, as iOS `writeReceipts`. Undo removes exactly that
 * entry; a taken back line stays and says so. Words from the shared core (`CoachReceiptText`).
 */
@Composable
private fun WriteReceipts(msg: ChatMsg, vm: CoachViewModel, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        msg.receipts.forEach { r ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(if (r.held) Icons.Rounded.PauseCircleOutline else Icons.Rounded.CheckCircleOutline, contentDescription = null,
                     tint = Palette.textTertiary, modifier = Modifier.size(14.dp))
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(if (r.undone) r.undoneLine else r.line, style = NoopType.caption, color = Palette.textTertiary)
                    if (!r.undone) ReceiptControl(r.action, Palette.accent) { vm.actOnReceipt(msg.id, r.id) }
                }
            }
        }
    }
}

@Composable
private fun ReceiptControl(label: String?, color: Color, onClick: () -> Unit) {
    Text(label.orEmpty(), style = NoopType.caption, color = color,
         modifier = Modifier.clip(RoundedCornerShape(50)).clickable(onClick = onClick).padding(vertical = 4.dp))
}

/** The standing fast paths from advice to doing something (`actionRow`): Breathe, Live Session, Schedule a session. */
@Composable
private fun ActionRow(labels: Map<String, String>, onBreathe: (() -> Unit)?, onLive: (() -> Unit)?, onSchedule: (() -> Unit)?,
                      drafts: com.noop.core.CoreCoachDrafts.Drafts? = null, onReview: ((String, String?) -> Unit)? = null) {
    val context = LocalContext.current
    // Hidden while Live Sessions are switched off, as on iOS, so the chip never opens nothing.
    val live = onLive?.takeIf { LiveSessionPrefs.enabled(context) }
    val l = drafts?.labels.orEmpty()
    val chips = listOfNotNull(
        // The drafts waiting first, as `actionRow` orders them: goal, routine, workout.
        drafts?.goalId?.let { id -> onReview?.let { r -> Triple(Icons.Filled.TrackChanges, l["reviewDraft"] ?: "", { r("goal", id) }) } },
        drafts?.routine?.let { onReview?.let { r -> Triple(Icons.Filled.FitnessCenter, l["reviewRoutine"] ?: "", { r("routine", null) }) } },
        drafts?.workout?.let { onReview?.let { r -> Triple(Icons.Filled.SportsGymnastics, l["reviewWorkout"] ?: "", { r("workout", null) }) } },
        onBreathe?.let { Triple(Icons.Filled.Air, labels["breathe"], it) },
        live?.let { Triple(Icons.Filled.MonitorHeart, labels["live"], it) },
        onSchedule?.let { Triple(Icons.Filled.EditCalendar, labels["schedule"], it) },
    ).filter { !it.second.isNullOrEmpty() }
    if (chips.isEmpty()) return
    Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()).padding(start = 34.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        chips.forEach { (icon, label, action) ->
            Row(
                Modifier.clip(RoundedCornerShape(50)).background(Palette.surfaceInset).clickable(onClick = action)
                    .padding(horizontal = 9.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(icon, contentDescription = null, tint = Palette.textSecondary, modifier = Modifier.size(14.dp))
                Text(label.orEmpty(), style = NoopType.caption, color = Palette.textSecondary)
            }
        }
    }
}

/** Data access is off: answers are generic, and "Turn on" leads to the coach settings (`consentOffBanner`). */
@Composable
private fun ConsentOffBanner(chrome: CoreCoach.Chrome, onOpenSettings: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Palette.surfaceOverlay).padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(Icons.Filled.Lock, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(18.dp))
        Text(chrome.consentOff, style = NoopType.subhead, color = Palette.textSecondary, modifier = Modifier.weight(1f))
        Text(chrome.turnOn, style = NoopType.footnote, color = Palette.accent,
             modifier = Modifier.clip(RoundedCornerShape(50)).clickable(onClick = onOpenSettings).padding(vertical = 2.dp))
    }
}

/** "Grounded in N of your data sources", expanding to the sources the reply read (`evidenceChain`). */
@Composable
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
private fun EvidenceChain(msg: ChatMsg, modifier: Modifier = Modifier) {
    var open by remember(msg.id) { mutableStateOf(false) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            Modifier.clip(RoundedCornerShape(50)).clickable { open = !open }.padding(vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Icon(Icons.Filled.Verified, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(14.dp))
            Text(msg.evidenceHeader.orEmpty(), style = NoopType.caption, color = Palette.textTertiary)
            Icon(if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = null,
                 tint = Palette.textTertiary, modifier = Modifier.size(14.dp))
        }
        if (open) {
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                       verticalArrangement = Arrangement.spacedBy(6.dp)) {
                msg.evidence.forEach {
                    Text(it, style = NoopType.caption, color = Palette.textSecondary,
                         modifier = Modifier.clip(RoundedCornerShape(50)).background(Palette.surfaceBase.copy(alpha = 0.55f))
                             .padding(horizontal = 10.dp, vertical = 5.dp))
                }
            }
        }
    }
}

/** A chart the coach drew (`CoachChartBubble`): the metric's line over its days, on the card surface. */
@Composable
private fun ChatChart(chart: ChatMsg.Chart) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).frostedCardSurface(tint = Palette.accent, cornerRadius = 18.dp)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(chart.title, style = NoopType.headline, color = Palette.textPrimary)
        val pts = chart.points
        if (pts.size >= 2) {
            val lineColor = Palette.accent
            androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(140.dp)) {
                val x0 = pts.first().first; val x1 = pts.last().first
                val span = (chart.hi - chart.lo).takeIf { it > 0 } ?: 1.0
                fun x(t: Double) = ((t - x0) / (x1 - x0).coerceAtLeast(1.0) * size.width).toFloat()
                fun y(v: Double) = (size.height - (v - chart.lo) / span * size.height).toFloat()
                val path = androidx.compose.ui.graphics.Path()
                pts.forEachIndexed { i, p -> if (i == 0) path.moveTo(x(p.first), y(p.second)) else path.lineTo(x(p.first), y(p.second)) }
                drawPath(path, lineColor, style = androidx.compose.ui.graphics.drawscope.Stroke(width = 3.dp.toPx(),
                         cap = androidx.compose.ui.graphics.StrokeCap.Round))
                drawCircle(lineColor, radius = 4.dp.toPx(), center = androidx.compose.ui.geometry.Offset(x(pts.last().first), y(pts.last().second)))
            }
        }
    }
}

/** A card the coach chose (`CoachCardBubble`): title, the app's own value, a caption and up to four rows. */
@Composable
private fun ChatCard(card: ChatMsg.Card) {
    val tint = when (card.tint) {
        "charge" -> Palette.chargeColor
        "effort" -> Palette.effortColor
        "rest" -> Palette.restColor
        else -> Palette.accent
    }
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).frostedCardSurface(tint = tint, cornerRadius = 18.dp).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Overline(card.title.uppercase(), color = tint)
        Text(card.value, style = NoopType.title2, color = Palette.textPrimary)
        card.caption?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
        card.rows.forEach { (label, value) ->
            Row(Modifier.fillMaxWidth()) {
                Text(label, style = NoopType.footnote, color = Palette.textSecondary, modifier = Modifier.weight(1f))
                Text(value, style = NoopType.footnote, color = Palette.textPrimary)
            }
        }
    }
}

/** Retry, held back for the wait the provider asked for (`retryButton`). */
@Composable
private fun RetryButton(waitSeconds: Int?, enabled: Boolean, onRetry: () -> Unit) {
    var left by remember(waitSeconds) { mutableStateOf(waitSeconds ?: 0) }
    LaunchedEffect(waitSeconds) { while (left > 0) { kotlinx.coroutines.delay(1000); left -= 1 } }
    val ready = left <= 0
    Row(
        Modifier.clip(RoundedCornerShape(50)).clickable(enabled = enabled && ready, onClick = onRetry).padding(vertical = 4.dp)
            .graphicsLayer { alpha = if (ready) 1f else 0.6f },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(Icons.Filled.Refresh, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(16.dp))
        Text(if (ready) stringResource(R.string.coach_retry) else stringResource(R.string.coach_retry_in, left),
             style = NoopType.footnote, color = Palette.accent)
    }
}

// MARK: - Suggested prompts

/**
 * #1862: shared with the Today Coach launcher sheet — see [CoachPrompts].
 *
 * Two hardcoded lists would have drifted the moment either was edited, and the launcher's whole purpose
 * is to be a shortcut INTO this screen rather than a second, subtly different Coach.
 */
internal val SUGGESTED_PROMPTS: List<String> get() = CoachPrompts.SUGGESTIONS

/** The suggestions as wrapping capsules over the backdrop, as the iOS chip cloud. */
@Composable
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
private fun SuggestedPrompts(prompts: List<String>, onPick: (String) -> Unit) {
    androidx.compose.foundation.layout.FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        prompts.forEach { prompt ->
            val shape = RoundedCornerShape(50)
            val chipInteraction = remember { MutableInteractionSource() }
            Text(
                prompt,
                style = NoopType.subhead,
                color = Palette.textPrimary,
                modifier = Modifier
                    .clip(shape)
                    .background(Palette.surfaceBase.copy(alpha = 0.55f))
                    .border(1.dp, Palette.textPrimary.copy(alpha = 0.16f), shape)
                    .liquidPress(chipInteraction)
                    .clickable(interactionSource = chipInteraction, indication = null) { onPick(prompt) }
                    .padding(horizontal = 14.dp, vertical = 9.dp)
                    .semantics { contentDescription = uiString(R.string.l10n_coach_screen_suggested_prompt_prompt_379c0b15, prompt) },
            )
        }
    }
}

// MARK: - Model picker

@Composable
internal fun ModelPicker(
    models: List<String>,
    selected: String,
    onSelect: (String) -> Unit,
    acceptsModel: (String) -> Boolean = String::isNotBlank,
) {
    var expanded by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    val triggerInteraction = remember { MutableInteractionSource() }
    val label = selected.ifBlank { stringResource(R.string.coach_choose_model) }
    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(Palette.surfaceInset)
                .border(1.dp, Palette.hairline, shape)
                .liquidPress(triggerInteraction)
                .clickable(interactionSource = triggerInteraction, indication = null) { expanded = true }
                .padding(horizontal = 14.dp, vertical = 12.dp)
                .semantics { contentDescription = uiString(R.string.l10n_coach_screen_model_selected_tap_to_change_043056c1, label) },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(label, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
            Icon(Icons.Filled.ArrowDropDown, contentDescription = null, tint = Palette.textSecondary)
        }
    }
    if (!expanded) return

    var text by remember { mutableStateOf("") }
    val matches = models.filter { it.contains(text.trim(), ignoreCase = true) }
    fun choose(id: String) {
        onSelect(id)
        expanded = false
    }
    AlertDialog(
        onDismissRequest = { expanded = false },
        containerColor = Palette.surfaceOverlay,
        title = { Text(stringResource(R.string.coach_setup_model), style = NoopType.headline, color = Palette.textPrimary) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    uiString(R.string.l10n_coach_screen_enter_any_model_id_the_provider_dce4bbcb),
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                )
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    modifier = Modifier
                        .fillMaxWidth()
                        .semantics { contentDescription = uiString(R.string.forge_hub_search) },
                    placeholder = { Text(stringResource(R.string.forge_hub_search), style = NoopType.body, color = Palette.textTertiary) },
                    textStyle = NoopType.mono(13f),
                    singleLine = true,
                    colors = coachFieldColors(),
                    shape = RoundedCornerShape(14.dp),
                )
                LazyColumn(Modifier.heightIn(max = 320.dp)) {
                    items(matches.size) { index ->
                        val id = matches[index]
                        Text(
                            id, color = if (id == selected) Palette.accent else Palette.textPrimary,
                            modifier = Modifier.fillMaxWidth().clickable { choose(id) }.padding(vertical = 14.dp),
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = { choose(text.trim()) },
                enabled = acceptsModel(text.trim()),
            ) {
                Text(uiString(R.string.l10n_coach_screen_use_model_8d558ce2), style = NoopType.headline, color = Palette.accent)
            }
        },
        dismissButton = {
            TextButton(onClick = { expanded = false }) {
                Text(uiString(R.string.l10n_coach_screen_cancel_77dfd213), style = NoopType.subhead, color = Palette.textSecondary)
            }
        },
    )
}

// MARK: - Refresh models (fetch live list)

@Composable
internal fun RefreshModelsButton(
    refreshing: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(50)
    val active = enabled && !refreshing
    val refreshInteraction = remember { MutableInteractionSource() }
    Row(
        modifier = Modifier
            .clip(shape)
            .background(Palette.surfaceInset)
            .border(1.dp, Palette.hairline, shape)
            .let {
                if (active)
                    it
                        .liquidPress(refreshInteraction)
                        .clickable(interactionSource = refreshInteraction, indication = null, onClick = onClick)
                else it
            }
            .padding(horizontal = 10.dp, vertical = 6.dp)
            .semantics { contentDescription = uiString(R.string.l10n_coach_screen_fetch_models_from_provider_6654e1a0) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (refreshing) {
            CircularProgressIndicator(modifier = Modifier.size(13.dp), strokeWidth = 2.dp, color = Palette.accent)
        } else {
            Icon(
                Icons.Filled.Refresh,
                contentDescription = null,
                tint = if (active) Palette.accent else Palette.textTertiary,
                modifier = Modifier.size(14.dp),
            )
        }
        Text(
            stringResource(if (refreshing) R.string.coach_fetching
                           else R.string.cx_coach_refresh_models),
            style = NoopType.caption,
            color = if (active) Palette.textPrimary else Palette.textTertiary,
        )
    }
}

// MARK: - Key field

@Composable
private fun CoachKeyField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentDescription = uiString(R.string.l10n_coach_screen_api_key_hidden_f3cde531) },
        placeholder = { Text(placeholder, style = NoopType.body, color = Palette.textTertiary) },
        textStyle = NoopType.mono(13f),
        singleLine = true,
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        colors = coachFieldColors(),
        shape = RoundedCornerShape(14.dp),
    )
}

// MARK: - Buttons

@Composable
internal fun CoachPrimaryButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    val bg = if (enabled) Palette.accent else Palette.accent.copy(alpha = Palette.disabledOpacity)
    val interaction = remember { MutableInteractionSource() }
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .clip(shape)
            .background(bg)
            .let {
                if (enabled)
                    it
                        .liquidPress(interaction)
                        .clickable(interactionSource = interaction, indication = null, onClick = onClick)
                else it
            }
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(label, style = NoopType.headline, color = Color.White)
    }
}

// MARK: - K4: Voice input composer row (mic button + text field + send)

/**
 * K4: The composer row with a mic button (on-device voice input) between the text field and Send.
 * Mirrors the iOS `CoachView.composer` + `micButton` twin. The mic button:
 *  - requests RECORD_AUDIO at runtime on first tap (via [rememberLauncherForActivityResult]),
 *  - starts/stops [CoachVoiceInput], which uses `createOnDeviceSpeechRecognizer` behind an
 *    `isOnDeviceRecognitionAvailable` gate (API 31+); below that the button is not composed at all,
 *  - streams the partial transcript into the text field live,
 *  - on stop, appends the finalized transcript to the draft (not replace, so it composes with
 *    typed text).
 * Only the resulting TEXT ever reaches the AI provider — no new network path, no audio egress. That
 * is a guarantee rather than a preference: `createOnDeviceSpeechRecognizer` cannot fall back to a
 * server, where the `EXTRA_PREFER_OFFLINE` this line used to name was a hint the platform could ignore.
 */
@Composable
private fun MicComposerRow(
    input: String,
    onInputChange: (String) -> Unit,
    sending: Boolean,
    onSend: () -> Unit,
    onStop: () -> Unit = {},
    chrome: CoreCoach.Chrome = CoreCoach.Chrome(),
    hasAttachment: Boolean = false,
    onPhoto: (ByteArray) -> Unit = {},
    onVoiceMessage: (ByteArray) -> Unit = {},
) {
    val context = LocalContext.current
    var isRecording by remember { mutableStateOf(false) }
    var voiceStatus by remember { mutableStateOf<String?>(null) }
    // Dictation adds to what is already typed instead of replacing it (iOS's `dictationBase`).
    var dictationBase by remember { mutableStateOf("") }
    val latestInput = androidx.compose.runtime.rememberUpdatedState(input)
    fun joined(base: String, heard: String): String {
        val h = heard.trim()
        return if (base.isBlank()) h else if (h.isEmpty()) base else "${base.trimEnd()} $h"
    }

    // The voice controller is remembered for the lifetime of the composer; destroyed on leave.
    val voiceInput = remember {
        CoachVoiceInput(
            context = context,
            onPartial = { partial -> onInputChange(joined(dictationBase, partial)) },
            onFinal = { final ->
                if (final.isNotBlank()) {
                    onInputChange(joined(dictationBase, final))
                    dictationBase = joined(dictationBase, final)
                }
            },
            onError = { msg -> voiceStatus = msg },
            onStopped = { isRecording = false },
        )
    }
    // B3: a voice message is recorded whole and sent as audio when the provider transcribes it.
    val recorder = remember { CoachVoiceRecorder() }
    var recordingMessage by remember { mutableStateOf(false) }
    var recordStart by remember { mutableStateOf(0L) }
    var level by remember { mutableStateOf(0f) }
    LaunchedEffect(recordingMessage) {
        while (recordingMessage) { level = recorder.level; kotlinx.coroutines.delay(80) }
    }
    // Release the recognizer and any recording when the composer leaves composition.
    androidx.compose.runtime.DisposableEffect(voiceInput) {
        onDispose { voiceInput.destroy(); recorder.cancel() }
    }

    val dictationScope = androidx.compose.runtime.rememberCoroutineScope()
    var dictationStart by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    fun startDictation() {
        dictationBase = latestInput.value
        isRecording = true
        // The coach's language comes from the core, asked off the main thread before listening starts.
        dictationStart = dictationScope.launch {
            val language = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { CoreCoach.chatPrefs()?.replyLanguage }
            voiceInput.start(language)
        }
    }
    fun startVoiceMessage() {
        if (recorder.start()) { recordingMessage = true; recordStart = System.currentTimeMillis() }
        else voiceStatus = context.getString(R.string.coach_voice_permission_denied)
    }

    // Runtime RECORD_AUDIO permission launcher — raised on the first mic tap if not yet granted.
    var afterPermission by remember { mutableStateOf<String?>(null) }
    val permLauncher = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            if (afterPermission == "message") startVoiceMessage() else startDictation()
        } else {
            voiceStatus = context.getString(R.string.coach_voice_permission_denied)
        }
    }

    // B1: a photo from the library or the camera, sent with the next question.
    val pickPhoto = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia(),
    ) { uri -> uri?.let { coachJpeg(context, it) }?.let(onPhoto) }
    val cameraUri = remember {
        runCatching {
            androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", coachCameraFile(context))
        }.getOrNull()
    }
    val takePhoto = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.TakePicture(),
    ) { ok -> if (ok && cameraUri != null) coachJpeg(context, cameraUri)?.let(onPhoto) }
    var plusMenu by remember { mutableStateOf(false) }

    // What leaves the device while recording: a voice message goes to the provider, dictation stays here (iOS
    // `sendingNotice`), as a visible line and not only for TalkBack.
    if (recordingMessage) SendingHint(chrome.sendingHints["voiceMessage"])
    else if (isRecording) SendingHint(chrome.sendingHints["dictation"])

    // A6: one floating pill: plus leading, the field, the mic, and one round button that sends, queues or stops.
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(28.dp))
            .frostedCardSurface(tint = Palette.accent, cornerRadius = 28.dp)
            .border(1.dp, Palette.textPrimary.copy(alpha = 0.16f), RoundedCornerShape(28.dp))
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (recordingMessage) {
            // The recording strip: discard, the live bars and the time, send.
            Icon(Icons.Filled.Close, contentDescription = chrome.w(CW.discardVoice),
                 tint = Palette.textSecondary,
                 modifier = Modifier.size(36.dp).clip(CircleShape).clickable { recorder.cancel(); recordingMessage = false }.padding(8.dp))
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CoachWaveBarsAndroid(seed = recordStart.toInt(), level = level)
                var seconds by remember { mutableStateOf(0L) }
                LaunchedEffect(recordStart) {
                    while (true) { seconds = (System.currentTimeMillis() - recordStart) / 1000; kotlinx.coroutines.delay(500) }
                }
                val elapsed = "%d:%02d".format(seconds / 60, seconds % 60)
                Text(elapsed, style = NoopType.footnote, color = Palette.textSecondary)
            }
            Box(
                Modifier.size(40.dp).clip(CircleShape).background(Palette.accent)
                    .clickable {
                        recordingMessage = false
                        recorder.stop()?.let(onVoiceMessage)
                    }
                    .semantics { contentDescription = chrome.w(CW.sendVoice) },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.ArrowUpward, null, tint = Palette.surfaceBase, modifier = Modifier.size(20.dp)) }
            return@Row
        }
        if (chrome.acceptsPhotos) {
            Box {
                Icon(Icons.Filled.Add, contentDescription = chrome.w(CW.addPhoto), tint = Palette.textSecondary,
                     modifier = Modifier.size(36.dp).clip(CircleShape).clickable(enabled = !sending) { plusMenu = true }.padding(7.dp))
                DropdownMenu(expanded = plusMenu, onDismissRequest = { plusMenu = false }) {
                    // Where the photo goes, over the choices (iOS: the section's header).
                    chrome.sendingHints["photo"]?.let { hint ->
                        DropdownMenuItem(text = { Text(hint, style = NoopType.caption, color = Palette.textTertiary) },
                                         onClick = {}, enabled = false)
                    }
                    DropdownMenuItem(text = { Text(chrome.w(CW.photoLibrary)) },
                                     leadingIcon = { Icon(Icons.Filled.PhotoLibrary, null) },
                                     onClick = {
                                         plusMenu = false
                                         pickPhoto.launch(androidx.activity.result.PickVisualMediaRequest(
                                             androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageOnly))
                                     })
                    if (cameraUri != null) {
                        DropdownMenuItem(text = { Text(chrome.w(CW.takePhoto)) },
                                         leadingIcon = { Icon(Icons.Filled.PhotoCamera, null) },
                                         onClick = { plusMenu = false; takePhoto.launch(cameraUri) })
                    }
                }
            }
        }

        // A flat field without a box of its own: the pill is the field.
        androidx.compose.foundation.text.BasicTextField(
            value = input,
            onValueChange = onInputChange,
            textStyle = NoopType.body.copy(color = Palette.textPrimary),
            cursorBrush = androidx.compose.ui.graphics.SolidColor(Palette.accent),
            maxLines = 8,
            modifier = Modifier.weight(1f).padding(horizontal = 6.dp, vertical = 10.dp),
            decorationBox = { inner ->
                Box {
                    if (input.isEmpty()) {
                        Text(
                            if (isRecording) stringResource(R.string.coach_listening) else uiString(R.string.l10n_coach_screen_ask_your_coach_b1577d4c),
                            style = NoopType.body, color = Palette.textTertiary,
                        )
                    }
                    inner()
                }
            },
        )

        // The mic: a voice message when the provider transcribes audio and the wearer allows it, dictation otherwise.
        val voiceMessages = chrome.voiceMessages && !hasAttachment
        if (voiceMessages || voiceInput.isAvailable()) {
            MicButton(
                isRecording = isRecording,
                enabled = !sending,
                statusMessage = voiceStatus,
                onClick = {
                    voiceStatus = null
                    if (isRecording) {
                        // Stopped before listening began: it must not begin afterwards.
                        dictationStart?.cancel()
                        voiceInput.stop()
                        isRecording = false
                    } else if (!voiceInput.isPermissionGranted()) {
                        afterPermission = if (voiceMessages && input.isBlank()) "message" else "dictation"
                        permLauncher.launch(voiceInput.requiredPermission)
                    } else if (voiceMessages && input.isBlank()) {
                        startVoiceMessage()
                    } else if (voiceInput.isAvailable()) {
                        startDictation()
                    }
                },
            )
        }

        SendButton(
            enabled = input.isNotBlank() || sending || hasAttachment,
            sending = sending && input.isBlank(),
            onClick = if (sending && input.isBlank()) onStop else onSend,
        )
    }

    // Voice status / error line (e.g. "Microphone permission denied" or locale-not-supported).
    if (voiceStatus != null) {
        Text(
            voiceStatus!!,
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
    }
}

/** One line saying where a photo or a recording goes (`CoachSendingText` in the shared core). */
@Composable
private fun SendingHint(text: String?) {
    if (text.isNullOrEmpty()) return
    Text(text, style = NoopType.caption, color = Palette.textTertiary,
         modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 2.dp))
}

/** The voice button as iOS draws it: a plain microphone glyph, the waveform in Charge while recording. */
@Composable
private fun MicButton(
    isRecording: Boolean,
    enabled: Boolean,
    statusMessage: String?,
    onClick: () -> Unit,
) {
    val interaction = remember { MutableInteractionSource() }
    val desc = if (isRecording) StudioText.t("Stop voice input") else StudioText.t("Voice input")
    val statusSuffix = statusMessage?.let { stringResource(R.string.coach_status_suffix, it) } ?: ""
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(CircleShape)
            .let {
                if (enabled) it.clickable(interactionSource = interaction, indication = null, onClick = onClick) else it
            }
            .semantics { contentDescription = desc + statusSuffix },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (isRecording) Icons.Filled.GraphicEq else Icons.Filled.Mic,
            contentDescription = null,
            tint = if (isRecording) Palette.chargeColor else Palette.textSecondary,
            modifier = Modifier.size(if (isRecording) 26.dp else 22.dp),
        )
    }
}

/** One round accent button: an arrow to send, a square to stop a reply mid-stream. */
@Composable
private fun SendButton(enabled: Boolean, sending: Boolean, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    Box(
        modifier = Modifier
            .size(40.dp)
            .graphicsLayer { alpha = if (enabled) 1f else 0.4f }
            .clip(CircleShape)
            .background(Palette.accent)
            .let {
                if (enabled)
                    it
                        .liquidPress(interaction)
                        .clickable(interactionSource = interaction, indication = null, onClick = onClick)
                else it
            }
            .semantics {
                contentDescription = if (sending) uiString(R.string.coach_stop_reply)
                    else uiString(R.string.l10n_coach_screen_send_message_c70a890d)
            },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (sending) Icons.Filled.Stop else Icons.Filled.ArrowUpward,
            contentDescription = null,
            tint = Palette.surfaceBase,
            modifier = Modifier.size(20.dp),
        )
    }
}

// MARK: - Privacy note (one line)

@Composable
private fun PrivacyNote(local: Boolean = false) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(Icons.Filled.Lock, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(13.dp))
        Text(
            stringResource(if (local) R.string.coach_privacy_local
                           else R.string.coach_privacy_default),
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
    }
}

// MARK: - Shared field colors (dark, design-system tinted)

@Composable
internal fun coachFieldColors() = noopFieldColors()
