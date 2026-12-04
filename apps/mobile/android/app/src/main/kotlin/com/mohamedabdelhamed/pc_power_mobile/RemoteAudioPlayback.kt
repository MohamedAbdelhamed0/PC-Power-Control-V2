package com.mohamedabdelhamed.pc_power_mobile

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Process
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ArrayBlockingQueue

internal object RemoteAudioPlayback {
    private var current: Player? = null

    fun install(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "pc_power/remote_audio")
            .setMethodCallHandler { call, result ->
                val id = call.argument<String>("id")
                if (id.isNullOrEmpty()) {
                    result.error("audio_arguments", "An audio stream ID is required.", null)
                    return@setMethodCallHandler
                }
                try {
                    when (call.method) {
                        "start" -> {
                            val rate = requireNotNull(call.argument<Int>("rate"))
                            require(rate in 8_000..192_000)
                            stop()
                            current = Player(id, rate)
                            result.success(null)
                        }
                        "write" -> {
                            val bytes = requireNotNull(call.argument<ByteArray>("pcm"))
                            require(bytes.isNotEmpty() && bytes.size <= 15_360 && bytes.size % 4 == 0)
                            val player = current?.takeIf { it.id == id }
                            check(player != null && player.enqueue(bytes))
                            result.success(null)
                        }
                        "stop" -> {
                            if (current?.id == id) stop()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    if (current?.id == id) stop()
                    result.error("audio_playback", "Android could not play PC audio.", null)
                }
            }
    }

    fun stop() {
        current?.close()
        current = null
    }

    private class Player(val id: String, rate: Int) {
        private val packets = ArrayBlockingQueue<ByteArray>(6)
        @Volatile private var running = true
        private val output: AudioTrack
        private val worker: Thread

        init {
            val channelMask = AudioFormat.CHANNEL_OUT_STEREO
            val encoding = AudioFormat.ENCODING_PCM_16BIT
            val minimum = AudioTrack.getMinBufferSize(rate, channelMask, encoding)
            check(minimum > 0)
            output = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(encoding)
                        .setSampleRate(rate)
                        .setChannelMask(channelMask)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(minimum, (rate / 25) * 4))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            worker = Thread(::play, "pc-power-audio")
            try {
                check(output.state == AudioTrack.STATE_INITIALIZED)
                output.play()
                worker.start()
            } catch (error: Exception) {
                output.release()
                throw error
            }
        }

        fun enqueue(packet: ByteArray): Boolean {
            if (!running) return false
            if (!packets.offer(packet)) {
                packets.poll()
                packets.offer(packet)
            }
            return true
        }

        fun close() {
            running = false
            packets.clear()
            // Pause discards the current blocking write, then the worker releases the track.
            runCatching { output.pause() }
            worker.interrupt()
        }

        private fun play() {
            try {
                runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO) }
                while (running) {
                    val packet = packets.take()
                    val samples = ShortArray(packet.size / 2)
                    ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(samples)
                    var offset = 0
                    while (running && offset < samples.size) {
                        val written = output.write(samples, offset, samples.size - offset, AudioTrack.WRITE_BLOCKING)
                        if (written <= 0) return
                        offset += written
                    }
                }
            } catch (_: InterruptedException) {
                // The viewer was muted or closed.
            } finally {
                running = false
                runCatching { output.pause() }
                runCatching { output.flush() }
                output.release()
            }
        }
    }
}
