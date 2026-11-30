package com.follow.clash.service.models

import com.follow.clash.common.GlobalState
import com.follow.clash.core.Core
import com.google.gson.Gson

private val gson = Gson()

data class Traffic(
    val up: Long,
    val down: Long,
)

data class TrafficSummary(
    val speed: Traffic,
    val total: Traffic,
)

fun parseTrafficSummary(raw: String): TrafficSummary? {
    val parts = raw.trim().split(',')
    if (parts.size != 4) return null
    val up = parts[0].toLongOrNull() ?: return null
    val down = parts[1].toLongOrNull() ?: return null
    val totalUp = parts[2].toLongOrNull() ?: return null
    val totalDown = parts[3].toLongOrNull() ?: return null
    return TrafficSummary(
        speed = Traffic(up = up, down = down),
        total = Traffic(up = totalUp, down = totalDown),
    )
}

private val Long.formatBytes: String
    get() {
        val units = arrayOf("B", "KB", "MB", "GB", "TB")
        var value = toDouble()
        var unit = 0
        while (value >= 1024 && unit < units.lastIndex) {
            value /= 1024
            unit++
        }
        return if (unit == 0) {
            "${value.toLong()}${units[unit]}"
        } else {
            "%.1f${units[unit]}".format(value)
        }
    }

val Traffic.speedText: String
    get() = "${up.formatBytes}/s↑  ${down.formatBytes}/s↓"

fun Core.getTrafficSummaryData(onlyStatisticsProxy: Boolean): TrafficSummary? {
    return runCatching {
        parseTrafficSummary(getTrafficSummary(onlyStatisticsProxy))
    }.onFailure { error ->
        GlobalState.log("Unable to read traffic summary: $error")
    }.getOrNull()
}

fun Core.getSpeedTrafficText(onlyStatisticsProxy: Boolean): String {
    return getTrafficSummaryData(onlyStatisticsProxy)?.speed?.speedText
        ?: runCatching {
            gson.fromJson(getTraffic(onlyStatisticsProxy), Traffic::class.java).speedText
        }.onFailure { error ->
            GlobalState.log("Unable to read traffic: $error")
        }.getOrDefault("")
}
