## 1.0.0

- **Breaking** Rename public `EdgeGenAI*` types to `Edge*`. Keep the package and import path. Rebuild native hosts.
- **Breaking** Remove Prompt memory and JSON fallback. Move chat, snapshots, compaction and managed tool calling to `EdgeAgent`. Older snapshots are incompatible.
- Select a native Android, managed Android or Apple backend at runtime. Expose `backend`, typed stream events, cancellation, reset, disposal and app-managed snapshot bytes.
- Group native Android settings in `AndroidAgentOptions`. Distinguish unsupported features from `EdgeModelSetupError`.
- Add `@EdgeFunction` and a separate `edge_gen_ai_generator` package for shared Dart tools and private Android AppFunctions.
- Add system instructions and context size. Support manual history compaction on managed Android and Apple, with SDK-managed compaction on native Android.
- Upgrade Android to Kotlin 2.3.21, ML Kit Prompt and Schema 1.0.0 and Image Description beta2.
- Keep one-shot native tools on Prompt. On Android devices without native calling, Agent validates structured or JSON tool requests before invoking Dart.
- Split the example into Prompt and Agent tabs. Show the active backend and support saving and restoring conversations across app restarts.
- Add Android thinking, agents, optional AppFunctions, embeddings, decisions, speech recognition, speech translation and read-aloud word ranges.
- Check device capabilities before showing example controls. Android-only features use the same Flutter import and report unavailable on Apple devices.

## 0.4.0

- Adds macOS support.

## 0.3.4

- Improved Android function calling.

## 0.3.3

- Android tool (function) calling now uses ML Kit's Structured Output API
  when the on-device model supports it, for more reliable tool-call
  decisions; falls back to the previous prompt-based emulation otherwise.

## 0.3.2

- Android now points to ML Kit GenAI `genai-prompt` 1.0.0-beta4, with
  improved session memory: older turns are summarized into a rolling summary
  instead of being dropped, keeping recent turns when possible.
- Adds `EdgeGenAIPrompt.stop()` and Stop controls to the example UI for
  cancelling active generation on Android and iOS.

## 0.3.1

- Fixes Android builds when the plugin is installed from pub.dev by removing
  its dependency on an unpublished, machine-local `android/local.properties`
  file.

## 0.3.0

- Adds tool (function) calling through `EdgeGenAITool`.

## 0.2.0

- Adds Swift Package Manager support for iOS (in addition to CocoaPods).
- Migrates the Android build to built-in Kotlin on Android Gradle Plugin
  9+, while still applying the `kotlin-android` plugin on older AGP
  versions, so the minimum supported Flutter/Dart version is unchanged.

## 0.1.1

- Fix README screenshots not rendering on pub.dev by using absolute GitHub
  raw URLs instead of relative paths.

## 0.1.0

**Breaking changes**

- Renamed the package from `edge_ai` to `edge_gen_ai`. Update your
  dependency and imports (e.g. `package:edge_gen_ai/edge_gen_ai.dart`).
- Renamed the public API from the `EdgeAi` prefix to `EdgeGenAI`:
  - `EdgeAi` is now `EdgeGenAIPrompt`.
  - `EdgeAiAvailability`, `EdgeAiDownloadProgress`, `EdgeAiDownloadStatus`,
    and `EdgeAiGenerationOptions` are now `EdgeGenAIAvailability`,
    `EdgeGenAIDownloadProgress`, `EdgeGenAIDownloadStatus`, and
    `EdgeGenAIGenerationOptions`.
  - The platform interface (`EdgeGenAIPlatform`) and method channel
    implementation (`MethodChannelEdgeGenAI`) were renamed accordingly, and
    `checkAvailability`/`downloadModel` now take the `EdgeGenAIFeature`
    they apply to.

**New features**

- `EdgeGenAISummarizer`, `EdgeGenAIProofreader`, `EdgeGenAIRewriter`, and
  `EdgeGenAIImageDescriber`: one-shot text summarization, proofreading,
  rewriting (in a chosen `EdgeGenAIRewriteStyle`), and image description.
  Backed by ML Kit GenAI's dedicated APIs on Android and task-specific
  Foundation Models prompts on iOS, each with its own independent
  availability check and model download.
- `EdgeGenAIPrompt.generateContent` accepts an optional single `image`
  (encoded bytes) alongside the prompt. On iOS this requires iOS 27+
  (Foundation Models `Attachment`, Beta) and building with Xcode 27+.
- Conversation memory is now isolated per `EdgeGenAIPrompt` instance
  instead of shared per app process.

## 0.0.1

- Initial release: on-device availability check, model download with
  progress, streaming text generation with optional generation options,
  and optional conversation memory, backed by Apple's Foundation Models
  on iOS and ML Kit GenAI (Gemini Nano) on Android.
