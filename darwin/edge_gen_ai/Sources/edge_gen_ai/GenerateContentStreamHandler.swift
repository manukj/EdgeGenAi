#if os(macOS)
  import FlutterMacOS
#else
  import Flutter
#endif
#if canImport(FoundationModels)
  import FoundationModels
#endif

/// Starts generation for the request stashed via `startGenerateContent` when Flutter
/// starts listening, and streams the cumulative response text as it's generated.
class GenerateContentStreamHandler: GenerateContentChunkStreamHandler {
  private let takePendingRequest: () -> PendingGenerateContentRequest?
  private let takeSession: @MainActor (PendingGenerateContentRequest) async throws -> Any?
  private let onCancellationChanged: (@escaping () -> Void) -> Void
  private var generationTask: Task<Void, Never>?
  private var activeSink: PigeonEventSink<String>?

  init(
    takePendingRequest: @escaping () -> PendingGenerateContentRequest?,
    takeSession: @escaping @MainActor (PendingGenerateContentRequest) async throws -> Any?,
    onCancellationChanged: @escaping (@escaping () -> Void) -> Void
  ) {
    self.takePendingRequest = takePendingRequest
    self.takeSession = takeSession
    self.onCancellationChanged = onCancellationChanged
    super.init()
  }

  override func onCancel(withArguments arguments: Any?) {
    stop()
  }

  func stop() {
    activeSink?.endOfStream()
    generationTask?.cancel()
    activeSink = nil
    onCancellationChanged({})
  }

  override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<String>) {
    guard let request = takePendingRequest() else {
      sink.error(
        code: "no_prompt", message: "startGenerateContent must be called before listening.",
        details: nil)
      return
    }
    #if canImport(FoundationModels)
      if #available(iOS 26.0, macOS 26.0, *) {
        activeSink = sink
        generationTask = Task { @MainActor in
          do {
            guard let session = try await takeSession(request) as? LanguageModelSession else {
              throw PigeonError(code: "unavailable", message: "No model available.", details: nil)
            }
            try await FoundationModelsBridge.streamResponse(
              session: session, prompt: request.prompt, image: request.image,
              options: request.options
            ) { chunk in
              if !Task.isCancelled { sink.success(chunk) }
            }
            if Task.isCancelled { return }
            sink.endOfStream()
          } catch {
            if Task.isCancelled { return }
            let wrapped = PigeonError.wrapping(error, fallbackCode: "generate_content_failed")
            sink.error(code: wrapped.code, message: wrapped.message, details: wrapped.details)
            sink.endOfStream()
          }
          self.generationTask = nil
          self.activeSink = nil
          self.onCancellationChanged({})
        }
        onCancellationChanged({ [weak self] in self?.stop() })
        return
      }
    #endif
    sink.error(
      code: "unavailable", message: "The on-device model isn't available.", details: nil)
  }
}
