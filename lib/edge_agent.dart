import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'edge_gen_ai_platform_interface.dart';
import 'edge_gen_ai_tool.dart';
import 'src/capabilities.dart';
import 'src/messages.g.dart';
import 'src/session_tool_executor.dart';

enum EdgeAgentBackend { androidNative, androidManaged, appleNative }

sealed class EdgeAgentEvent {
  const EdgeAgentEvent();
}

/// Cumulative text so far. Replace the previous display value on every update.
final class EdgeAgentText extends EdgeAgentEvent {
  const EdgeAgentText(this.text);
  final String text;
}

final class EdgeAgentCompleted extends EdgeAgentEvent {
  const EdgeAgentCompleted(this.text);
  final String text;
}

final class EdgeAgentCancelled extends EdgeAgentEvent {
  const EdgeAgentCancelled();
}

final class EdgeAgentFailure extends EdgeAgentEvent {
  const EdgeAgentFailure(this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

class _NativeEvents extends EdgeAgentEvents {
  final callbacks = <String, void Function(String)>{};
  @override
  void text(String requestId, String cumulativeText) =>
      callbacks[requestId]?.call(cumulativeText);
}

/// Optional ML Kit AgentSession settings. Omitted values use SDK defaults.
/// Apple ignores these settings. Managed Android rejects native-only settings.
class AndroidAgentOptions {
  AndroidAgentOptions({
    this.maxTurns,
    this.compactAfterTurns,
    List<String> appFunctions = const [],
  }) : appFunctions = List.unmodifiable(appFunctions) {
    for (final value in [maxTurns, compactAfterTurns]) {
      if (value != null && (value < 1 || value > 0x7fffffff)) {
        throw RangeError.range(value, 1, 0x7fffffff);
      }
    }
  }

  /// Maximum execution steps in one native request.
  final int? maxTurns;

  /// Interval for ML Kit session compaction.
  final int? compactAfterTurns;

  /// Explicit allowlist of discoverable, automatically executable AppFunctions.
  final List<String> appFunctions;
}

/// One conversation. Dispose when finished to release platform history.
class EdgeAgent {
  EdgeAgent({
    this.instructions = '',
    List<EdgeTool> tools = const [],
    this.android,
  }) : tools = List.unmodifiable(tools) {
    if (tools.map((t) => t.name).toSet().length != tools.length) {
      throw ArgumentError('Tool names must be unique.');
    }
  }

  final String instructions;
  final List<EdgeTool> tools;
  final AndroidAgentOptions? android;
  static int _next = 0;
  final _id = 'agent-${_next++}';
  final _platform = EdgePlatform.instance;
  static final _events = _NativeEvents();
  String? _nativeRequest;
  final _android = EdgeAndroidApi();
  EdgeAgentBackend? _backend;
  String? _nativeSnapshot;
  Completer<void>? _pending;
  bool _disposed = false;
  bool _stopped = false;
  bool _generating = false;

  /// Selected on the first successful availability check, fixed for this agent.
  EdgeAgentBackend? get backend => _backend;

  Future<EdgeAvailability> checkAvailability() async {
    if (_disposed) throw StateError('Agent is disposed.');
    final status = await EdgeFeature.agent.checkAvailability();
    if (status != EdgeAvailability.available || _backend != null) return status;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final native = await EdgeFeature.nativeFunctionCalling
          .checkAvailability();
      if (native == EdgeAvailability.available) {
        _backend = EdgeAgentBackend.androidNative;
      } else if (native == EdgeAvailability.unavailable) {
        if (android?.appFunctions.isNotEmpty == true ||
            android?.compactAfterTurns != null ||
            android?.maxTurns != null) {
          throw UnsupportedError(
            'AndroidAgentOptions require native Android Agent support.',
          );
        }
        _backend = EdgeAgentBackend.androidManaged;
      } else {
        return native;
      }
    } else if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      _backend = EdgeAgentBackend.appleNative;
    } else {
      return EdgeAvailability.unavailable;
    }
    return status;
  }

  Stream<EdgeDownloadProgress> downloadModel() =>
      EdgeFeature.agent.downloadModel();

  Future<T> _exclusive<T>(Future<T> Function() operation) async {
    if (_disposed || _pending != null) {
      throw StateError('Agent is disposed or busy.');
    }
    final done = _pending = Completer<void>();
    _stopped = false;
    try {
      await requireAvailable(EdgeFeature.agent, check: checkAvailability);
      _checkStopped();
      return await operation();
    } finally {
      _pending = null;
      done.complete();
    }
  }

  void _checkStopped() {
    if (_stopped || _disposed) throw EdgeCancelledError();
  }

  Future<String> run(String prompt) => _run(prompt, null);

  /// Emits text updates followed by exactly one completed, cancelled or failure event.
  Stream<EdgeAgentEvent> runStream(String prompt) {
    late final StreamController<EdgeAgentEvent> output;
    var finished = false;
    Completer<void>? owner;
    Future<void> start() async {
      String? last;
      void update(String text) {
        if (!_stopped && !finished && text != last) {
          last = text;
          output.add(EdgeAgentText(text));
        }
      }

      try {
        final idle = _pending == null;
        final response = _run(prompt, update);
        if (idle) owner = _pending;
        final answer = await response;
        update(answer);
        output.add(EdgeAgentCompleted(answer));
      } on EdgeCancelledError {
        output.add(const EdgeAgentCancelled());
      } catch (error, stack) {
        output.add(EdgeAgentFailure(error, stack));
      } finally {
        finished = true;
        await output.close();
      }
    }

    output = StreamController(
      onListen: start,
      onCancel: () async {
        if (!finished && owner != null && owner == _pending) await stop();
      },
    );
    return output.stream;
  }

  Future<String> _run(
    String prompt,
    void Function(String)? update,
  ) => _exclusive(() async {
    final native = backend == EdgeAgentBackend.androidNative;
    final functions = {
      ...?android?.appFunctions,
      for (final tool in tools) tool.name,
    };
    if (native && functions.isNotEmpty) {
      await requireAvailable(EdgeFeature.appFunctions);
    }
    final inlineInstructions =
        backend == EdgeAgentBackend.androidManaged &&
        instructions.isNotEmpty &&
        await EdgeFeature.systemInstructions.checkAvailability() !=
            EdgeAvailability.available;
    _checkStopped();
    _generating = true;
    try {
      if (native) {
        // Separate IDs prevent a delayed native event reaching a later turn.
        final request = _nativeRequest = 'turn-${_next++}';
        if (update != null) {
          EdgeAgentEvents.setUp(_events);
          _events.callbacks[request] = update;
        }
        if (tools.isNotEmpty) {
          EdgeToolExecutorApi.setUp(
            SessionToolExecutor({
              request: {for (final tool in tools) tool.name: tool},
            }),
            messageChannelSuffix: request,
          );
        }
        final reply = await _android.runAgent(
          request,
          prompt,
          instructions,
          functions.toList(),
          android?.maxTurns,
          android?.compactAfterTurns,
          _nativeSnapshot,
        );
        _checkStopped();
        _nativeSnapshot = reply.snapshot;
        return reply.text;
      }
      final stream = _platform.generateContent(
        _id,
        inlineInstructions
            ? 'Instructions: $instructions\nUser: $prompt'
            : prompt,
        useMemory: true,
        tools: tools,
        options: EdgeGenerationOptions(
          systemInstructions: instructions.isEmpty || inlineInstructions
              ? null
              : instructions,
        ),
      );
      var text = '';
      await for (final chunk in stream) {
        _checkStopped();
        text = chunk;
        update?.call(chunk);
      }
      _checkStopped();
      return text;
    } catch (_) {
      _checkStopped();
      rethrow;
    } finally {
      if (_nativeRequest != null && tools.isNotEmpty) {
        EdgeToolExecutorApi.setUp(null, messageChannelSuffix: _nativeRequest!);
      }
      _events.callbacks.remove(_nativeRequest);
      _nativeRequest = null;
      _generating = false;
    }
  });

  Future<void> stop() async {
    if (_pending == null || _stopped) return;
    _stopped = true;
    if (!_generating) return;
    if (backend == EdgeAgentBackend.androidNative) {
      if (tools.isNotEmpty) {
        EdgeToolExecutorApi.setUp(null, messageChannelSuffix: _nativeRequest!);
      }
      await _android.stopAgent(_nativeRequest!);
    } else {
      await _platform.stopGeneration(_id);
    }
  }

  Future<void> resetConversation() => _exclusive(_clear);

  Future<void> _clear() async {
    if (backend == EdgeAgentBackend.androidNative) {
      _nativeSnapshot = null;
    } else if (backend != null) {
      await _platform.resetConversation(_id);
    }
  }

  /// Compact older messages. Native Android compacts through ML Kit settings.
  Future<void> compactHistory() => _exclusive(() async {
    if (backend == EdgeAgentBackend.androidNative) {
      throw UnsupportedError('Use automatic compaction on native Android.');
    }
    await _platform.compactHistory(_id);
  });

  /// Keep snapshots private. Restore with the same tools and instructions.
  Future<Uint8List> saveConversation() => _exclusive(() async {
    final bytes = backend == EdgeAgentBackend.androidNative
        ? utf8.encode(
            _nativeSnapshot ?? (throw StateError('No conversation yet.')),
          )
        : await _platform.saveConversation(_id);
    return utf8.encode(
      jsonEncode({
        'version': 1,
        'backend': backend!.name,
        'platform': defaultTargetPlatform.name,
        'data': base64Encode(bytes),
        'checksum': sha256.convert(bytes).toString(),
      }),
    );
  });

  Future<void> restoreConversation(Uint8List snapshot) => _exclusive(() async {
    final saved = jsonDecode(utf8.decode(snapshot));
    if (saved is! Map ||
        saved['version'] != 1 ||
        saved['backend'] != backend!.name ||
        saved['platform'] != defaultTargetPlatform.name ||
        saved['data'] is! String) {
      throw const FormatException('Incompatible conversation snapshot.');
    }
    final bytes = base64Decode(saved['data'] as String);
    if (bytes.isEmpty ||
        saved['checksum'] != sha256.convert(bytes).toString()) {
      throw const FormatException('Damaged conversation snapshot.');
    }
    if (backend == EdgeAgentBackend.androidNative) {
      _nativeSnapshot = utf8.decode(bytes);
    } else {
      await _platform.restoreConversation(_id, bytes);
    }
  });

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final pending = _pending;
    try {
      await stop();
    } finally {
      await pending?.future;
      await _clear();
    }
  }
}
