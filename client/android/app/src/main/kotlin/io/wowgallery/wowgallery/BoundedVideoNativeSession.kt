package io.wowgallery.wowgallery

import com.antonkarpenko.ffmpegkit.FFmpegKitConfig
import com.antonkarpenko.ffmpegkit.FFmpegSession
import com.antonkarpenko.ffmpegkit.SessionState

/** Keeps the real process-local object, not a caller's completed boolean or
 * an evictable history lookup. Only nativeFFmpegExecute returning reaches
 * complete(ReturnCode) in the fixed wrapper; failure/null remains unknown. */
internal class ActualBoundedVideoSession private constructor(
    private val session: FFmpegSession,
) : BoundedVideoNativeSession {
    override val id: Long get() = session.sessionId
    override val isFfmpeg: Boolean get() = session.isFFmpeg
    override fun created() = session.state == SessionState.CREATED
    override fun arguments(): List<String> = session.arguments.toList()
    override fun completedReturnCode(): Int? =
        if (session.state == SessionState.COMPLETED) session.returnCode?.value else null

    companion object {
        fun find(id: Long): ActualBoundedVideoSession {
            val session = FFmpegKitConfig.getSession(id)
            if (session !is FFmpegSession) throw BoundedVideoOutputException("invalid_session")
            return ActualBoundedVideoSession(session)
        }
    }
}
