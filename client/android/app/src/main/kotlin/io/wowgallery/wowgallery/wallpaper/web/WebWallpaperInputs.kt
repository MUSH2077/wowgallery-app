/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
// Keep the latest input of each kind while WebView is processing the previous batch.
internal class WebWallpaperInputs(private val evaluate: (String, () -> Unit) -> Unit) {
    private val pending = mutableMapOf<String, String>()
    private var inFlight = false
    private var generation = 0
    private var audioEnabled = false

    fun setAudioEnabled(enabled: Boolean) {
        if (audioEnabled == enabled) return
        audioEnabled = enabled
        if (enabled) pending.remove("audio") else queue("audio", "[]")
    }

    fun queue(kind: String, arguments: String) {
        pending[kind] = "window.__wallforge?.$kind($arguments);"
        send()
    }

    private fun send() {
        if (inFlight || pending.isEmpty()) return
        val script = pending.values.joinToString("")
        pending.clear()
        inFlight = true
        val batch = generation
        evaluate(script) {
            if (batch == generation) {
                inFlight = false
                send()
            }
        }
    }

    fun reset(): Boolean {
        val clearAudio = audioEnabled || pending.containsKey("audio")
        audioEnabled = false
        generation++
        inFlight = false
        pending.clear()
        return clearAudio
    }
}
