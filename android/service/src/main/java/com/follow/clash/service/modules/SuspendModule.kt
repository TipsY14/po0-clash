package com.follow.clash.service.modules

import android.app.Service
import android.content.Intent
import android.os.PowerManager
import androidx.core.content.getSystemService
import com.follow.clash.common.receiveBroadcastFlow
import com.follow.clash.core.Core
import com.follow.clash.service.models.getTrafficSummaryData
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

internal class SuspendModule(
    private val service: Service,
    private val scope: CoroutineScope,
) : ServiceModule {
    private var active = false
    private var observeJob: Job? = null
    private var idleSuspendJob: Job? = null
    private var lastSuspended: Boolean? = null

    private fun isScreenOn() =
        service.getSystemService<PowerManager>()?.isInteractive ?: true

    private val isDeviceIdle: Boolean
        get() = service.getSystemService<PowerManager>()?.isDeviceIdleMode ?: false

    private fun setSuspendedLocked(nextSuspended: Boolean) {
        if (lastSuspended == nextSuspended) return
        lastSuspended = nextSuspended
        Core.suspended(nextSuspended)
    }

    private fun scheduleIdleSoftSuspendLocked() {
        if (lastSuspended == true || idleSuspendJob?.isActive == true) return
        idleSuspendJob = scope.launch {
            delay(SCREEN_OFF_GRACE_MS)
            while (isActive) {
                val shouldCheck = synchronized(this@SuspendModule) {
                    active && !isScreenOn() && lastSuspended != true
                }
                if (!shouldCheck) break
                val before = Core.getTrafficSummaryData(false)?.total
                delay(IDLE_SAMPLE_WINDOW_MS)
                val after = Core.getTrafficSummaryData(false)?.total
                val delta = if (before != null && after != null) {
                    (after.up - before.up).coerceAtLeast(0L) +
                        (after.down - before.down).coerceAtLeast(0L)
                } else {
                    Long.MAX_VALUE
                }
                if (delta <= IDLE_TRAFFIC_THRESHOLD_BYTES) {
                    synchronized(this@SuspendModule) {
                        if (active && !isScreenOn()) {
                            setSuspendedLocked(true)
                        }
                    }
                    break
                }
                delay(IDLE_RETRY_DELAY_MS)
            }
        }
    }

    @Synchronized
    private fun updateSuspension(screenOn: Boolean) {
        if (!active) return
        if (screenOn) {
            idleSuspendJob?.cancel()
            idleSuspendJob = null
            setSuspendedLocked(false)
            return
        }
        if (isDeviceIdle) {
            idleSuspendJob?.cancel()
            idleSuspendJob = null
            setSuspendedLocked(true)
            return
        }
        scheduleIdleSoftSuspendLocked()
    }

    @Synchronized
    override fun start() {
        if (active) return
        active = true
        lastSuspended = null
        idleSuspendJob?.cancel()
        idleSuspendJob = null
        observeJob = scope.launch {
            val screenFlow = service.receiveBroadcastFlow {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            }.map {
                isScreenOn()
            }.onStart {
                emit(isScreenOn())
            }

            screenFlow.collect(::updateSuspension)
        }
    }

    @Synchronized
    override fun stop() {
        active = false
        lastSuspended = null
        idleSuspendJob?.cancel()
        idleSuspendJob = null
        observeJob?.cancel()
        observeJob = null
        Core.suspended(false)
    }

    private companion object {
        const val SCREEN_OFF_GRACE_MS = 180_000L
        const val IDLE_SAMPLE_WINDOW_MS = 30_000L
        const val IDLE_RETRY_DELAY_MS = 60_000L
        const val IDLE_TRAFFIC_THRESHOLD_BYTES = 4_096L
    }
}
