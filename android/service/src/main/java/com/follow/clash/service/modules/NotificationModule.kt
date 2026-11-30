package com.follow.clash.service.modules

import android.app.Notification.FOREGROUND_SERVICE_IMMEDIATE
import android.app.NotificationManager
import android.app.Service
import android.app.Service.STOP_FOREGROUND_REMOVE
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.getSystemService
import com.follow.clash.common.Components
import com.follow.clash.common.GlobalState
import com.follow.clash.common.QuickAction
import com.follow.clash.common.quickIntent
import com.follow.clash.common.receiveBroadcastFlow
import com.follow.clash.common.startForeground
import com.follow.clash.common.toPendingIntent
import com.follow.clash.core.Core
import com.follow.clash.service.R
import com.follow.clash.service.ServiceConfig
import com.follow.clash.service.models.NotificationParams
import com.follow.clash.service.models.getSpeedTrafficText
import com.follow.clash.service.models.getTrafficSummaryData
import com.follow.clash.service.models.speedText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch

private data class ExtendedNotificationParams(
    val title: String,
    val stopText: String,
    val showStopAction: Boolean,
    val contentText: String,
)

private fun NotificationParams.withContentText(contentText: String) =
    ExtendedNotificationParams(title, stopText, showStopAction, contentText)

private val NotificationParams.extended: ExtendedNotificationParams
    get() = withContentText(Core.getSpeedTrafficText(onlyStatisticsProxy))

internal class NotificationModule(
    private val service: Service,
    private val scope: CoroutineScope,
) : ServiceModule {
    private var active = false
    private var foregroundStarted = false
    private var lastNotificationParams: ExtendedNotificationParams? = null
    private var updateJob: Job? = null
    private val notificationManager by lazy {
        service.getSystemService<NotificationManager>()
    }

    @Synchronized
    override fun start() {
        if (active) return
        active = true
        foregroundStarted = false
        lastNotificationParams = null
        update(ServiceConfig.notificationParams.value.extended)
        updateJob = scope.launch {
            val screenFlow = service.receiveBroadcastFlow {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
            }.map { intent ->
                intent.action == Intent.ACTION_SCREEN_ON
            }.onStart {
                emit(isScreenOn())
            }

            screenFlow.distinctUntilChanged().collectLatest { screenOn ->
                if (!screenOn) return@collectLatest
                combine(
                    flow {
                        var idlePolls = 0
                        while (true) {
                            val onlyProxy = ServiceConfig.notificationParams.value.onlyStatisticsProxy
                            val summary = Core.getTrafficSummaryData(onlyProxy)
                            val speed = summary?.speed
                            val text = speed?.speedText ?: Core.getSpeedTrafficText(onlyProxy)
                            emit(text)
                            val isIdle = speed != null && speed.up == 0L && speed.down == 0L
                            idlePolls = if (isIdle) idlePolls + 1 else 0
                            delay(if (idlePolls >= 2) IDLE_POLL_INTERVAL_MS else ACTIVE_POLL_INTERVAL_MS)
                        }
                    },
                    ServiceConfig.notificationParams,
                ) { speedText, params -> params.withContentText(speedText) }
                    .distinctUntilChanged()
                    .collect(::update)
            }
        }
    }

    private fun isScreenOn() =
        service.getSystemService<PowerManager>()?.isInteractive ?: true

    private val notificationBuilder: NotificationCompat.Builder by lazy {
        val intent = Intent().setComponent(Components.mainActivity)

        NotificationCompat.Builder(
            service,
            GlobalState.NOTIFICATION_CHANNEL,
        ).apply {
            setSmallIcon(R.drawable.ic_service)
            setContentTitle("po0-clash")
            setContentIntent(intent.toPendingIntent)
            setPriority(NotificationCompat.PRIORITY_LOW)
            setCategory(NotificationCompat.CATEGORY_SERVICE)
            setOngoing(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                foregroundServiceBehavior = FOREGROUND_SERVICE_IMMEDIATE
            }
            setShowWhen(true)
            setOnlyAlertOnce(true)
        }
    }

    @Synchronized
    private fun update(params: ExtendedNotificationParams) {
        if (!active || params == lastNotificationParams) return
        lastNotificationParams = params
        val notification = with(notificationBuilder) {
            setContentTitle(params.title)
            setContentText(params.contentText)
            clearActions()
            if (params.showStopAction) {
                addAction(
                    0,
                    params.stopText,
                    QuickAction.STOP.quickIntent.toPendingIntent,
                )
            }
            build()
        }
        if (!foregroundStarted) {
            service.startForeground(notification)
            foregroundStarted = true
        } else {
            notificationManager?.notify(GlobalState.NOTIFICATION_ID, notification)
        }
    }

    @Suppress("DEPRECATION")
    @Synchronized
    override fun stop() {
        active = false
        foregroundStarted = false
        lastNotificationParams = null
        updateJob?.cancel()
        updateJob = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            service.stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            service.stopForeground(true)
        }
    }

    private companion object {
        const val ACTIVE_POLL_INTERVAL_MS = 3_000L
        const val IDLE_POLL_INTERVAL_MS = 10_000L
    }
}
