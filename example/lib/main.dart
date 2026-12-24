import 'dart:async';

import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';

import 'function_calling_page.dart';
import 'examples_page.dart';
import 'device_features.dart';
import 'weather_tool.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  WeatherExecutor.register(WeatherExecutor(weatherTool()));
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  static ThemeData _theme(Brightness brightness, Color primaryColor) {
    final colorScheme = ThemeData(
      brightness: brightness,
    ).colorScheme.copyWith(primary: primaryColor, secondary: primaryColor);
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: colorScheme.surface,
        surfaceTintColor: colorScheme.surfaceTint,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  ThemeMode _themeMode = ThemeMode.light;
  Color _themeColor = Colors.blue;

  void _setTheme({required ThemeMode mode, required Color color}) {
    setState(() {
      _themeMode = mode;
      _themeColor = color;
    });
  }

  Map<EdgeFeature, EdgeAvailability>? _status;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_checking) return;
    setState(() => _checking = true);
    final entries = await Future.wait(
      EdgeFeature.values.map((feature) async {
        final trace =
            kDebugMode &&
            const {
              EdgeFeature.prompt,
              EdgeFeature.nativeFunctionCalling,
              EdgeFeature.agent,
              EdgeFeature.appFunctions,
            }.contains(feature);
        try {
          final status = await feature.checkAvailability();
          if (trace) debugPrint('[EGA-01] ${feature.name}: ${status.name}');
          return MapEntry(feature, status);
        } on Exception catch (error) {
          if (trace) debugPrint('[EGA-01] ${feature.name} failed: $error');
          return MapEntry(feature, EdgeAvailability.unavailable);
        }
      }),
    );
    if (!mounted) return;
    setState(() {
      _status = Map.fromEntries(entries);
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status ?? const <EdgeFeature, EdgeAvailability>{};
    final tabs = <Tab>[];
    final pages = <Widget>[];
    bool ready(EdgeFeature feature) =>
        status[feature] == EdgeAvailability.available;

    void add(EdgeFeature feature, String title, IconData icon, Widget page) {
      final state = status[feature];
      if (state == null || state == EdgeAvailability.unavailable) return;
      tabs.add(Tab(icon: Icon(icon), text: title));
      pages.add(
        KeyedSubtree(
          key: ValueKey(title),
          child: ready(feature)
              ? page
              : ModelSetup(
                  feature: feature,
                  status: state,
                  onRefresh: _refresh,
                ),
        ),
      );
    }

    add(
      EdgeFeature.prompt,
      'Prompt',
      Icons.chat_bubble_outline,
      PromptPage(
        canThink: ready(EdgeFeature.thinkingMode),
        canInstruct: ready(EdgeFeature.systemInstructions),
        canAttach: ready(EdgeFeature.imageDescription),
      ),
    );
    add(
      EdgeFeature.agent,
      'Agent',
      Icons.smart_toy_outlined,
      DeviceDemo(
        feature: EdgeFeature.agent,
        nativeCalling: ready(EdgeFeature.nativeFunctionCalling),
        canUseFunctions: ready(EdgeFeature.appFunctions),
      ),
    );
    if (ready(EdgeFeature.prompt)) {
      add(
        EdgeFeature.prompt,
        'Function calling',
        Icons.call_outlined,
        FunctionCallingPage(onThemeChanged: _setTheme),
      );
    }
    add(
      EdgeFeature.summarization,
      'Summarize',
      Icons.summarize_outlined,
      const SummarizePage(),
    );
    add(
      EdgeFeature.proofreading,
      'Proofread',
      Icons.spellcheck,
      const ProofreadPage(),
    );
    add(
      EdgeFeature.rewriting,
      'Rewrite',
      Icons.auto_fix_high,
      const RewritePage(),
    );
    add(
      EdgeFeature.imageDescription,
      'Describe image',
      Icons.image_outlined,
      const ImageDescriptionPage(),
    );
    for (final item in deviceDemos.entries) {
      add(
        item.key,
        item.value.title,
        item.value.icon,
        DeviceDemo(
          feature: item.key,
          canUseFunctions: ready(EdgeFeature.appFunctions),
        ),
      );
    }
    if (ready(EdgeFeature.prompt)) {
      add(
        EdgeFeature.prompt,
        'Example',
        Icons.widgets_outlined,
        const ExamplesPage(),
      );
    }
    return MaterialApp(
      title: 'EdgeGenAi',
      themeMode: _themeMode,
      theme: MyApp._theme(Brightness.light, _themeColor),
      darkTheme: MyApp._theme(Brightness.dark, _themeColor),
      home: DefaultTabController(
        length: tabs.length,
        child: Scaffold(
          appBar: AppBar(
            title: const Text(
              'EdgeGenAi',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            actions: [
              IconButton(
                onPressed: _checking ? null : _refresh,
                tooltip: 'Recheck features',
                icon: const Icon(Icons.refresh),
              ),
            ],
            bottom: tabs.isEmpty
                ? null
                : TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: tabs,
                  ),
          ),
          body: tabs.isEmpty
              ? Center(
                  child: _checking
                      ? const CircularProgressIndicator()
                      : const Text('No on-device features available.'),
                )
              : TabBarView(children: pages),
        ),
      ),
    );
  }
}

/// A card that displays a one-shot tool's result, used by the summarize,
/// proofread, rewrite, and image description tabs.
class _ResultCard extends StatelessWidget {
  const _ResultCard(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 16,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  'Result',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            MarkdownBody(data: text),
          ],
        ),
      ),
    );
  }
}

/// A single message in the conversation transcript shown in the example UI.
class _ChatMessage {
  _ChatMessage({required this.isUser, required this.text, this.image});

  final bool isUser;
  String text;
  final Uint8List? image;
}

/// One independent request per send.
class PromptPage extends StatefulWidget {
  const PromptPage({
    super.key,
    this.canThink = false,
    this.canInstruct = false,
    this.canAttach = false,
  });
  final bool canThink;
  final bool canInstruct;
  final bool canAttach;

  @override
  State<PromptPage> createState() => _PromptPageState();
}

class _PromptPageState extends State<PromptPage>
    with AutomaticKeepAliveClientMixin {
  final List<_ChatMessage> _messages = [];
  bool _isGenerating = false;
  bool _thinking = false;
  int? _contextSize;
  String? _instructions;
  var _prompt = EdgePrompt();
  final _promptController = TextEditingController();
  Uint8List? _pendingImage;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadContextSize();
  }

  @override
  void dispose() {
    if (_isGenerating) _prompt.stop();
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _loadContextSize() async {
    try {
      final size = await _prompt.getContextSize();
      if (mounted) setState(() => _contextSize = size);
    } on UnsupportedError {
      return;
    } on Exception {
      // Chat still works if the model cannot report a token limit.
    }
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    setState(() => _pendingImage = bytes);
  }

  void _generateContent() {
    final prompt = _promptController.text;
    if (prompt.trim().isEmpty) return;
    final image = _pendingImage;
    FocusManager.instance.primaryFocus?.unfocus();

    final modelMessage = _ChatMessage(isUser: false, text: '');
    setState(() {
      _isGenerating = true;
      _messages.clear();
      _messages.add(_ChatMessage(isUser: true, text: prompt, image: image));
      _messages.add(modelMessage);
      _pendingImage = null;
    });
    _promptController.clear();

    _prompt
        .generateContent(
          prompt,
          image: image,
          options: _thinking && widget.canThink
              ? EdgeGenerationOptions(thinkingMode: true)
              : null,
        )
        .listen(
          (chunk) {
            if (!mounted) return;
            setState(() => modelMessage.text = chunk);
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _isGenerating = false;
              modelMessage.text = 'Failed to generate content: $error';
            });
          },
          onDone: () {
            if (!mounted) return;
            setState(() => _isGenerating = false);
          },
        );
  }

  Future<void> _stopGeneration() async {
    await _prompt.stop();
    if (!mounted) return;
    setState(() => _isGenerating = false);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colorScheme = Theme.of(context).colorScheme;
    final busy = _isGenerating;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (_contextSize != null) Text('$_contextSize tokens'),
              if (widget.canThink)
                FilterChip(
                  label: const Text('Thinking'),
                  selected: _thinking,
                  onSelected: busy
                      ? null
                      : (value) => setState(() => _thinking = value),
                ),
              IconButton(
                onPressed: busy || _messages.isEmpty
                    ? null
                    : () => setState(_messages.clear),
                icon: const Icon(Icons.add_comment_outlined),
                tooltip: 'Clear prompt',
              ),
            ],
          ),
        ),
        if (widget.canInstruct && _messages.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextFormField(
              initialValue: _instructions,
              enabled: !busy,
              decoration: const InputDecoration(
                labelText: 'System instructions (optional)',
              ),
              onChanged: (value) {
                _instructions = value.trim().isEmpty ? null : value.trim();
                _prompt = EdgePrompt(systemInstructions: _instructions);
              },
            ),
          ),
        Expanded(
          child: _messages.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline,
                        size: 40,
                        color: colorScheme.outline,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Each prompt starts fresh. Use Agent for follow-ups.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colorScheme.outline,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final message = _messages[index];
                    return Align(
                      alignment: message.isUser
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.78,
                        ),
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: message.isUser
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(18),
                              topRight: const Radius.circular(18),
                              bottomLeft: Radius.circular(
                                message.isUser ? 18 : 4,
                              ),
                              bottomRight: Radius.circular(
                                message.isUser ? 4 : 18,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (message.image != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.memory(
                                      message.image!,
                                      height: 150,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              MarkdownBody(data: message.text),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_pendingImage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            _pendingImage!,
                            height: 80,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: CircleAvatar(
                            radius: 12,
                            backgroundColor: Colors.black54,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              iconSize: 16,
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white,
                              ),
                              onPressed: () =>
                                  setState(() => _pendingImage = null),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    if (widget.canAttach)
                      IconButton(
                        onPressed: busy ? null : _pickImage,
                        icon: const Icon(Icons.image_outlined),
                        tooltip: 'Attach image',
                      ),
                    Expanded(
                      child: TextField(
                        controller: _promptController,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Message',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _isGenerating
                          ? _stopGeneration
                          : _generateContent,
                      icon: _isGenerating
                          ? const Icon(Icons.stop)
                          : const Icon(Icons.send),
                      tooltip: _isGenerating ? 'Stop generation' : 'Send',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A one-shot text tool demo page: enter text, run [action], show the
/// result. Shared by the summarize and proofread tabs, which only differ
/// in their initial text, button label, and action.
class _TextToolPage extends StatefulWidget {
  const _TextToolPage({
    required this.initialText,
    required this.buttonLabel,
    required this.icon,
    required this.action,
  });

  final String initialText;
  final String buttonLabel;
  final IconData icon;
  final Future<String> Function(String text) action;

  @override
  State<_TextToolPage> createState() => _TextToolPageState();
}

class _TextToolPageState extends State<_TextToolPage>
    with AutomaticKeepAliveClientMixin {
  late final _controller = TextEditingController(text: widget.initialText);
  String? _result;
  bool _isRunning = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    setState(() {
      _isRunning = true;
      _result = null;
    });
    String result;
    try {
      result = await widget.action(text);
    } catch (error) {
      result = 'Failed: $error';
    }
    if (!mounted) return;
    setState(() {
      _isRunning = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'Text',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _isRunning ? null : _run,
            icon: _isRunning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(widget.icon),
            label: Text(widget.buttonLabel),
          ),
          const SizedBox(height: 16),
          if (_result != null) _ResultCard(_result!),
        ],
      ),
    );
  }
}

/// Demo of [EdgeSummarizer].
class SummarizePage extends StatelessWidget {
  const SummarizePage({super.key});

  @override
  Widget build(BuildContext context) {
    return _TextToolPage(
      // Android's summarizer requires at least 400 characters of input for
      // its default ARTICLE input type, so this needs to be a real
      // paragraph rather than a couple of short sentences.
      initialText:
          'The quick brown fox jumps over the lazy dog. It was a sunny day '
          'and everyone in the neighborhood was outside enjoying the '
          'weather, playing games, and having picnics in the park. Children '
          'rode their bicycles up and down the street while their parents '
          'set up folding chairs and coolers on the front lawns. Someone '
          'brought a portable speaker and played music that could be heard '
          'from several houses away. By the time the sun began to set, '
          'everyone agreed it had been one of the best days of the summer '
          'so far, and several neighbors started planning another '
          'get-together for the following weekend.',
      buttonLabel: 'Summarize',
      icon: Icons.summarize_outlined,
      action: EdgeSummarizer().summarize,
    );
  }
}

/// Demo of [EdgeProofreader].
class ProofreadPage extends StatelessWidget {
  const ProofreadPage({super.key});

  @override
  Widget build(BuildContext context) {
    return _TextToolPage(
      initialText:
          'the quick brown fox jumsp over the lazy dog it was a sunny day '
          'and everyone was outside enjoying the wether',
      buttonLabel: 'Proofread',
      icon: Icons.spellcheck,
      action: EdgeProofreader().proofread,
    );
  }
}

/// Demo of [EdgeRewriter], which additionally needs a style picker.
class RewritePage extends StatefulWidget {
  const RewritePage({super.key});

  @override
  State<RewritePage> createState() => _RewritePageState();
}

class _RewritePageState extends State<RewritePage>
    with AutomaticKeepAliveClientMixin {
  final _rewriter = EdgeRewriter();
  final _controller = TextEditingController(
    text:
        'Hey, can you send me the report when you get a chance? Thanks a '
        'lot!',
  );
  EdgeRewriteStyle _style = EdgeRewriteStyle.professional;
  String? _result;
  bool _isRunning = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    setState(() {
      _isRunning = true;
      _result = null;
    });
    String result;
    try {
      result = await _rewriter.rewrite(text, style: _style);
    } catch (error) {
      result = 'Failed: $error';
    }
    if (!mounted) return;
    setState(() {
      _isRunning = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'Text',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: _isRunning ? null : _run,
                icon: _isRunning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_fix_high),
                label: const Text('Rewrite'),
              ),
              DropdownButton<EdgeRewriteStyle>(
                value: _style,
                items: [
                  for (final style in EdgeRewriteStyle.values)
                    DropdownMenuItem(value: style, child: Text(style.name)),
                ],
                onChanged: (style) {
                  if (style != null) setState(() => _style = style);
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_result != null) _ResultCard(_result!),
        ],
      ),
    );
  }
}

/// Demo of [EdgeImageDescriber]: pick a photo, then describe it.
class ImageDescriptionPage extends StatefulWidget {
  const ImageDescriptionPage({super.key});

  @override
  State<ImageDescriptionPage> createState() => _ImageDescriptionPageState();
}

class _ImageDescriptionPageState extends State<ImageDescriptionPage>
    with AutomaticKeepAliveClientMixin {
  final _describer = EdgeImageDescriber();
  Uint8List? _imageBytes;
  String? _result;
  bool _isRunning = false;

  @override
  bool get wantKeepAlive => true;

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    setState(() {
      _imageBytes = bytes;
      _result = null;
    });
  }

  Future<void> _describe() async {
    final bytes = _imageBytes;
    if (bytes == null) return;
    setState(() {
      _isRunning = true;
      _result = null;
    });
    String result;
    try {
      result = await _describer.describeImage(bytes);
    } catch (error) {
      result = 'Failed: $error';
    }
    if (!mounted) return;
    setState(() {
      _isRunning = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final imageBytes = _imageBytes;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (imageBytes != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(imageBytes, height: 200, fit: BoxFit.cover),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _pickImage,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Pick image'),
              ),
              FilledButton.icon(
                onPressed: (imageBytes == null || _isRunning)
                    ? null
                    : _describe,
                icon: _isRunning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.image_search),
                label: const Text('Describe'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_result != null) _ResultCard(_result!),
        ],
      ),
    );
  }
}
