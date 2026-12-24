package com.example.edge_ai_example

import com.manukj.edge_gen_ai.EdgeGenAIToolExecutorApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.json.JSONObject

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        WeatherBridge.messenger = flutterEngine.dartExecutor.binaryMessenger
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (WeatherBridge.messenger === flutterEngine.dartExecutor.binaryMessenger) {
            WeatherBridge.messenger = null
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

// shortcut: the single-engine demo only serves calls while its activity is attached.
internal object WeatherBridge {
    var messenger: BinaryMessenger? = null

    suspend fun lookup(city: String): String = withContext(Dispatchers.Main.immediate) {
        require(city.isNotBlank()) { "City is required." }
        val active = checkNotNull(messenger) { "Open the Flutter example to use weather." }
        val executor = EdgeGenAIToolExecutorApi(active, "demoWeather")
        val args = JSONObject().put("city", city).toString()
        withTimeout(5000L) {
            suspendCancellableCoroutine<String> { reply ->
                executor.callTool("demoWeather", "getWeather", args) { result ->
                    if (reply.isActive) reply.resumeWith(result)
                }
            }
        }
    }
}


