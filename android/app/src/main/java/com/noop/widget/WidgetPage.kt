package com.noop.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.glance.action.Action
import com.noop.ui.MainActivity
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * The page a widget opens, named as the iPhone's deep links name it (`noop://<path>`, `FitnessWidgetLink` and
 * `StrandiOSApp.onOpenURL`), so one tap leads to the same place on both phones.
 */
enum class WidgetPage(val path: String) {
    Charge("metric/recovery"),
    Hrv("metric/hrv"),
    RestingHr("metric/rhr"),
    Steps("metric/steps"),
    Sleep("sleep"),
    Health("health"),
    Weight("weight"),
    Workouts("workouts"),
    TrainingLoad("trainingLoad"),
    Food("food"),
    Energy("energy"),
    Goals("goals"),
    Heart("heart"),
    Stress("stress"),
    Coach("coach");

    companion object {
        /** The page behind [path]; null for one this build does not know. */
        fun of(path: String?): WidgetPage? = entries.firstOrNull { it.path == path }
    }
}

/** What a fitness widget is about, opened: the pages the iPhone's fitness widgets open. */
internal val FitnessWidgets.Kind.page: WidgetPage
    get() = when (this) {
        FitnessWidgets.Kind.Sleep -> WidgetPage.Sleep
        FitnessWidgets.Kind.Hrv -> WidgetPage.Hrv
        FitnessWidgets.Kind.RestingHr -> WidgetPage.RestingHr
        FitnessWidgets.Kind.ChargeWeek -> WidgetPage.Charge
        FitnessWidgets.Kind.EffortWeek -> WidgetPage.TrainingLoad
        FitnessWidgets.Kind.Steps -> WidgetPage.Steps
        FitnessWidgets.Kind.Weight -> WidgetPage.Weight
        FitnessWidgets.Kind.Workouts, FitnessWidgets.Kind.Consistency -> WidgetPage.Workouts
        FitnessWidgets.Kind.Vitals -> WidgetPage.Health
    }

/**
 * A tapped widget's page on its way to the app's shell (`ForgeRoot`), which takes it once: a later return to the app
 * does not open it again. The weight page and the Charge page keep the ways they already had.
 */
object WidgetPageNavigation {
    const val EXTRA = "noop.openPage"
    val open = MutableStateFlow<WidgetPage?>(null)

    fun accept(intent: Intent?) {
        val path = intent?.getStringExtra(EXTRA) ?: return
        intent.removeExtra(EXTRA)
        when (val page = WidgetPage.of(path)) {
            WidgetPage.Weight -> WeightNavigation.open.value = true
            WidgetPage.Charge -> ScoreNavigation.open.value = "charge"
            else -> open.value = page
        }
    }
}

/** The tap that opens [page]. */
internal fun openPageAction(context: Context, page: WidgetPage): Action =
    androidx.glance.appwidget.action.actionStartActivity(
        Intent(context, MainActivity::class.java).putExtra(WidgetPageNavigation.EXTRA, page.path)
            // A distinct data per page, so two widgets' taps stay two intents and do not collapse into one.
            .setData(Uri.parse("noop://${page.path}"))
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))

/** The tap that opens one score's own page: `charge`, `effort` or `rest` ([ScoreNavigation]). */
internal fun openScoreAction(context: Context, key: String): Action =
    androidx.glance.appwidget.action.actionStartActivity(openScoreIntent(context, key))
