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
    private var lastSuspended: Boolean? = null

    private fun isScreenOn() =
        service.getSystemService<PowerManager>()?.isInteractive ?: true

    private val isDeviceIdle: Boolean
        get() = service.getSystemService<PowerManager>()?.isDeviceIdleMode ?: false

    @Synchronized
    private fun updateSuspension(screenOn: Boolean) {
        if (!active) return
        val nextSuspended = !screenOn && isDeviceIdle
        if (lastSuspended == nextSuspended) return
        lastSuspended = nextSuspended
        Core.suspended(nextSuspended)
    }

    @Synchronized
    override fun start() {
        if (active) return
        active = true
        lastSuspended = null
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
        observeJob?.cancel()
        observeJob = null
        Core.suspended(false)
    }
}
