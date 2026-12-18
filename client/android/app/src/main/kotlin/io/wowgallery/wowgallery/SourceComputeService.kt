package io.wowgallery.wowgallery

import android.app.Service
import android.content.Intent
import android.os.*
import android.webkit.*
import java.io.ByteArrayInputStream
import java.util.UUID
import org.json.JSONObject

/** No credentials, filesystem or network are available to the computation page.
 * The separate process/profile prevents a hung renderer from affecting sign-in.
 */
class SourceComputeService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val views = mutableSetOf<WebView>()
    private val cancellations = mutableMapOf<String, () -> Unit>()
    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= 28) {
            WebView.setDataDirectorySuffix("source_compute")
            CookieManager.getInstance().setAcceptCookie(false)
        }
    }
    override fun onBind(intent: Intent?) = Messenger(Handler(Looper.getMainLooper()) { message ->
        if (message.what == 1) execute(message.data.getString("payload") ?: "{}", message.replyTo)
        if (message.what == 2) cancellations.remove(message.data.getString("id"))?.invoke()
        true
    }).binder

    @Suppress("SetJavaScriptEnabled")
    private fun execute(payload: String, reply: Messenger) {
        if (Build.VERSION.SDK_INT < 28) { send(reply, null, "unsupported"); return }
        if (views.size >= 2) { send(reply, null, "compute_busy"); return }
        val args = try { JSONObject(payload) } catch (_: Exception) { send(reply, null, "query"); return }
        val module = args.optString("moduleBase64")
        val adapter = args.optString("adapter")
        val id = args.optString("id")
        if (module.length > 350_000 || adapter.length > 65_536 || adapter.isEmpty()) {
            send(reply, null, "query"); return
        }
        val web = WebView(this)
        views.add(web)
        web.settings.apply {
            javaScriptEnabled = true
            blockNetworkLoads = true
            blockNetworkImage = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        var finished = false
        lateinit var timeout: Runnable
        fun finish(value: String?, error: String?) {
            if (finished) return
            finished = true
            handler.removeCallbacks(timeout)
            web.removeJavascriptInterface("ComputationResult")
            web.stopLoading()
            web.destroy()
            views.remove(web)
            cancellations.remove(id)
            send(reply, value, error)
        }
        timeout = Runnable { finish(null, "compute_timeout") }
        cancellations[id] = { finish(null, "cancelled") }
        web.addJavascriptInterface(object {
            @JavascriptInterface fun complete(value: String) {
                handler.post { if (value.length <= 65_536) finish(value, null) else finish(null, "compute_limit") }
            }
            @JavascriptInterface fun failed() { handler.post { finish(null, "compute_failed") } }
        }, "ComputationResult")
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) =
                WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
            override fun onPageFinished(view: WebView, url: String) {
                if (finished) return
                val env = args.optJSONObject("environment") ?: JSONObject()
                val rawInput = args.opt("input")
                val input = if (rawInput is String) JSONObject.quote(rawInput) else rawInput?.toString() ?: "null"
                val script = """
                    (async()=>{try{
                    const env=${env};
                    for(const [name,content] of Object.entries(env.meta||{})) {
                      const el=document.createElement('meta');el.name=name;el.content=String(content);document.head.append(el);
                    }
                    for(const item of env.links||[]) {
                      const el=document.createElement('link');el.rel=String(item.rel);el.setAttribute('href',String(item.href));document.head.append(el);
                    }
                    const bytes=Uint8Array.from(atob(${JSONObject.quote(module)}),c=>c.charCodeAt(0));
                    const adapter=($adapter);
                    const result=await adapter(bytes,env,$input);
                    ComputationResult.complete(JSON.stringify({result,userAgent:navigator.userAgent}));
                    }catch(e){ComputationResult.failed();}})();
                """.trimIndent()
                view.evaluateJavascript(script, null)
            }
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                finish(null, "compute_failed"); return true
            }
        }
        handler.postDelayed(timeout, 12_000)
        val page = """
            <html><head><meta http-equiv="Content-Security-Policy"
            content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval'; connect-src 'none'; frame-src 'none'; child-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"></head><body></body></html>
        """.trimIndent()
        web.loadDataWithBaseURL("https://${UUID.randomUUID()}.source-compute.invalid/", page, "text/html", "utf-8", null)
    }
    private fun send(reply: Messenger, value: String?, error: String?) {
        try { reply.send(Message.obtain(null, 2).apply { data = Bundle().apply { putString("value", value); putString("error", error) } }) }
        catch (_: RemoteException) { /* The owning invocation was cancelled. */ }
    }
    override fun onDestroy() {
        for (view in views) view.destroy()
        views.clear()
        super.onDestroy()
        // This process contains only this bound service and its private WebView.
        android.os.Process.killProcess(android.os.Process.myPid())
    }
}
