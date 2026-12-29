package com.chakcaad.aethone.fox

import android.content.Context

/// M4.3 sync — Android wiring of [FoxGuardianNet]: the start config reads
/// [FoxUnderlayProbe.current] (the app uid's default network, outside the
/// TUN) and each guardian session gets its own [FoxNetworkFollower], started
/// after a successful START and stopped with the session.
///
/// Usage (the future session owner; nothing in the main process owns a live
/// guardian session yet):
///   val net = FoxGuardianNetAndroid.create(ctx)
///   val engine = FoxGuardianEngine(FoxCoreClientEngineCore(client), vault, net, log)
object FoxGuardianNetAndroid {
    fun create(
        context: Context,
        dnsMemory: FoxDnsMemory = FoxDnsMemory(),
        dnsPreference: FoxDnsPreference = FoxDnsPreference.AUTO,
        endpoint: String? = null,
        server: String? = null,
    ): FoxGuardianNet {
        val app = context.applicationContext
        return FoxGuardianNet(
            underlay = { FoxUnderlayProbe.current(app) },
            dnsMemory = dnsMemory,
            dnsPreference = dnsPreference,
            endpoint = endpoint,
            server = server,
            followerFactory = { plan, sink ->
                val f = FoxNetworkFollower(app, FoxNetworkPolicy(dnsPreference, dnsMemory), plan, sink)
                object : FoxSessionFollower {
                    override fun start(initial: FoxUnderlay?) = f.start(initial)
                    override fun stop() = f.stop()
                }
            },
        )
    }
}
