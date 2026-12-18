package io.wowgallery.wowgallery

import com.antonkarpenko.ffmpegkit.FFmpegKitConfig
import com.antonkarpenko.ffmpegkit.FFprobeSession
import com.antonkarpenko.ffmpegkit.SessionState
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/** Executes the host's existing FFprobe session on a fresh native thread. */
internal object VideoSaveProbeChannel {
    private val active = AtomicBoolean()

    fun execute(argument: Any?, result: MethodChannel.Result) {
        val id = when (argument) {
            is Int -> argument.toLong()
            is Long -> argument
            else -> null
        }
        val session = id?.takeIf { it > 0 }?.let { FFmpegKitConfig.getSession(it) }
        if (session !is FFprobeSession || session.state != SessionState.CREATED) {
            result.error("invalid_session", "Expected a created FFprobe session", null)
            return
        }
        if (!active.compareAndSet(false, true)) {
            result.error("probe_busy", "An FFprobe session is already running", null)
            return
        }

        // FFmpegKit n8.1.2 resets most FFprobe thread-local options at entry,
        // but keeps output_filename. A reused worker can reject the next -o.
        val worker = Thread({
            val code = try {
                FFmpegKitConfig.ffprobeExecute(session)
                if (session.state == SessionState.COMPLETED) session.returnCode?.value else null
            } catch (_: Exception) {
                null
            } finally {
                active.set(false)
            }
            if (code == null) {
                result.error("native_outcome_unknown", "FFprobe exit could not be established", null)
            } else {
                result.success(code)
            }
        }, "wowgallery-video-probe")
        try {
            worker.start()
        } catch (_: Exception) {
            active.set(false)
            result.error("probe_start_failed", "Could not start the FFprobe worker", null)
        }
    }
}
