<p align="center">
  <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/edge_gen_ai_banner.png" alt="Flutter connected to Android with ML Kit, and iOS and macOS with Foundation Models" width="900" />
</p>

# edge_gen_ai

A Flutter plugin for **on-device** generative AI. It uses Apple's Foundation
Models (iOS/macOS) and Google's Gemini Nano via ML Kit GenAI (Android).

Inference runs on the device. Model downloads may need a network connection.
Your own tool callbacks and Android AppFunctions control what data they access or share.

## Requirements

- Android API 26+ with a compatible AICore device. Use Kotlin 2.3 or later. The plugin
  uses ML Kit Prompt 1.0.0. Availability of native tools, thinking, agents, embeddings,
  decisions and speech varies with the model, device and locale.
- iOS or macOS 26+ with Apple Intelligence. Image input and description require
  27+ and an SDK that includes image attachments.
- The example's optional Jetpack AppFunctions service uses compile SDK 37,
  Android Gradle Plugin 9.1.1 and Gradle 9.3.1. Apps using only Dart tools
  don't need to register a service.

## Features and example display list

Use one import, `package:edge_gen_ai/edge_gen_ai.dart`. Show each feature only after
checking its availability. A supported platform does not guarantee device support.

| Show in the example | Android | iOS and macOS | Display when |
| --- | --- | --- | --- |
| Chat, streamed replies, Stop and New conversation | Yes | Yes | Prompt is ready |
| Context size in tokens | Yes | Yes | The model reports its limit |
| System instructions | Yes | Yes | Supported and before the first message |
| Memory, Save, Restore and Compact | Yes | Yes | Memory is enabled for conversation actions |
| Attach image and Describe image | Device dependent | 27+ | Image support is available |
| Function calling and Expense Tracker | Native or fallback | Native | Prompt is ready |
| Summarize, Proofread and Rewrite | Yes | Yes | Check each task separately |
| Thinking switch | Yes | Hidden | Thinking mode is available |
| Agent, Stop, Save, Restore and Reset | Yes | Hidden | Agent is available |
| AppFunctions selection inside Agent | Yes | Hidden | The host app has discoverable functions |
| Embeddings, cosine similarity and token count | Yes | Hidden | Embedding model is available |
| Decisions, confidence and probabilities | Yes | Hidden | Decisions API is available |
| Transcribe with word timestamps | Yes | Hidden | Recognition supports the selected locale |
| Read aloud with live word highlighting and Stop | Yes | Hidden | A voice is available |
| Translate speech to text | Yes | Hidden | The language pair is supported |
| Download model | Yes | Hidden | Model is downloadable |
| Recheck features | Yes | Yes | Always |

The example hides unavailable tabs. It shows setup information for models that
aren't ready. Apple manages downloads. Android-only inference calls on Apple
throw `UnsupportedError` before making a native call. A model awaiting download
can return `downloadable` and needs setup before inference.

Android prefers [native function calling](https://developers.google.com/ml-kit/genai/prompt/android/function-calling)
on supported Gemini Nano 4 devices, then structured output, then validated text.
A prompt accepts at most one selected tool on Android. The plugin checks the name
and arguments before calling Dart and never retries an executed action through a fallback.

## Demo

| Class                     | Details                                                                            | Screenshot                                                                                                                                     |
| ------------------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| `EdgeGenAIPrompt`         | Free-form prompt, streamed response, optional image input and conversation memory. | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/generateContent.png" alt="generateContent" width="160" height="357" /> |
| `EdgeGenAISummarizer`     | Summarizes text as bullet points.                                                  | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/summarize.png" alt="summarize" width="160" height="357" />             |
| `EdgeGenAIProofreader`    | Fixes grammar, spelling, and punctuation.                                          | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/proofread.png" alt="proofread" width="160" height="357" />             |
| `EdgeGenAIRewriter`       | Rewrites text in a chosen `EdgeGenAIRewriteStyle`.                                 | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/rewrite.png" alt="rewrite" width="160" height="357" />                 |
| `EdgeGenAIImageDescriber` | Describes an image.                                                                | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/describeImage.png" alt="describeImage" width="160" height="357" />     |
| `EdgeGenAITool`           | Runs a Dart callback when the model requests one of your tools.                    | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/function_call.png" alt="Function calling" width="160" height="357" />  |

## Usage

### Availability and downloads

```dart
final availability = await prompt.checkAvailability();

if (availability == EdgeGenAIAvailability.downloadable) {
  await for (final progress in prompt.downloadModel()) {
    print(progress.status);
  }
}
```

### Prompting

```dart
import 'package:edge_gen_ai/edge_gen_ai.dart';

final prompt = EdgeGenAIPrompt();

await for (final chunk in prompt.generateContent(
  'Write a 3 sentence story about a magical dog.',
)) {
  print(chunk);
}

await for (final chunk in prompt.generateContent(
  'What is in this picture?',
  image: imageBytes,
)) {
  print(chunk);
}
```

### Memory

```dart
final chat = EdgeGenAIPrompt(useMemory: true);
await for (final chunk in chat.generateContent('My name is Alex.')) {}
await for (final chunk in chat.generateContent('What is my name?')) {
  print(chunk); // remembers "Alex"
}
await chat.resetConversation(); // start fresh
```

### Context, instructions and snapshots

```dart
final canInstruct = await EdgeGenAIFeature.systemInstructions.checkAvailability();
final chat = EdgeGenAIPrompt(
  useMemory: true,
  systemInstructions: canInstruct == EdgeGenAIAvailability.available
      ? 'Answer in two sentences.' : null,
);
final limit = await chat.getContextSize();
final thinking = await EdgeGenAIFeature.thinkingMode.checkAvailability();
await chat.generateContent('Help me plan a picnic.',
  options: EdgeGenAIGenerationOptions(
    thinkingMode: thinking == EdgeGenAIAvailability.available,
  ),
).drain<void>();
final snapshot = await chat.saveConversation();
await chat.resetConversation();
await chat.restoreConversation(snapshot);
await chat.compactHistory();
```

The context limit includes inputs and outputs. Apple reports the model's
[current context size](https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models).
Android summarizes older turns to fit. Apple checks the text budget on 26.4+
with a compatible SDK. Manual compaction is available on both platforms.
Compaction replaces older turns with a text summary and can lose detail.

Snapshots contain private conversation data. Store them securely in your app and
restore only trusted snapshots on the same platform with the same tools and
instructions. Prompt snapshots are bytes. Agent snapshots are strings. The example
keeps one snapshot in memory for each demo. It does not write chats to disk.

### Android features

```dart
const embedder = EdgeGenAIEmbedder();
if (await embedder.checkAvailability() == EdgeGenAIAvailability.available) {
  final count = await embedder.countTokens('coffee');
  final vector = await embedder.embed('coffee'); // Optional dimensions argument.
  final score = EdgeGenAIEmbedder.similarity(vector, await embedder.embed('latte'));
  print('$count tokens, similarity $score');
}

const decisions = EdgeGenAIDecision();
if (await decisions.checkAvailability() == EdgeGenAIAvailability.available) {
  final result = await decisions.classify('Train delayed', 'Topic?', ['Travel', 'Food']);
  print('${result.label} with confidence ${result.confidence}');
}
```

- Compare embeddings from the same model and dimension. The app stores and
  ranks its own documents. Use `ask` for boolean decisions and `score` for
  ordered levels. Probabilities follow the supplied labels.
- Use `EdgeGenAIAgent(instructions: 'Help plan my day.').run(message)` for
  multi-step sessions. Set `maxTurns` and `compactAfterTurns` to control limits.
  Use `saveConversation()`, `restoreConversation(snapshot)`, `resetConversation()`
  and `stop()` on the same agent instance.
- [Register AppFunctions](https://developers.google.com/ml-kit/genai/agent/android/define-tools)
  in the Android host. Check `EdgeGenAIAppFunctions().checkAvailability()`,
  discover names with `discover()` and explicitly pass allowed names to
  `EdgeGenAIAgent(appFunctions: names, instructions: ...)`. The default list is empty.
  Allow only actions safe to run automatically. The example exposes read-only date and simulated weather functions.
- `EdgeGenAISpeechRecognizer(locale: 'en-US').transcribe(pcm)` returns text and
  word start times in milliseconds. `EdgeGenAISpeechTranslator(source: 'en-US',
  target: 'es-ES').translate(pcm)` returns translated text. Both accept raw
  16 kHz mono, little-endian 16-bit PCM bytes. No microphone permission is required.
- `EdgeGenAITextToSpeech(locale: 'en-US').speak(text, onWord: (start, end) {})`
  reports UTF-16 offsets with an exclusive end. Use `stop()` to stop playback.
- Call each client's `checkAvailability()` with the desired locale. If the status
  is `downloadable`, await its `downloadModel()` and check again. The example uses
  US English input and Spanish (Spain) translation.

### Stopping a response

```dart
await prompt.stop();
```

### Tool calling

```dart
final calculator = EdgeGenAITool(
  name: 'multiply_numbers',
  description: 'Multiplies two numbers.',
  parameters: [
    EdgeGenAIToolParameter(
      name: 'left',
      description: 'The first number.',
      type: EdgeGenAIToolParameterType.number,
    ),
    EdgeGenAIToolParameter(
      name: 'right',
      description: 'The second number.',
      type: EdgeGenAIToolParameterType.number,
    ),
  ],
  onCall: (arguments) async =>
      '${arguments['left'] * arguments['right']}',
);

final assistant = EdgeGenAIPrompt(tools: [calculator]);
await for (final response in assistant.generateContent(
  'Use the calculator to multiply 17 by 24.',
)) {
  print(response);
}
```

Use the task-specific features (each has its own `checkAvailability()` /
`downloadModel()`, exactly like `EdgeGenAIPrompt`):

```dart
final summary = await EdgeGenAISummarizer().summarize(longArticle);

final corrected = await EdgeGenAIProofreader().proofread('the quick brown fox jumsp');

final formal = await EdgeGenAIRewriter().rewrite(
  'hey, meeting is off',
  style: EdgeGenAIRewriteStyle.professional,
);

final description = await EdgeGenAIImageDescriber().describeImage(imageBytes);
```

See the [example app](example/lib/main.dart) for a chat UI and a text-tools
demo built on top of this API.

### Run on macOS

```sh
cd example
flutter run -d macos
```
