import 'package:edge_gen_ai/edge_gen_ai.dart';

/// These demo callbacks are dynamic and have no Android AppFunction services.
/// Use one-shot native tools where available, otherwise a fresh managed Agent.
class ToolRequest {
  ToolRequest({required this.tools});
  final List<EdgeTool> tools;
  EdgeAgent? _agent;
  EdgePrompt? _prompt;
  bool _stopped = false;

  Future<EdgeAvailability> checkAvailability() =>
      EdgeFeature.prompt.checkAvailability();
  Stream<EdgeDownloadProgress> downloadModel() =>
      EdgeFeature.prompt.downloadModel();

  Stream<String> generateContent(String input) async* {
    _stopped = false;
    final native = await EdgeFeature.nativeFunctionCalling.checkAvailability();
    if (_stopped) return;
    try {
      if (native == EdgeAvailability.available) {
        final prompt = _prompt = EdgePrompt(tools: tools);
        yield* prompt.generateContent(input);
      } else {
        final agent = _agent = EdgeAgent(tools: tools);
        yield await agent.run(input);
      }
    } finally {
      await _agent?.dispose();
      _agent = null;
      _prompt = null;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _agent?.stop();
    await _prompt?.stop();
  }
}
