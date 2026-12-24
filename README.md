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
  Android Gradle Plugin 9.1.1 and Gradle 9.3.1. Only native Android Agent tools need a service.

## Choose Prompt or Agent

| Task | `EdgePrompt` | `EdgeAgent` |
| --- | --- | --- |
| Send input | `generateContent()` streams cumulative text | `run()` returns the answer, `runStream()` emits typed events |
| Set instructions | `systemInstructions` where supported | `instructions` for the conversation |
| Use tools | Native one-shot calls | Native or managed calls, depending on the backend |
| Stop generation | `stop()` | `stop()` |
| Start fresh | Every call starts fresh, even on the same instance | `resetConversation()` |
| Resume after restart | No history | Save and restore snapshot bytes in your app |

## Migrate to 1.0.0

Keep `import 'package:edge_gen_ai/edge_gen_ai.dart';`. Rename public
`EdgeGenAI*` types to `Edge*` throughout the app. Rebuild the native host after
upgrading because the generated platform channels changed.

| Earlier API | 1.0.0 |
| --- | --- |
| `EdgeGenAIPrompt()` | `EdgePrompt()` for independent requests |
| `EdgeGenAIPrompt(useMemory: true)` | One `EdgeAgent()` per conversation |
| `prompt.generateContent(text)` in chat | `agent.run(text)` or `agent.runStream(text)` |
| Prompt history, snapshots and reset | `agent.compactHistory()`, `saveConversation()`, `restoreConversation(bytes)`, `resetConversation()` |
| `EdgeGenAITool` with JSON fallback | `EdgeTool` registered on Agent |
| Direct Android Agent constructor options | `android: AndroidAgentOptions(...)` |
| `EdgeGenAIFeature`, `EdgeGenAIAvailability` | `EdgeFeature`, `EdgeAvailability` |

Before upgrading, a conversation looked like this.

```dart
final chat = EdgeGenAIPrompt(useMemory: true);
await chat.generateContent('My city is Bath.').drain<void>();
print(await chat.generateContent('Which city?').last);
```

With 1.0.0, keep an Agent for as long as you need its history.

```dart
final chat = EdgeAgent(instructions: 'Answer in one sentence.');
try {
  if (await chat.checkAvailability() == EdgeAvailability.available) {
    print(chat.backend);
    await chat.run('My city is Bath.');
    print(await chat.run('Which city?'));
  }
} finally {
  await chat.dispose();
}
```

### Agent backends

`backend` is read-only and initially null. Checking availability or starting
a turn selects an implementation. It stays fixed for that Agent. A failed
turn never replays a tool on another backend.

| Runtime capability | Backend | Conversation and tools |
| --- | --- | --- |
| Android with native function calling | `androidNative` | ML Kit AgentSession, explicitly allowed AppFunctions |
| Android with a ready Prompt model and no native calling | `androidManaged` | Plugin-managed history, structured decisions where available, otherwise JSON text |
| Apple Foundation Models available | `appleNative` | LanguageModelSession and Dart-backed Swift tools |

Check `EdgeFeature.agent` independently of `EdgeFeature.appFunctions`. For
example, a Pixel 9 Pro reporting Prompt available and native function calling
unavailable can still run Agent. Model support is checked at runtime. On a
managed model without system instruction support, instructions are included
in the request text. They carry no special authority.

A managed tool decision can be missing or malformed. The plugin validates the
selected tool and arguments, limits each turn to eight decisions and rejects
a repeated identical tool request. Keep callbacks safe for automatic execution.
An action can succeed even when later generation fails or is stopped. Check
for prior side effects before retrying. Prompt supports one-shot native tools
only. Android Prompt returns the selected tool's result directly.

### Stream and save a conversation

```dart
final agent = EdgeAgent();
var completed = false;
try {
  await for (final event in agent.runStream('Remember the code word orchid.')) {
    switch (event) {
      case EdgeAgentText(:final text):
        print(text); // Cumulative. Replace the displayed answer.
      case EdgeAgentCompleted(:final text):
        completed = true;
        print('Final answer: $text');
      case EdgeAgentCancelled():
        print('Stopped');
      case EdgeAgentFailure(:final error):
        print(error);
    }
  }
  if (completed) {
    final bytes = await agent.saveConversation();
    await agent.resetConversation();
    await agent.restoreConversation(bytes);
  }
} finally {
  await agent.dispose();
}
```

Use `await agent.stop()` from a Stop button. The future returned by `run()`
throws `EdgeCancelledError` on cancellation. Finish one operation before
starting the next on the same Agent. Prompt, Apple and managed streams share
one generation channel per engine. Native Android permits one tool-enabled
turn at a time per process.

Only restore trusted snapshots on the same platform and backend with the
same tools and instructions. Earlier snapshot formats are incompatible.
The checksum detects accidental damage. Snapshots contain private conversation
data and are not encrypted by the plugin. The example's **Save** writes one
copy to app support storage. **Reset** clears the live conversation.
**Restore** works after restart. **Delete saved copy** removes the saved file.
Manual compaction is available on managed Android and Apple. Native Android
uses SDK compaction.

### Native Android options

Use `AndroidAgentOptions` when the device supports native function calling.
Only allow functions you have discovered and approved for automatic execution.

```dart
final agent = EdgeAgent(
  instructions: 'Help me plan my day.',
  android: AndroidAgentOptions(
    maxTurns: 10,
    compactAfterTurns: 20,
    appFunctions: ['getAppointments'],
  ),
);
```

### Shared tools

Put annotated functions in a single Dart library. See the example's
[weather and date tools](example/lib/weather_tool.dart).

```dart
@EdgeFunction(description: 'Get simulated weather for a city.')
Future<String> getWeather(String city) async => 'Sunny in $city';
```

Add `edge_gen_ai_generator` as a development dependency. From the app root
run the following command, substituting your library and Android namespace.

```sh
dart run edge_gen_ai_generator lib/weather_tool.dart com.example.app
```

Import the generated `weather_tool.edge.dart`, then pass
`EdgeAgent(tools: edgeTools)`. Public top-level functions can return `String`
or `Future<String>` and take required positional `String`, `bool`, `int` or
`double` parameters. Re-run generation after editing tool definitions.

Native Android Agent requires matching discoverable AppFunctions. Enable
KSP, add `androidx.appfunctions:appfunctions:1.0.0-rc01` and the matching
`appfunctions-compiler` KSP dependency. Register the generated
`EdgeAppFunctionService` and `edge_app_functions.xml` using the example
[Gradle configuration](example/android/app/build.gradle.kts) and
[manifest](example/android/app/src/main/AndroidManifest.xml). Generated
functions are restricted to the host app and an active Agent turn. A plain
Dart callback alone is sufficient on Apple and managed Android.

## Features and example display list

Use one import, `package:edge_gen_ai/edge_gen_ai.dart`. Show each feature only after
checking its availability. A supported platform does not guarantee device support.

| Show in the example | Android | iOS and macOS | Display when |
| --- | --- | --- | --- |
| Prompt, streamed replies and Stop | Yes | Yes | Prompt is ready |
| Context size in tokens | Yes | Yes | The model reports its limit |
| System instructions | Yes | Yes | Supported and before the first message |
| Manual compaction | Managed only | Yes | Agent is available |
| Attach image and Describe image | Device dependent | 27+ | Image support is available |
| Function calling and Expense Tracker | Native or fallback | Native | Prompt is ready |
| Summarize, Proofread and Rewrite | Yes | Yes | Check each task separately |
| Thinking switch | Yes | Hidden | Thinking mode is available |
| Agent, Stop, Save, Restore and Reset | Yes | Yes | Agent is available |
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

Inference throws `EdgeModelSetupError` when a supported model still needs
setup. Its `feature` and `status` distinguish a download from a settings change.

## Demo

| Class                     | Details                                                                            | Screenshot                                                                                                                                     |
| ------------------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| `EdgePrompt`         | Free-form prompt, streamed response, optional image input and independent requests. | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/generateContent.png" alt="generateContent" width="160" height="357" /> |
| `EdgeSummarizer`     | Summarizes text as bullet points.                                                  | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/summarize.png" alt="summarize" width="160" height="357" />             |
| `EdgeProofreader`    | Fixes grammar, spelling, and punctuation.                                          | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/proofread.png" alt="proofread" width="160" height="357" />             |
| `EdgeRewriter`       | Rewrites text in a chosen `EdgeRewriteStyle`.                                 | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/rewrite.png" alt="rewrite" width="160" height="357" />                 |
| `EdgeImageDescriber` | Describes an image.                                                                | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/describeImage.png" alt="describeImage" width="160" height="357" />     |
| `EdgeTool`           | Runs a Dart callback when the model requests one of your tools.                    | <img src="https://raw.githubusercontent.com/manukj/EdgeAi/master/output/function_call.png" alt="Function calling" width="160" height="357" />  |

## Usage

### Availability and downloads

```dart
final prompt = EdgePrompt();
final availability = await prompt.checkAvailability();

if (availability == EdgeAvailability.downloadable) {
  await for (final progress in prompt.downloadModel()) {
    print(progress.status);
  }
}
```

### Prompting

```dart
import 'package:edge_gen_ai/edge_gen_ai.dart';

final prompt = EdgePrompt();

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

### Android features

```dart
const embedder = EdgeEmbedder();
if (await embedder.checkAvailability() == EdgeAvailability.available) {
  final count = await embedder.countTokens('coffee');
  final vector = await embedder.embed('coffee'); // Optional dimensions argument.
  final score = EdgeEmbedder.similarity(vector, await embedder.embed('latte'));
  print('$count tokens, similarity $score');
}

const decisions = EdgeDecision();
if (await decisions.checkAvailability() == EdgeAvailability.available) {
  final result = await decisions.classify('Train delayed', 'Topic?', ['Travel', 'Food']);
  print('${result.label} with confidence ${result.confidence}');
}
```

- Compare embeddings from the same model and dimension. The app stores and
  ranks its own documents. Use `ask` for boolean decisions and `score` for
  ordered levels. Probabilities follow the supplied labels.
- Check `const EdgeAppFunctions().checkAvailability()` before using
  `discover()`. Allow existing Android functions by name through
  `EdgeAgent(android: AndroidAgentOptions(appFunctions: names))`.
  Optional `maxTurns` and `compactAfterTurns` control native execution
  and compaction. Omitting them preserves SDK defaults. Managed Android
  rejects native-only settings. Apple ignores Android options.
- `EdgeSpeechRecognizer(locale: 'en-US').transcribe(pcm)` returns text and
  word start times in milliseconds. `EdgeSpeechTranslator(source: 'en-US',
  target: 'es-ES').translate(pcm)` returns translated text. Both accept raw
  16 kHz mono, little-endian 16-bit PCM bytes. No microphone permission is required.
- `EdgeTextToSpeech(locale: 'en-US').speak(text, onWord: (start, end) {})`
  reports UTF-16 offsets with an exclusive end. Use `stop()` to stop playback.
- Call each client's `checkAvailability()` with the desired locale. If the status
  is `downloadable`, await its `downloadModel()` and check again. The example uses
  US English input and Spanish (Spain) translation.

### Stopping a response

```dart
await prompt.stop();
```

### Other tasks

Use the task-specific features (each has its own `checkAvailability()` /
`downloadModel()`, exactly like `EdgePrompt`):

```dart
final summary = await EdgeSummarizer().summarize(longArticle);

final corrected = await EdgeProofreader().proofread('the quick brown fox jumsp');

final formal = await EdgeRewriter().rewrite(
  'hey, meeting is off',
  style: EdgeRewriteStyle.professional,
);

final description = await EdgeImageDescriber().describeImage(imageBytes);
```

See the [example app](example/lib/main.dart) for a chat UI and a text-tools
demo built on top of this API.

### Run on macOS

```sh
cd example
flutter run -d macos
```
