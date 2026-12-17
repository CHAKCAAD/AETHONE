package com.chakcaad.aethone.quickconnect

import android.app.Application
import android.app.PendingIntent
import android.content.Intent
import com.chakcaad.aethone.MainActivity
import com.chakcaad.aethone.QuickConnectHandoff
import com.chakcaad.aethone.WidgetToggleReceiver
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * The Intent side of the quick-connect hand-off: the launch intents the QS
 * tile (AethoneTileService.launchApp), the 4x2 home widget
 * (AethoneHomeWidget's connect button) and the widget toggle
 * (WidgetToggleReceiver) build arm the request exactly as MainActivity's
 * onCreate / onNewIntent read them, and the pull answers the contract map.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class QuickConnectHandoffRobolectricTest {
    private lateinit var ctx: Application

    @Before fun setUp() {
        ctx = RuntimeEnvironment.getApplication()
        QuickConnectHandoff.resetForTest()
    }

    /** MainActivity.onCreate's exact read of a fresh launch. */
    private fun coldStart(intent: Intent?, restored: Boolean = false) =
        QuickConnectHandoff.armOnCreate(
            extra = QuickConnectHandoff.extraOf(intent),
            restored = restored,
            fromHistory = QuickConnectHandoff.isFromHistory(intent),
        )

    /** The tile's launch intent (AethoneTileService.launchApp), via its API-34 PendingIntent. */
    private fun tileIntent(): Intent {
        val launch = Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(MainActivity.EXTRA_QUICK_CONNECT, true)
        val pi = PendingIntent.getActivity(ctx, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        return shadowOf(pi).savedIntent
    }

    /** The home widget's connect button intent (AethoneHomeWidget.build, request code 22). */
    private fun widgetIntent(): Intent {
        val launch = Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(MainActivity.EXTRA_QUICK_CONNECT, true)
        val pi = PendingIntent.getActivity(
            ctx, 22, launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return shadowOf(pi).savedIntent
    }

    @Test fun tileColdStartArmsAndThePullAnswersTheMapOnce() {
        assertTrue(coldStart(tileIntent()))
        val first: Any = QuickConnectHandoff.take()
        assertTrue(first is Map<*, *>)
        assertEquals(mapOf("connect" to true), first)
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }

    @Test fun widgetColdStartArmsAndThePullAnswersTheMapOnce() {
        assertTrue(coldStart(widgetIntent()))
        assertEquals(mapOf("connect" to true), QuickConnectHandoff.take())
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }

    @Test fun widgetToggleReceiverLaunchesWithTheRequest() {
        WidgetToggleReceiver().onReceive(ctx, Intent(WidgetToggleReceiver.ACTION_TOGGLE))
        val started = shadowOf(ctx).nextStartedActivity
        assertNotNull(started)
        assertEquals(MainActivity::class.java.name, started.component?.className)
        assertTrue(QuickConnectHandoff.extraOf(started))
        assertTrue(coldStart(started))
        assertEquals(mapOf("connect" to true), QuickConnectHandoff.take())
    }

    @Test fun tileAndWidgetWarmRelaunchArmViaOnNewIntent() {
        assertTrue(QuickConnectHandoff.armOnNewIntent(QuickConnectHandoff.extraOf(tileIntent())))
        assertEquals(mapOf("connect" to true), QuickConnectHandoff.take())
        assertTrue(QuickConnectHandoff.armOnNewIntent(QuickConnectHandoff.extraOf(widgetIntent())))
        assertEquals(mapOf("connect" to true), QuickConnectHandoff.take())
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }

    @Test fun plainLauncherIntentArmsNothing() {
        val plain = Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        assertFalse(QuickConnectHandoff.extraOf(plain))
        assertFalse(coldStart(plain))
        assertFalse(QuickConnectHandoff.extraOf(null))
        assertFalse(coldStart(null))
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }

    @Test fun recentsRelaunchOfTheTileIntentNeverReFires() {
        val fromRecents = tileIntent().addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)
        assertTrue(QuickConnectHandoff.isFromHistory(fromRecents))
        assertFalse(coldStart(fromRecents))
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }

    @Test fun restoredActivityNeverReFiresTheWidgetIntent() {
        assertFalse(coldStart(widgetIntent(), restored = true))
        assertEquals(mapOf("connect" to false), QuickConnectHandoff.take())
    }
}
