import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'edge_gen_ai_platform_interface.dart';
import 'edge_gen_ai_tool.dart';
import 'src/capabilities.dart';
import 'src/messages.g.dart';

enum EdgeAgentBackend { androidNative, androidManaged, appleNative }

/// One conversation. Dispose when finished to release platform history.
class EdgeAgent {
  EdgeAgent({
    this.instructions = '',
    List<EdgeTool> tools = const [],
    List<String> appFunctions = const [],
    this.maxTurns = 10,
    this.compactAfterTurns,
  }) : tools = List.unmodifiable(tools),
       appFunctions = List.unmodifiable(appFunctions) {
    if (tools.map((t) => t.name).toSet().length != tools.length) {
      throw ArgumentError('Tool names must be unique.');
    }
  }

  final String instructions;
  final List<EdgeTool> tools;
  final List<String> appFunctions;
  final int maxTurns;
  final int? compactAfterTurns;
  static int _next = 0;
  final _id = 'agent-${_next++}';
  final _platform = EdgePlatform.instance;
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
        if (appFunctions.isNotEmpty || compactAfterTurns != null) {
          throw UnsupportedError(
            'AppFunctions and scheduled compaction require native Android Agent support.',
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

  Future<String> run(String prompt) => _exclusive(() async {
    final native = backend == EdgeAgentBackend.androidNative;
    final functions = {...appFunctions, for (final tool in tools) tool.name};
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
        final reply = await _android.runAgent(
          _id,
          prompt,
          instructions,
          functions.toList(),
          maxTurns,
          compactAfterTurns,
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
      }
      _checkStopped();
      return text;
    } catch (_) {
      _checkStopped();
      rethrow;
    } finally {
      _generating = false;
    }
  });

  Future<void> stop() async {
    if (_pending == null || _stopped) return;
    _stopped = true;
    if (!_generating) return;
    if (backend == EdgeAgentBackend.androidNative) {
      await _android.stopAgent(_id);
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
    if (bytes.isEmpty) throw const FormatException('Empty conversation.');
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
