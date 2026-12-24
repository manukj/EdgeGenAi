package com.manukj.edge_gen_ai

import io.flutter.plugin.common.BinaryMessenger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicReference

/** AppFunctionService does not receive a Flutter engine or conversation ID.
 * Bind one tool-enabled turn at a time and reject calls outside that turn. */
object EdgeAppFunctionBridge {
    internal class Turn(
        val names: Set<String>,
        val invoke: suspend (String, String) -> String,
    )

    private val active = AtomicReference<Turn?>()

    internal fun attach(turn: Turn) {
        check(active.compareAndSet(null, turn)) { "An AppFunction turn is already active." }
    }

    internal fun detach(turn: Turn) {
        active.compareAndSet(turn, null)
    }

    internal fun turn(messenger: BinaryMessenger, id: String, names: List<String>): Turn {
        val api = EdgeToolExecutorApi(messenger, id)
        return Turn(names.toSet()) { name, args ->
            withContext(Dispatchers.Main.immediate) {
                suspendCancellableCoroutine { reply ->
                    api.callTool(id, name, args) { result ->
                        if (reply.isActive) reply.resumeWith(result)
                    }
                }
            }
        }
    }

    suspend fun call(name: String, args: JSONObject): String {
        val turn = checkNotNull(active.get()) { "No active Flutter Agent turn." }
        require(name in turn.names) { "Tool is not enabled for this turn." }
        return withTimeout(30000L) { turn.invoke(name, args.toString()) }
    }
}
