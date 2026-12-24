import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const deviceDemos = {
  EdgeGenAIFeature.agent: (title: 'Agent', icon: Icons.smart_toy_outlined),
  EdgeGenAIFeature.embeddings: (title: 'Embeddings', icon: Icons.search),
  EdgeGenAIFeature.decisions: (title: 'Decisions', icon: Icons.rule),
  EdgeGenAIFeature.speechRecognition: (
    title: 'Transcribe',
    icon: Icons.subtitles_outlined,
  ),
  EdgeGenAIFeature.textToSpeech: (
    title: 'Read aloud',
    icon: Icons.volume_up_outlined,
  ),
  EdgeGenAIFeature.speechTranslation: (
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
  final EdgeGenAIFeature feature;
  final EdgeGenAIAvailability status;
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
      error = null;
    });
    try {
      await for (final event in widget.feature.downloadModel()) {
        if (!mounted) return;
        if (event.status == EdgeGenAIDownloadStatus.completed) break;
        if (event.bytesDownloaded != null) {
          setState(() => bytes = event.bytesDownloaded);
        }
      }
      if (mounted) await widget.onRefresh();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canDownload =
        widget.status == EdgeGenAIAvailability.downloadable &&
        defaultTargetPlatform == TargetPlatform.android;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canDownload)
            FilledButton.icon(
              onPressed: busy ? null : download,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(busy ? 'Downloading…' : 'Download model'),
            )
          else
            const Text(
              'Model not ready. Check your device settings and refresh.',
            ),
          if (busy && bytes != null) Text('$bytes bytes downloaded'),
          if (error != null) Text(error!),
        ],
      ),
    );
  }
}

class DeviceDemo extends StatefulWidget {
  const DeviceDemo({
    super.key,
    required this.feature,
    required this.canUseFunctions,
  });
  final EdgeGenAIFeature feature;
  final bool canUseFunctions;
  @override
  State<DeviceDemo> createState() => _DeviceDemoState();
}

class _DeviceDemoState extends State<DeviceDemo>
    with AutomaticKeepAliveClientMixin {
  final input = TextEditingController(
    text: 'My train has been delayed. Can we meet tomorrow?',
  );
  final compare = TextEditingController(text: 'Please reschedule our meeting.');
  final speaker = EdgeGenAITextToSpeech();
  final selected = <String>{};
  List<String> functions = [];
  EdgeGenAIAgent? agent;
  String? snapshot;
  String result = '';
  bool busy = false;
  (int, int)? range;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    agent?.stop();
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
    const model = EdgeGenAIEmbedder();
    final text = input.text;
    final other = compare.text;
    final a = await model.embed(text);
    final b = await model.embed(other);
    final tokens = await model.countTokens(text);
    final score = EdgeGenAIEmbedder.similarity(a, b);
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
      return const EdgeGenAISpeechTranslator(
        source: 'en-US',
        target: 'es-ES',
      ).translate(data);
    }
    final transcript = await const EdgeGenAISpeechRecognizer().transcribe(data);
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
    const model = EdgeGenAIDecision();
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

  EdgeGenAIAgent get currentAgent => agent ??= EdgeGenAIAgent(
    instructions: 'Help the user plan their day. Use only approved tools.',
    appFunctions: selected.toList(),
  );

  Widget button(String label, Future<String> Function() action) => FilledButton(
    onPressed: busy ? null : () => run(action),
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final feature = widget.feature;
    final translate = feature == EdgeGenAIFeature.speechTranslation;
    final useFile = translate || feature == EdgeGenAIFeature.speechRecognition;
    final text = input.text;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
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
        if (feature == EdgeGenAIFeature.embeddings) ...[
          const SizedBox(height: 12),
          TextField(
            controller: compare,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Compare with'),
          ),
        ],
        if (feature == EdgeGenAIFeature.agent && widget.canUseFunctions) ...[
          const SizedBox(height: 12),
          button('List AppFunctions', () async {
            functions = await const EdgeGenAIAppFunctions().discover();
            return 'Select only functions you allow the agent to run automatically.';
          }),
          for (final name in functions)
            CheckboxListTile(
              title: Text(name),
              value: selected.contains(name),
              onChanged: busy
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        selected.add(name);
                      } else {
                        selected.remove(name);
                      }
                      agent = null;
                      snapshot = null;
                    }),
            ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (useFile) button('Choose audio', () => audio(translate)),
            if (feature == EdgeGenAIFeature.embeddings)
              button('Compare', embed),
            if (feature == EdgeGenAIFeature.decisions)
              for (final type in ['Urgent?', 'Classify', 'Score'])
                button(type, () => decide(type)),
            if (feature == EdgeGenAIFeature.textToSpeech) ...[
              button('Read aloud', speak),
              if (busy)
                OutlinedButton(
                  onPressed: speaker.stop,
                  child: const Text('Stop'),
                ),
            ],
            if (feature == EdgeGenAIFeature.agent) ...[
              button('Run agent', () => currentAgent.run(input.text)),
              if (busy)
                OutlinedButton(
                  onPressed: agent?.stop,
                  child: const Text('Stop'),
                ),
              if (!busy && agent?.saveConversation() != null) ...[
                OutlinedButton(
                  onPressed: () =>
                      setState(() => snapshot = agent!.saveConversation()),
                  child: const Text('Save'),
                ),
                OutlinedButton(
                  onPressed: () => setState(() {
                    agent = null;
                    result = '';
                  }),
                  child: const Text('Reset'),
                ),
              ],
              if (!busy && snapshot != null)
                OutlinedButton(
                  onPressed: () => setState(() {
                    currentAgent.restoreConversation(snapshot!);
                    result = 'Agent session restored';
                  }),
                  child: const Text('Restore'),
                ),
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
