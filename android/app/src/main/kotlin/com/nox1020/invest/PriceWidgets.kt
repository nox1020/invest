package com.nox1020.invest

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Dark gold + Tether home widgets. Text comes from [WidgetStore] in Dart.
 * Missing prefs render a dash. A stale quote keeps its number and is dimmed.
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

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        render(
            context,
            appWidgetManager,
            intArrayOf(appWidgetId),
            HomeWidgetPlugin.getData(context),
            WidgetKind.GOLD,
        )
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

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        render(
            context,
            appWidgetManager,
            intArrayOf(appWidgetId),
            HomeWidgetPlugin.getData(context),
            WidgetKind.LIST,
        )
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
    views.setTextColor(R.id.gold_price, priceColor(context, text(data, "gold_stale", "0") == "1"))
    if (kind == WidgetKind.LIST) {
        views.setTextViewText(R.id.usdt_price, text(data, "usdt_price", "—"))
        views.setTextColor(R.id.usdt_price, priceColor(context, text(data, "usdt_stale", "0") == "1"))
    }
    val pending = launchIntent(context) ?: return
    val targets = if (kind == WidgetKind.GOLD) {
        intArrayOf(R.id.widget_root, R.id.gold_icon, R.id.gold_label, R.id.gold_price)
    } else {
        intArrayOf(
            R.id.widget_root,
            R.id.gold_icon,
            R.id.gold_label,
            R.id.gold_price,
            R.id.usdt_icon,
            R.id.usdt_label,
            R.id.usdt_price,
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

private fun priceColor(context: Context, stale: Boolean): Int {
    val id = if (stale) R.color.widget_text_stale else R.color.widget_text
    return ContextCompat.getColor(context, id)
}
