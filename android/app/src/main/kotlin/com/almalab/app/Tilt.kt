package com.almalab.app

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.plugin.common.EventChannel

/**
 * How the phone is held (the channel «malaab/tilt»), for the shine on the
 * player's card: the direction of gravity, sideways and towards the member,
 * -1 to 1, while the card is on the screen. It needs no permission and is
 * kept nowhere.
 */
class Tilt(context: Context) : EventChannel.StreamHandler, SensorEventListener {
  private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
  private var events: EventChannel.EventSink? = null

  override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
    val sensor = sensors?.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
    events = sink
    sensors?.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
  }

  override fun onCancel(arguments: Any?) {
    sensors?.unregisterListener(this)
    events = null
  }

  // The phone's axes, turned to the iPhone's: gravity pulls where Android measures the push against it.
  override fun onSensorChanged(event: SensorEvent) {
    val g = SensorManager.GRAVITY_EARTH
    events?.success(doubleArrayOf((-event.values[0] / g).toDouble(), (event.values[1] / g).toDouble()))
  }

  override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}
