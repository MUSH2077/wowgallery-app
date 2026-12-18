package io.wowgallery.wowgallery

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.*
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** A bound, ephemeral process owns all WebView computation and its timeout. */
class SourceComputeClient(context: Context) {
    private val context = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())
    private val active = mutableMapOf<String, ServiceConnection>()
    private val servers = mutableMapOf<String, Messenger>()

    fun run(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: return result.error("query", "Missing computation ID", null)
        if (active.size >= 2 || active.containsKey(id)) return result.error("compute_busy", "Computation capacity reached", null)
        val args = call.arguments as? Map<*, *> ?: return result.error("query", "Invalid computation", null)
        val payload = JSONObject(args).toString()
        if (payload.length > 512 * 1024) return result.error("query", "Computation exceeds limit", null)
        var done = false
        var bound = false
        lateinit var connection: ServiceConnection
        lateinit var timeout: Runnable
        fun finish(value: String?, error: String?) {
            if (done) return
            done = true
            handler.removeCallbacks(timeout)
            active.remove(id)
            cancellations.remove(id)
            val server = servers.remove(id)
            if (error != null) try {
                server?.send(Message.obtain(null, 2).apply { data = Bundle().apply { putString("id", id) } })
            } catch (_: RemoteException) { /* Service already terminated. */ }
            if (bound) context.unbindService(connection)
            if (error != null) result.error(error, "Computation did not complete", null) else result.success(value)
        }
        val receiver = Messenger(Handler(Looper.getMainLooper()) { message ->
            finish(message.data.getString("value"), message.data.getString("error")); true
        })
        timeout = Runnable { finish(null, "compute_timeout") }
        connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                try {
                    val server = Messenger(binder)
                    servers[id] = server
                    server.send(Message.obtain(null, 1).apply {
                        data = Bundle().apply { putString("payload", payload) }; replyTo = receiver
                    })
                } catch (_: Exception) { finish(null, "compute_failed") }
            }
            override fun onServiceDisconnected(name: ComponentName) { finish(null, "compute_failed") }
            override fun onNullBinding(name: ComponentName) { finish(null, "compute_failed") }
            override fun onBindingDied(name: ComponentName) { finish(null, "compute_failed") }
        }
        active[id] = connection
        bound = context.bindService(Intent(context, SourceComputeService::class.java), connection, Context.BIND_AUTO_CREATE)
        if (!bound) { finish(null, "compute_failed"); return }
        handler.postDelayed(timeout, 15_000)
        // A cancellation message uses a separate lightweight connection below.
        cancellations[id] = { finish(null, "cancelled") }
    }

    private val cancellations = mutableMapOf<String, () -> Unit>()
    fun cancel(id: String) { cancellations.remove(id)?.invoke() }
}
