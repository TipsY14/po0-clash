package com.follow.clash.core

import android.net.InetAddresses
import android.os.Build
import java.net.InetAddress
import java.net.InetSocketAddress

object Core {
    private external fun startTun(
        fd: Int,
        cb: TunInterface,
        stack: String,
        address: String,
        dns: String,
    ): Boolean

    external fun forceGC()

    external fun updateDNS(
        dns: String,
    )

    private fun parseInetSocketAddress(address: String): InetSocketAddress {
        val colonIndex = address.lastIndexOf(':')
        require(colonIndex > 0 && colonIndex < address.length - 1) {
            "Invalid address: $address"
        }
        val port = address.substring(colonIndex + 1).toIntOrNull()?.takeIf { it in 0..65535 }
            ?: throw IllegalArgumentException("Invalid port in address: $address")
        val rawHost = address.substring(0, colonIndex)
        val host = if (rawHost.startsWith('[') && rawHost.endsWith(']') && rawHost.length > 2) {
            rawHost.substring(1, rawHost.length - 1)
        } else {
            rawHost
        }
        val inetAddress = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            InetAddresses.parseNumericAddress(host)
        } else {
            InetAddress.getByName(host)
        }
        return InetSocketAddress(inetAddress, port)
    }

    fun startTun(
        fd: Int,
        protect: (Int) -> Boolean,
        resolveUid: (protocol: Int, source: InetSocketAddress, target: InetSocketAddress) -> Int,
        resolvePackage: (uid: Int) -> String,
        stack: String,
        address: String,
        dns: String,
    ): Boolean {
        return startTun(
            fd,
            object : TunInterface {
                override fun protect(fd: Int): Boolean = protect(fd)

                override fun resolveUid(
                    protocol: Int,
                    source: String,
                    target: String,
                ): Int {
                    return resolveUid(
                        protocol,
                        parseInetSocketAddress(source),
                        parseInetSocketAddress(target),
                    )
                }

                override fun resolvePackage(uid: Int): String = resolvePackage(uid)
            },
            stack,
            address,
            dns,
        )
    }

    external fun suspended(
        suspended: Boolean,
    )

    external fun onNetworkChanged()

    external fun setUiVisible(
        visible: Boolean,
    )

    external fun setScreenOn(
        on: Boolean,
    )

    private external fun invokeMethod(
        data: String,
        cb: InvokeInterface,
    )

    fun invokeMethod(
        data: String,
        cb: (result: String?) -> Unit,
    ) {
        invokeMethod(
            data,
            object : InvokeInterface {
                override fun onResult(result: String?) {
                    cb(result)
                }
            },
        )
    }

    private external fun setEventListener(cb: InvokeInterface?)

    fun updateEventListener(
        callback: ((result: String?) -> Unit)?,
    ) {
        if (callback == null) {
            setEventListener(null)
        } else {
            setEventListener(
                object : InvokeInterface {
                    override fun onResult(result: String?) {
                        callback(result)
                    }
                },
            )
        }
    }

    fun quickSetup(
        initParamsString: String,
        setupParamsString: String,
        callback: (result: String?) -> Unit,
    ) {
        quickSetup(
            initParamsString,
            setupParamsString,
            object : InvokeInterface {
                override fun onResult(result: String?) {
                    callback(result)
                }
            },
        )
    }

    private external fun quickSetup(
        initParamsString: String,
        setupParamsString: String,
        cb: InvokeInterface,
    )

    external fun stopTun()

    external fun getTraffic(onlyStatisticsProxy: Boolean): String

    external fun getTotalTraffic(onlyStatisticsProxy: Boolean): String

    external fun getTrafficSummary(onlyStatisticsProxy: Boolean): String

    init {
        System.loadLibrary("core")
    }
}
