package com.noop.ui.forge.studio

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio.objects
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import org.json.JSONObject

/**
 * iOS `StudioMultisportSection`: the triathlon and duathlon part of a race goal's sheet, which race and the weak side,
 * with what both mean for the week. [m] is the core's `multisport` answer of `studio.goals.detail`; every choice goes
 * back through [edit].
 */
@Composable
internal fun StudioMultisportSection(m: JSONObject, edit: (JSONObject) -> Unit) {
    BuilderFormSection(m.optString("header"),
                       footer = StudioText.t("Your training time by sport: %@", m.optString("shares"))) {
        BuilderMenuRow(StudioText.t("Race format"), m.optJSONArray("formats").objects().map { it.optString("key") to it.optString("name") },
                       m.optString("format"), { edit(JSONObject().put("format", it)) })
        Text(m.optString("legs"), Modifier.padding(bottom = 8.dp), style = Forge.type.caption, color = Forge.colors.textSecondary)
        BuilderDivider()
        BuilderMenuRow(StudioText.t("Your weak side"),
                       listOf("" to StudioText.t("None")) + m.optJSONArray("sides").objects().map { it.optString("key") to it.optString("name") },
                       m.optString("weakSide"), { edit(JSONObject().put("weakSide", it)) })
    }
}

/** iOS `StudioOpenWaterSection`: long swims outside the pool, offered by every goal that swims (null hides it). */
@Composable
internal fun StudioOpenWaterSection(openWater: JSONObject?, edit: (JSONObject) -> Unit) {
    if (openWater == null) return
    BuilderFormSection(null, footer = openWater.optString("note")) {
        BuilderToggle(StudioText.t("Swim in open water"), openWater.optBoolean("on"), { edit(JSONObject().put("openWater", it)) })
    }
}
