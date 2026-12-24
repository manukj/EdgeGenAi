import 'dart:convert';
import 'dart:io';

import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'weather_tool.edge.dart';

const deviceDemos = {
  EdgeFeature.embeddings: (title: 'Embeddings', icon: Icons.search),
  EdgeFeature.decisions: (title: 'Decisions', icon: Icons.rule),
  EdgeFeature.speechRecognition: (
    title: 'Transcribe',
    icon: Icons.subtitles_outlined,
  ),
  EdgeFeature.textToSpeech: (
    title: 'Read aloud',
    icon: Icons.volume_up_outlined,
  ),
  EdgeFeature.speechTranslation: (
    title: 'Translate speech',
    icon: Icons.translate,
  ),
};

class ModelSetup extends StatefulWidget {
  const ModelSetup({
    super.key,
    required this.feature,
    required this.status,
    required this.onRefresh,
  });
  final EdgeFeature feature;
  final EdgeAvailability status;
  final Future<void> Function() onRefresh;
  @override
  State<ModelSetup> createState() => _ModelSetupState();
}

class _ModelSetupState extends State<ModelSetup> {
  bool busy = false;
  int? bytes;
  String? error;

  Future<void> download() async {
    setState(() {
      busy = true;
      bytes = null;
      error = null;
    });
    try {
      await for (final event in widget.feature.downloadModel()) {
        if (!mounted) return;
        if (event.status == EdgeDownloadStatus.completed) break;
        if (event.bytesDownloaded != null) {
          setState(() => bytes = event.bytesDownloaded);
        }
      }
      if (mounted) await widget.onRefresh();
    } catch (e) {
      if (kDebugMode)
        debugPrint('[EdgeAI] ${widget.feature.name} setup failed: $e');
      if (mounted) {
        setState(() {
          error = widget.feature == EdgeFeature.textToSpeech
              ? 'Could not download the English (US) voice. Check your connection and update Speech Recognition & Synthesis by Google, then retry.'
              : 'Model setup failed. Check your connection and retry.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canDownload =
        widget.status == EdgeAvailability.downloadable &&
        defaultTargetPlatform == TargetPlatform.android;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canDownload)
              FilledButton.icon(
                onPressed: busy ? null : download,
                icon: const Icon(Icons.cloud_download_outlined),
                label: Text(
                  busy
                      ? 'Downloading…'
                      : error == null
                      ? 'Download model'
                      : 'Retry download',
                ),
              )
            else
              const Text(
                'Model not ready. Check your device settings and refresh.',
              ),
            if (busy && bytes != null) Text('$bytes bytes downloaded'),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }
}

class DeviceDemo extends StatefulWidget {
  const DeviceDemo({
    super.key,
    required this.feature,
    required this.canUseFunctions,
    this.nativeCalling = false,
  });
  final EdgeFeature feature;
  final bool canUseFunctions;
  final bool nativeCalling;
  @override
  State<DeviceDemo> createState() => _DeviceDemoState();
}

class _DeviceDemoState extends State<DeviceDemo>
    with AutomaticKeepAliveClientMixin {
  final input = TextEditingController(
    text: 'My train has been delayed. Can we meet tomorrow?',
  );
  final compare = TextEditingController(text: 'Please reschedule our meeting.');
  final speaker = EdgeTextToSpeech();
  final selected = <String>{};
  List<String> functions = [];
  final conversation = <String>[];
  bool enableTools = true;

  bool get nativeAndroid =>
      defaultTargetPlatform == TargetPlatform.android && widget.nativeCalling;

  String get backendLabel {
    final active = agent?.backend;
    if (active != null) return active.name;
    if (defaultTargetPlatform != TargetPlatform.android) return 'appleNative';
    return nativeAndroid ? 'androidNative' : 'androidManaged';
  }

  void discardSession() {
    agent?.dispose();
    agent = null;
    conversation.clear();
    result = '';
  }

  EdgeAgent? agent;

  @override
  void initState() {
    super.initState();
    if (widget.feature == EdgeFeature.agent) {
      input.text = 'What is the weather in London?';
    }
  }

  Future<String> ask() async {
    final prompt = input.text.trim();
    if (prompt.isEmpty) return 'Enter a message.';
    final active = currentAgent;
    await for (final event in active.runStream(prompt)) {
      if (!mounted) return '';
      switch (event) {
        case EdgeAgentText(:final text):
          setState(() => result = text);
        case EdgeAgentCompleted(:final text):
          conversation.add('You: $prompt\nAgent: $text');
          input.clear();
          return '';
        case EdgeAgentCancelled():
          return 'Stopped.';
        case EdgeAgentFailure(:final error):
          return error.toString();
      }
    }
    return '';
  }

  Future<File> get _snapshot async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/edge-agent-demo.json');
  }

  Future<String> save() async {
    final data = await currentAgent.saveConversation();
    final file = await _snapshot;
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'functions': selected.toList(),
        'tools': enableTools,
        'messages': conversation,
        'snapshot': base64Encode(data),
      }),
      flush: true,
    );
    await temp.rename(file.path);
    return 'Saved on this device. Restore replaces the current conversation.';
  }

  Future<String> restore() async {
    final file = await _snapshot;
    if (!await file.exists()) return 'No saved conversation.';
    final data = jsonDecode(await file.readAsString()) as Map;
    final functions = (data['functions'] as List).cast<String>().toSet();
    if (data['tools'] != enableTools) {
      return 'Use the same weather and date tool setting before restoring.';
    }
    if (!setEquals(functions, selected)) {
      return 'Select the same AppFunctions before restoring: ${functions.join(", ")}';
    }
    final messages = List<String>.from(data['messages'] as List);
    if (!mounted) return '';
    await currentAgent.restoreConversation(
      base64Decode(data['snapshot'] as String),
    );
    conversation
      ..clear()
      ..addAll(messages);
    return 'Agent session restored.';
  }

  Future<String> forget() async {
    final file = await _snapshot;
    if (await file.exists()) await file.delete();
    return 'Saved copy removed.';
  }

  String result = '';
  bool busy = false;
  (int, int)? range;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    agent?.dispose();
    speaker.stop();
    input.dispose();
    compare.dispose();
    super.dispose();
  }

  Future<void> run(Future<String> Function() action) async {
    setState(() {
      busy = true;
      result = '';
    });
    try {
      final response = await action();
      if (mounted) setState(() => result = response);
    } catch (e) {
      if (mounted) setState(() => result = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          range = null;
        });
      }
    }
  }

  Future<String> embed() async {
    const model = EdgeEmbedder();
    final text = input.text;
    final other = compare.text;
    final a = await model.embed(text);
    final b = await model.embed(other);
    final tokens = await model.countTokens(text);
    final score = EdgeEmbedder.similarity(a, b);
    return 'Similarity ${score.toStringAsFixed(3)}\n'
        '$tokens tokens · ${a.length} dimensions\n${a.take(6).join(', ')}…';
  }

  Future<String> audio(bool translate) async {
    final file = await openFile();
    if (file == null) return '';
    if (!RegExp(r'\.(pcm|raw)$', caseSensitive: false).hasMatch(file.name)) {
      throw ArgumentError('Choose a .pcm or .raw audio file.');
    }
    final data = await file.readAsBytes();
    if (translate) {
      return const EdgeSpeechTranslator(
        source: 'en-US',
        target: 'es-ES',
      ).translate(data);
    }
    final transcript = await const EdgeSpeechRecognizer().transcribe(data);
    return [
      transcript.text,
      for (final word in transcript.words)
        '${word.timestampMs} ms  ${word.text}',
    ].join('\n');
  }

  Future<String> speak() async {
    await speaker.speak(
      input.text,
      onWord: (a, b) {
        if (mounted && a >= 0 && a <= b && b <= input.text.length) {
          setState(() => range = (a, b));
        }
      },
    );
    return 'Playback finished';
  }

  Future<String> decide(String type) async {
    const model = EdgeDecision();
    final decision = await switch (type) {
      'Urgent?' => model.ask(input.text, 'Does this need immediate attention?'),
      'Classify' => model.classify(input.text, 'What is the main topic?', [
        'Travel',
        'Work',
        'Personal',
      ]),
      _ => model.score(input.text, 'How positive is the tone?', [
        'Negative',
        'Neutral',
        'Positive',
      ]),
    };
    return '${decision.label ?? decision.score ?? decision.value}\n'
        'Confidence ${(decision.confidence * 100).toStringAsFixed(1)}%\n'
        'Probabilities ${decision.probabilities.map((p) => p.toStringAsFixed(2)).join(', ')}';
  }

  EdgeAgent get currentAgent => agent ??= EdgeAgent(
    instructions:
        'Use the available tools for weather and dates. Answer briefly.',
    android: AndroidAgentOptions(appFunctions: selected.toList()),
    tools: nativeAndroid
        ? edgeTools.where((tool) => selected.contains(tool.name)).toList()
        : enableTools
        ? edgeTools
        : const [],
  );

  Widget button(String label, Future<String> Function() action) => FilledButton(
    onPressed: busy ? null : () => run(action),
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final feature = widget.feature;
    final translate = feature == EdgeFeature.speechTranslation;
    final useFile = translate || feature == EdgeFeature.speechRecognition;
    final text = input.text;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (feature == EdgeFeature.agent) ...[
          Text('Backend: $backendLabel'),
          if (!nativeAndroid)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Weather and date tools'),
              subtitle: conversation.isEmpty
                  ? null
                  : const Text('Reset to change tools.'),
              value: enableTools,
              onChanged: busy || conversation.isNotEmpty
                  ? null
                  : (value) => setState(() {
                      discardSession();
                      enableTools = value;
                    }),
            ),
          for (final message in conversation)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SelectableText(message),
            ),
          const SizedBox(height: 12),
        ],
        if (useFile) ...[
          Text(
            translate
                ? 'English (US) to Spanish (Spain)'
                : 'English (US) with word timing',
          ),
          const Text(
            'Choose raw 16-bit little-endian mono PCM audio at 16 kHz.',
          ),
        ] else
          TextField(
            controller: input,
            enabled: !busy,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Text'),
          ),
        if (feature == EdgeFeature.embeddings) ...[
          const SizedBox(height: 12),
          TextField(
            controller: compare,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Compare with'),
          ),
        ],
        if (feature == EdgeFeature.agent && widget.canUseFunctions) ...[
          const SizedBox(height: 12),
          button('List AppFunctions', () async {
            functions = await const EdgeAppFunctions().discover();
            return 'Select only functions you allow the agent to run automatically.';
          }),
          for (final name in functions)
            CheckboxListTile(
              title: Text(name),
              value: selected.contains(name),
              onChanged: busy || conversation.isNotEmpty
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        selected.add(name);
                      } else {
                        selected.remove(name);
                      }
                      discardSession();
                    }),
            ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (useFile) button('Choose audio', () => audio(translate)),
            if (feature == EdgeFeature.embeddings) button('Compare', embed),
            if (feature == EdgeFeature.decisions)
              for (final type in ['Urgent?', 'Classify', 'Score'])
                button(type, () => decide(type)),
            if (feature == EdgeFeature.textToSpeech) ...[
              button('Read aloud', speak),
              if (busy)
                OutlinedButton(
                  onPressed: speaker.stop,
                  child: const Text('Stop'),
                ),
            ],
            if (feature == EdgeFeature.agent) ...[
              button('Run agent', ask),
              if (busy)
                OutlinedButton(
                  onPressed: () => agent?.stop(),
                  child: const Text('Stop'),
                ),
              if (agent?.backend != null) ...[
                if (currentAgent.backend != EdgeAgentBackend.androidNative)
                  button('Compact', () async {
                    await currentAgent.compactHistory();
                    return 'History compacted.';
                  }),
                if (conversation.isNotEmpty) button('Save', save),
                button('Reset', () async {
                  await currentAgent.resetConversation();
                  conversation.clear();
                  return 'Conversation reset.';
                }),
              ],
              button('Restore', restore),
              button('Delete saved copy', forget),
            ],
          ],
        ),
        const SizedBox(height: 20),
        if (busy) const LinearProgressIndicator(),
        if (range case (final start, final end))
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: text.substring(0, start)),
                TextSpan(
                  text: text.substring(start, end),
                  style: TextStyle(
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer,
                  ),
                ),
                TextSpan(text: text.substring(end)),
              ],
            ),
          ),
        if (result.isNotEmpty) SelectableText(result),
      ],
    );
  }
}
