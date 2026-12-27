package com.follow.clash.service.modules

import android.app.Service
import android.content.Intent
import android.os.PowerManager
import androidx.core.content.getSystemService
import com.follow.clash.common.receiveBroadcastFlow
import com.follow.clash.core.Core
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch

internal class SuspendModule(
    private val service: Service,
    private val scope: CoroutineScope,
) : ServiceModule {
    private var active = false
    private var observeJob: Job? = null
    private var lastScreenOn: Boolean? = null
    private var lastSuspended: Boolean? = null

    private fun isScreenOn() =
        service.getSystemService<PowerManager>()?.isInteractive ?: true

    private val isDeviceIdle: Boolean
        get() = service.getSystemService<PowerManager>()?.isDeviceIdleMode ?: false

    @Synchronized
    private fun updateState(screenOn: Boolean) {
        if (!active) return
        if (lastScreenOn != screenOn) {
            lastScreenOn = screenOn
            Core.setScreenOn(screenOn)
        }
        val nextSuspended = !screenOn && isDeviceIdle
        if (lastSuspended != nextSuspended) {
            lastSuspended = nextSuspended
            Core.suspended(nextSuspended)
        }
    }

    @Synchronized
    override fun start() {
        if (active) return
        active = true
        lastScreenOn = null
        lastSuspended = null
        observeJob = scope.launch {
            val stateFlow = service.receiveBroadcastFlow {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            }.map {
                isScreenOn()
            }.onStart {
                emit(isScreenOn())
            }

            stateFlow.collect(::updateState)
        }
    }

    @Synchronized
    override fun stop() {
        active = false
        lastScreenOn = null
        lastSuspended = null
        observeJob?.cancel()
        observeJob = null
        Core.setScreenOn(true)
        Core.suspended(false)
    }
}
