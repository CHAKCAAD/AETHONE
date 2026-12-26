package com.chakcaad.aethone

import android.content.Intent
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The QS tile / home widget quick-connect hand-off — the ONE native owner
 * of the request and of its wire contract with Dart
 * (`lib/connection/quick_connect.dart`, `QuickConnectContract`; the
 * Dart contract test reads the constants below from this file, so the
 * two sides can never drift apart again).
 *
 * The contract:
 *  * the surfaces launch [MainActivity] with [EXTRA] = true;
 *  * the activity ARMS the request ([armOnCreate] / [armOnNewIntent]);
 *  * Dart PULLS it with [METHOD_TAKE] and always receives a map
 *    `{ [KEY_CONNECT]: Boolean }` ([take]) — never a bare Boolean (the
 *    Dart cast of a bare Boolean vs. this map was the cold-start crash);
 *  * a live activity additionally POKES Dart with [METHOD_POKE] (no
 *    payload): the poke only tells Dart to pull now — it never carries
 *    the request itself, so the poke and the resume pull can never both
 *    connect: [take] is an atomic test-and-clear, exactly one pull wins.
 *
 * Pure Kotlin apart from the two Intent readers, so the decision logic is
 * covered by plain JVM tests (QuickConnectHandoffTest) and the Intent
 * side by Robolectric (QuickConnectHandoffRobolectricTest).
 */
object QuickConnectHandoff {
    /** The launch-intent extra (tile, home widget, widget toggle). */
    const val EXTRA = "com.chakcaad.aethone.QUICK_CONNECT"

    /** Dart → native: consume the pending request. */
    const val METHOD_TAKE = "takeQuickConnect"

    /** Native → Dart: «a request is pending — pull it now». */
    const val METHOD_POKE = "quickConnect"

    /** The answer map's single key. */
    const val KEY_CONNECT = "connect"

    private val pending = AtomicBoolean(false)

    /**
     * Whether a fresh activity launch arms the request. A RESTORED
     * activity (savedInstanceState != null — a recreation, or the restart
     * after process death) and a relaunch from Recents re-deliver the
     * ORIGINAL launch intent, extra included: those are not a new tap and
     * must never re-fire an old quick-connect.
     */
    fun shouldArmOnCreate(extra: Boolean, restored: Boolean, fromHistory: Boolean): Boolean =
        extra && !restored && !fromHistory

    /** onCreate: the launch defines the pending state (a plain launch clears a stale one). */
    fun armOnCreate(extra: Boolean, restored: Boolean, fromHistory: Boolean): Boolean {
        val arm = shouldArmOnCreate(extra, restored, fromHistory)
        pending.set(arm)
        return arm
    }

    /** onNewIntent (singleTop relaunch): only a request ARMS — a plain relaunch never clears one. */
    fun armOnNewIntent(extra: Boolean): Boolean {
        if (extra) pending.set(true)
        return extra
    }

    /** True while a request waits for Dart (diagnostics / tests). */
    fun isPending(): Boolean = pending.get()

    /** The [METHOD_TAKE] answer: test-and-clear, always the contract map. */
    fun take(): Map<String, Boolean> = answer(pending.getAndSet(false))

    /** The contract shape for [ask]. */
    fun answer(ask: Boolean): Map<String, Boolean> = mapOf(KEY_CONNECT to ask)

    fun extraOf(intent: Intent?): Boolean =
        intent?.getBooleanExtra(EXTRA, false) == true

    fun isFromHistory(intent: Intent?): Boolean =
        intent != null && (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

    /** Tests only. */
    internal fun resetForTest() {
        pending.set(false)
    }
}
