package com.chakcaad.aethone.fox.channel

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.chakcaad.aethone.fox.FoxEngineOwner
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// M4.4 (docs/M4.4-FOX-ENGINE-WIRING.md §3.1) — the `aethone/fox` channel,
/// Fox (Experimental)'s whole Dart surface. Own channel (like ShieldChannel
/// / UpdateChannel) so the shared `aethone/engine` handler is untouched.
///
/// Methods (every reply is a map of flags, codes, ports and counters — no
/// token, no SOCKS secret):
///  * `gate`   → {visible, experimental, debuggable, signedIn, vault, port, tcpOnly}
///  * `start`  → {ok, port, tcpOnly} | {ok:false, code: E_*, kind, message}
///  * `stop`   → {ok, stopped}
///  * `status` → {running, port, code?, kind?, message?, credential{flags}}
///  * `probe`  → {ok, pingMs, ip, loc} | {ok:false, code, kind, message}
///  * `signInBegin` → {ok} | {ok:false, code}  (M4.6.1; opens FoxSignInActivity, debug only)
///  * `signInState` → {attempt, state, reason, retryable, accountHint (masked), sessionLeftOpen, policy}
///  * `signInCancel` → same shape as signInState
/// A failure is a normal reply with `ok:false` + a typed E_* code (Dart maps
/// it to FoxErrorKind); PlatformException is reserved for "the call itself
/// broke" (code `foxChannelFailed`).
object FoxChannel {
    const val NAME = "aethone/fox"

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            val owner = FoxEngineOwner.get(app)
            val block: (() -> Map<String, Any?>)? = when (call.method) {
                "gate" -> owner::gate
                "start" -> owner::start
                "stop" -> owner::stop
                "status" -> owner::status
                "probe" -> fun(): Map<String, Any?> = owner.probe(call.argument<Int>("timeoutMs") ?: 15_000)
                // M4.6.1: native sign-in (debug builds only); replies carry
                // states, codes and a masked email — never a token.
                "signInBegin" -> owner::signInBegin
                "signInState" -> owner::signInState
                "signInCancel" -> owner::signInCancel
                else -> null
            }
            if (block == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            owner.onWorker(block) { value, error ->
                main.post {
                    if (error != null) {
                        result.error("foxChannelFailed", error.javaClass.simpleName, null)
                    } else {
                        result.success(value)
                    }
                }
            }
        }
    }
}
