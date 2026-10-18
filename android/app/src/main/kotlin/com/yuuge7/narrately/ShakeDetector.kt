package com.yuuge7.narrately

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import kotlin.math.sqrt

/**
 * Reports a firm shake of the phone, used to keep a sleep timer going
 * without unlocking the screen. Listens only while something is subscribed,
 * which the app does only while a sleep timer is running.
 */
class ShakeDetector(private val context: Context) : SensorEventListener {
    private val sensorManager =
        context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var onShake: (() -> Unit)? = null
    private var lastShakeAt = 0L

    fun start(listener: () -> Unit) {
        onShake = listener
        val accelerometer = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sensorManager.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_UI)
    }

    fun stop() {
        sensorManager.unregisterListener(this)
        onShake = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        val x = event.values[0] / SensorManager.GRAVITY_EARTH
        val y = event.values[1] / SensorManager.GRAVITY_EARTH
        val z = event.values[2] / SensorManager.GRAVITY_EARTH
        val force = sqrt(x * x + y * y + z * z)
        if (force < SHAKE_THRESHOLD) return

        // One shake moves the phone back and forth several times; only the
        // first reading of it counts.
        val now = System.currentTimeMillis()
        if (now - lastShakeAt < SHAKE_GAP_MS) return
        lastShakeAt = now

        vibrate()
        onShake?.invoke()
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /** A short buzz, so the listener knows the shake registered in the dark. */
    private fun vibrate() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager)
                .defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createOneShot(80, VibrationEffect.DEFAULT_AMPLITUDE))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(80)
        }
    }

    private companion object {
        /** In multiples of gravity. A phone at rest reads 1. */
        const val SHAKE_THRESHOLD = 2.4f
        const val SHAKE_GAP_MS = 1200L
    }
}
