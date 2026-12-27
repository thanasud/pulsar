package com.noop.widget

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeMetrics
import com.noop.ui.forge.ForgeTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The Log widget's entries, up to four, in the order they are tapped; chosen when it is placed or edited. */
class QuickLogWidgetConfigureActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        // Backing out leaves a new widget unplaced, as the system expects.
        setResult(RESULT_CANCELED, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) { finish(); return }
        setContent {
            ForgeTheme {
                val scope = rememberCoroutineScope()
                var tiles by remember { mutableStateOf(QuickLogWidgets.stored(this)?.tiles.orEmpty()) }
                var chosen by remember { mutableStateOf(QuickLogWidgets.chosen(this, id)) }
                LaunchedEffect(Unit) {
                    tiles = withContext(Dispatchers.IO) { runCatching { QuickLogWidgets.choices(applicationContext) }.getOrDefault(tiles) }
                }
                // An entry that no longer exists takes no place among the four.
                val picked = chosen.filter { c -> tiles.any { it.id == c } }
                Column(Modifier.fillMaxSize().background(Forge.colors.canvas).safeDrawingPadding().padding(ForgeMetrics.screenPadding),
                       verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
                    Text(stringResource(R.string.ql_choose_title), style = Forge.type.title1, color = Forge.colors.text)
                    Text(stringResource(R.string.ql_choose_text), style = Forge.type.subhead, color = Forge.colors.textSecondary)
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                        ForgeCard(Modifier.fillMaxWidth()) {
                            tiles.forEach { tile ->
                                val on = tile.id in picked
                                val free = on || picked.size < QuickLogWidgets.MAX
                                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { selected = on }
                                        .clickable(enabled = free, role = Role.Checkbox) {
                                            chosen = if (on) picked - tile.id else picked + tile.id
                                        }.padding(vertical = ForgeMetrics.space2),
                                    verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(tile.name, style = Forge.type.body,
                                             color = if (free) Forge.colors.text else Forge.colors.textTertiary)
                                        tile.detail?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                                    }
                                    if (on) Text((picked.indexOf(tile.id) + 1).toString(), style = Forge.type.headline, color = Forge.colors.accent)
                                }
                            }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        TextButton(onClick = { finish() }) { Text(stringResource(R.string.forge_lay_cancel)) }
                        TextButton(enabled = picked.isNotEmpty(), onClick = {
                            QuickLogWidgets.choose(applicationContext, id, picked)
                            scope.launch {
                                QuickLogWidgets.redraw(applicationContext)
                                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                                finish()
                            }
                        }) { Text(stringResource(R.string.forge_lay_save)) }
                    }
                }
            }
        }
    }
}
