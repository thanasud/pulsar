package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Where the wearer sets this app's weekly cap; OpenAI's guidelines name the link "Manage usage". */
private const val CHATGPT_USAGE_URL = "https://chatgpt.com/settings/usage"

/**
 * Sign in with ChatGPT, the twin of `chatGPTAccountSection` in `CoachSettingsView`: the button before, the account,
 * "Manage usage" and Sign out after. The sign-in runs in the system browser; NOOP never sees the password.
 */
@Composable
internal fun ChatGptAccountSection(vm: CoachViewModel) {
    val context = LocalContext.current
    val uri = LocalUriHandler.current
    val keyVersion by vm.keyVersion.collectAsStateWithLifecycle()
    val signingIn by vm.chatGptSigningIn.collectAsStateWithLifecycle()
    // The encrypted store and the core name the account, off the main thread; whether it was read comes with it.
    val (read, account) = produceState<Pair<Boolean, String?>>(false to null, keyVersion, signingIn) {
        value = true to withContext(Dispatchers.IO) { vm.chatGptAccount(context) }
    }.value
    // OpenAI's guidelines ask for a one-time note on the first sign-in that the plan is now in use.
    var welcomed by rememberSaveable { mutableStateOf(NoopPrefs.chatGptWelcomed(context)) }
    // Neither the account nor the sign-in button before that: a signed-in wearer would see "Continue with ChatGPT".
    if (!read) return

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Overline(stringResource(R.string.chatgpt_account_header))
        if (account != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Palette.statusPositive,
                     modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.chatgpt_signed_in_as, account), style = NoopType.subhead,
                     color = Palette.statusPositive)
            }
            Text(stringResource(R.string.chatgpt_plan_note), style = NoopType.footnote, color = Palette.textSecondary)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.chatgpt_manage_usage), style = NoopType.subhead, color = Palette.accent,
                     modifier = Modifier.clickable { uri.openUri(CHATGPT_USAGE_URL) })
                Spacer(Modifier.weight(1f))
                Text(stringResource(R.string.chatgpt_sign_out), style = NoopType.subhead, color = Palette.statusCritical,
                     modifier = Modifier.clickable { vm.signOutOfChatGpt(context) })
            }
        } else {
            Text(stringResource(R.string.chatgpt_intro), style = NoopType.subhead, color = Palette.textSecondary)
            if (signingIn) {
                ChatGptContinueButton(label = stringResource(R.string.chatgpt_signing_in), enabled = false, onClick = {})
                Text(stringResource(android.R.string.cancel), style = NoopType.subhead, color = Palette.accent,
                     modifier = Modifier.clickable { vm.cancelChatGptSignIn() })
            } else {
                ChatGptContinueButton(label = stringResource(R.string.chatgpt_continue), enabled = true,
                                      onClick = { vm.signInWithChatGpt(context) })
            }
        }
    }

    if (account != null && !welcomed) AlertDialog(
        onDismissRequest = { welcomed = true; NoopPrefs.setChatGptWelcomed(context) },
        title = { Text(stringResource(R.string.chatgpt_welcome_title)) },
        text = { Text(stringResource(R.string.chatgpt_welcome_message)) },
        confirmButton = {
            TextButton(onClick = { welcomed = true; NoopPrefs.setChatGptWelcomed(context) }) {
                Text(stringResource(R.string.chatgpt_welcome_ok))
            }
        },
    )
}

/**
 * "Continue with ChatGPT" in one of the two formats OpenAI approves for this button: black with the white mark, or
 * white with the black mark in the dark scheme, the twin of `ChatGPTContinueButton` on Apple. The colours are
 * OpenAI's ([Palette.chatGptButtonInk] / Paper), so the button stays recognisable as their sign-in; the mark is their own file
 * (`ic_chatgpt_mark_*`, from sign-in-with-chatgpt-devkit), unchanged and no larger than the label.
 */
@Composable
private fun ChatGptContinueButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    val dark = !Palette.isLight
    val shape = RoundedCornerShape(percent = 50)
    Row(
        modifier = Modifier
            .height(48.dp)
            .clip(shape)
            .background(if (dark) Palette.chatGptButtonPaper else Palette.chatGptButtonInk)
            .let { if (enabled) it.clickable(onClick = onClick) else it.alpha(Palette.disabledOpacity) }
            .padding(horizontal = Metrics.space18)
            .semantics { contentDescription = label },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
    ) {
        Image(painterResource(if (dark) R.drawable.ic_chatgpt_mark_black else R.drawable.ic_chatgpt_mark_white),
              contentDescription = null, modifier = Modifier.size(21.dp))
        Text(label, style = NoopType.headline, color = if (dark) Palette.chatGptButtonInk else Palette.chatGptButtonPaper)
    }
}
