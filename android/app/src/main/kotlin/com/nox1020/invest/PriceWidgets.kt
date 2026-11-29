package com.nox1020.invest

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Dark gold + Tether home widgets. Text comes from [WidgetStore] in Dart.
 * Missing or corrupt prefs render a dash; they never throw into the launcher.
 */
private const val INDEX_URI = "invest://index"

class GoldPriceWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        render(context, appWidgetManager, appWidgetIds, widgetData, WidgetKind.GOLD)
    }
}

class MarketListWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        render(context, appWidgetManager, appWidgetIds, widgetData, WidgetKind.LIST)
    }
}

private enum class WidgetKind { GOLD, LIST }

private fun render(
    context: Context,
    manager: AppWidgetManager,
    ids: IntArray,
    data: SharedPreferences,
    kind: WidgetKind,
) {
    val layout = if (kind == WidgetKind.GOLD) {
        R.layout.widget_gold_price
    } else {
        R.layout.widget_market_list
    }
    for (id in ids) {
        try {
            val views = RemoteViews(context.packageName, layout)
            bind(context, views, data, kind)
            manager.updateAppWidget(id, views)
        } catch (_: Throwable) {
        }
    }
}

private fun bind(
    context: Context,
    views: RemoteViews,
    data: SharedPreferences,
    kind: WidgetKind,
) {
    views.setTextViewText(R.id.gold_price, text(data, "gold_price", "—"))
    views.setTextViewText(R.id.gold_change, text(data, "gold_change", "—"))
    views.setTextColor(R.id.gold_change, dirColor(context, text(data, "gold_dir", "none")))
    if (kind == WidgetKind.GOLD) {
        val stale = text(data, "gold_stale", "0") == "1"
        views.setTextViewText(R.id.gold_updated, text(data, "gold_updated", "—"))
        views.setTextColor(
            R.id.gold_updated,
            ContextCompat.getColor(context, if (stale) R.color.widget_stale else R.color.widget_muted),
        )
    } else {
        views.setTextViewText(R.id.usdt_price, text(data, "usdt_price", "—"))
        views.setTextViewText(R.id.usdt_change, text(data, "usdt_change", "—"))
        views.setTextColor(R.id.usdt_change, dirColor(context, text(data, "usdt_dir", "none")))
        val stale = text(data, "list_stale", "0") == "1"
        views.setTextViewText(R.id.updated_label, text(data, "updated_label", "—"))
        views.setTextColor(
            R.id.updated_label,
            ContextCompat.getColor(context, if (stale) R.color.widget_stale else R.color.widget_muted),
        )
    }
    val pending = launchIntent(context) ?: return
    val targets = if (kind == WidgetKind.GOLD) {
        intArrayOf(R.id.widget_root, R.id.gold_price, R.id.gold_change)
    } else {
        intArrayOf(
            R.id.widget_root,
            R.id.gold_price,
            R.id.gold_change,
            R.id.usdt_price,
            R.id.usdt_change,
            R.id.updated_label,
        )
    }
    for (target in targets) {
        try {
            views.setOnClickPendingIntent(target, pending)
        } catch (_: Throwable) {
        }
    }
}

private fun launchIntent(context: Context): PendingIntent? {
    return try {
        HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java,
            Uri.parse(INDEX_URI),
        )
    } catch (_: Throwable) {
        null
    }
}

private fun text(prefs: SharedPreferences, key: String, fallback: String): String {
    return try {
        val value = prefs.getString(key, null)?.trim()
        if (value.isNullOrEmpty()) fallback else value
    } catch (_: Throwable) {
        fallback
    }
}

private fun dirColor(context: Context, dir: String): Int {
    val id = when (dir) {
        "up" -> R.color.widget_up
        "down" -> R.color.widget_down
        else -> R.color.widget_muted
    }
    return ContextCompat.getColor(context, id)
}
