package tv.vizbee.demo

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * UIAutomator helper for memory/CPU/battery benchmarks.
 *
 * Puts the app into discovery or connected state so the shell script
 * can capture metrics externally (dumpsys meminfo, Perfetto trace, etc.).
 *
 * Instrumentation args:
 *   scenario        - "discovery" or "connected"
 *   deviceName      - Chromecast friendly name (required for "connected")
 *   actionWait      - ms to wait after casting starts (default 10000)
 *   settleTime      - ms to wait after launch before actions (default 60000)
 *   measureDuration - ms to hold state for external measurement (default 300000)
 */
@RunWith(AndroidJUnit4::class)
class CastSessionsBenchmarkHelper {

    private lateinit var device: UiDevice
    private lateinit var args: Bundle

    companion object {
        private const val PKG = "tv.vizbee.demo"

        // Vizbee SDK resource IDs
        private const val CAST_BUTTON_RES = "$PKG:id/clasptv_remote_menu_item"
        private const val DEVICE_LIST_RES = "$PKG:id/deviceList_list"
        private const val DEVICE_NAME_RES = "$PKG:id/deviceinfo_friendly_name"
        private const val DEVICE_CARD_RES = "$PKG:id/vzb_bottom_sheet_bottom_sheet"
        private const val STOP_BUTTON_RES = "$PKG:id/vzb_player_control_button_stop"
        private const val DISCONNECT_BUTTON_RES = "$PKG:id/devicestatus_disconnect_button"

        // App resource IDs
        private const val VIDEO_LIST_RES = "$PKG:id/VideoList"
        private const val WATCH_NOW_RES = "$PKG:id/btn_watchNow"
        private const val FIRST_VIDEO_TITLE = "Elephants Dream"

        private const val DEFAULT_ACTION_WAIT = 10_000L
        private const val DEFAULT_MEASURE_DURATION = 300_000L
        private const val DISCOVERY_TIMEOUT = 20_000L
        private const val CONNECTION_TIMEOUT = 60_000L
        private const val UI_TIMEOUT = 10_000L
    }

    @Before
    fun setUp() {
        device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
        args = InstrumentationRegistry.getArguments()
    }

    @Test
    fun castSessions() {
        val sessions = args.getString("sessions", "10")!!.toInt()
        val actionWait = args.getString("actionWait", "$DEFAULT_ACTION_WAIT")!!.toLong()
        val settleTime = args.getString("settleTime", "60000")!!.toLong()
        val playTime = args.getString("playTime", "30000")!!.toLong()
        val afterTime = args.getString("afterTime", "45000")!!.toLong()
        val deviceName: String = args.getString("deviceName")
            ?: run { fail("deviceName argument is required"); return }
        val context: Context = InstrumentationRegistry.getInstrumentation().context
        val launchIntent = context.packageManager.getLaunchIntentForPackage(PKG)
            ?: run { fail("Could not get launch intent for $PKG"); return }
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(launchIntent)
        Thread.sleep(settleTime)
        for (session in 1..sessions) {
            clickCastIcon()
            selectDevice(deviceName)
            waitForConnection()
            castVideo(actionWait)
            Thread.sleep(playTime)
            stopCasting()
            disconnect()
            repeat(2) {
                if (device.findObject(By.res(WATCH_NOW_RES)) != null) {
                    device.pressBack()
                    Thread.sleep(1_000)
                }
            }
            val done = Bundle()
            done.putString("status", "disconnected")
            done.putString("session", "$session")
            InstrumentationRegistry.getInstrumentation().sendStatus(0, done)
            Thread.sleep(if (session == sessions) afterTime + 60_000 else afterTime)
        }
    }

    // --- UI actions ---

    private fun clickCastIcon() {
        var castButton = device.wait(Until.findObject(By.res(CAST_BUTTON_RES)), 10_000)
        if (castButton == null && !device.hasObject(By.res(VIDEO_LIST_RES)) && !device.hasObject(By.res(WATCH_NOW_RES))) {
            device.pressBack()
            castButton = device.wait(Until.findObject(By.res(CAST_BUTTON_RES)), 10_000)
        }
        if (castButton != null) castButton.click()
        else if (device.hasObject(By.res(VIDEO_LIST_RES)) || device.hasObject(By.res(WATCH_NOW_RES))) device.click(device.displayWidth * 211 / 225, device.displayHeight * 29 / 400)
        else fail("Cast button not found (resource: $CAST_BUTTON_RES)")
    }

    private fun selectDevice(deviceName: String) {
        var list = device.wait(Until.findObject(By.res(DEVICE_LIST_RES)), 3_000)
        val stillConnected = device.findObject(By.res(DISCONNECT_BUTTON_RES))
        if (list == null && stillConnected != null) {
            stillConnected.click()
            Thread.sleep(5_000)
            clickCastIcon()
        }
        if (list == null) {
            list = device.wait(Until.findObject(By.res(DEVICE_LIST_RES)), DISCOVERY_TIMEOUT)
        }
        repeat(2) {
            if (list == null) {
                device.pressBack()
                Thread.sleep(5_000)
                clickCastIcon()
                list = device.wait(Until.findObject(By.res(DEVICE_LIST_RES)), DISCOVERY_TIMEOUT)
            }
        }
        if (list == null) {
            fail("Device list did not appear within ${DISCOVERY_TIMEOUT}ms")
        }

        device.wait(Until.findObject(By.res(DEVICE_NAME_RES)), DISCOVERY_TIMEOUT)

        val allDevices = device.findObjects(By.res(DEVICE_NAME_RES))
        val target = allDevices.firstOrNull {
            it.text?.equals(deviceName, ignoreCase = true) == true
        }
        if (target == null) {
            val available = allDevices.mapNotNull { it.text }
            fail(
                "Device '$deviceName' not found in device list. " +
                "Available devices: ${available.joinToString(", ") { "'$it'" }}"
            )
        }

        target!!.click()
    }

    private fun waitForConnection() {
        var gallery = device.wait(Until.findObject(By.res(VIDEO_LIST_RES)), CONNECTION_TIMEOUT / 2)
        if (gallery == null && device.findObject(By.res(DISCONNECT_BUTTON_RES)) != null) {
            device.pressBack()
            gallery = device.wait(Until.findObject(By.res(VIDEO_LIST_RES)), UI_TIMEOUT)
        }
        if (gallery == null) {
            gallery = device.wait(Until.findObject(By.res(VIDEO_LIST_RES)), CONNECTION_TIMEOUT / 2)
        }
        if (gallery == null) {
            fail("Video gallery did not reappear after device selection (connection may have failed)")
        }
    }

    private fun castVideo(actionWait: Long) {
        val video = device.wait(Until.findObject(By.text(FIRST_VIDEO_TITLE)), UI_TIMEOUT)
        if (video == null) {
            fail("Video '$FIRST_VIDEO_TITLE' not found in gallery")
        }
        video!!.click()

        val watchNow = device.wait(Until.findObject(By.res(WATCH_NOW_RES)), UI_TIMEOUT)
        if (watchNow == null) {
            fail("Watch Now button not found")
        }
        watchNow!!.click()

        Thread.sleep(actionWait)
    }

    private fun stopCasting() {
        val stopButton = device.wait(Until.findObject(By.res(STOP_BUTTON_RES)), 5_000)
        if (stopButton != null) {
            stopButton.click()
            device.wait(Until.findObject(By.res(VIDEO_LIST_RES)), UI_TIMEOUT)
        }
    }

    private fun disconnect() {
        run {
            clickCastIcon()
            val disconnectButton = device.wait(Until.findObject(By.res(DISCONNECT_BUTTON_RES)), UI_TIMEOUT)
            if (disconnectButton != null) {
                disconnectButton.click()
            }
        }
    }
}
