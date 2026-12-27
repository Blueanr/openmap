import AVFoundation
import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let media = GuidanceMedia()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "openmap/media", binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler(media.handle)
  }
}

private final class GuidanceMedia: NSObject, UIDocumentPickerDelegate,
  AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
  private let session = AVAudioSession.sharedInstance()
  private let speaker = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?
  private var current: AVSpeechUtterance?
  private var picking: FlutterResult?
  private var image = false
  private var active = false

  override init() {
    super.init()
    speaker.delegate = self
    let center = NotificationCenter.default
    for event in [
      AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification,
      UIApplication.willResignActiveNotification
    ] {
      center.addObserver(self, selector: #selector(interrupted(_:)), name: event, object: nil)
    }
  }

  @objc private func interrupted(_ notification: Notification) {
    if notification.name == AVAudioSession.routeChangeNotification {
      guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
        reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
    }
    if notification.name == AVAudioSession.interruptionNotification {
      guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
        type == AVAudioSession.InterruptionType.began.rawValue else { return }
    }
    DispatchQueue.main.async { self.stop() }
  }

  private var voices: [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh-") }
      .sorted { $0.language == "zh-CN" && $1.language != "zh-CN" }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "identity":
        result(["id": Bundle.main.bundleIdentifier ?? ""])
      case "directory":
        let fm = FileManager.default
        var url = try fm.url(
          for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("LocalMedia", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        result(url.path)
      case "voices":
        var names = [String: String]()
        for voice in voices { names[voice.identifier] = "\(voice.name) · \(voice.language)" }
        result(names)
      case "pickImage", "pickAudio":
        stop()
        pick(call.method == "pickImage", result: result)
      case "speak":
        stop()
        guard let args = call.arguments as? [String: Any], let text = args["text"] as? String,
          let voice = voices.first(where: { $0.identifier == (args["voice"] as? String) }) ?? voices.first
        else {
          result(false)
          return
        }
        try begin()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate *
          Float(min(1.2, max(0.8, args["rate"] as? Double ?? 1.0)))
        current = utterance
        speaker.speak(utterance)
        result(true)
      case "play":
        stop()
        guard let content = call.arguments as? FlutterStandardTypedData else {
          result(false)
          return
        }
        let clip = try AVAudioPlayer(data: content.data)
        guard clip.duration > 0, clip.duration <= 5 else {
          result(false)
          return
        }
        try begin()
        player = clip
        clip.delegate = self
        let started = clip.play()
        if !started { stop() }
        result(started)
      case "stop":
        stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      stop()
      result(FlutterError(code: "media", message: "无法使用本机媒体服务", details: nil))
    }
  }

  private func begin() throws {
    try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
    try session.setActive(true)
    active = true
  }

  private func stop() {
    current = nil
    speaker.stopSpeaking(at: .immediate)
    player?.stop()
    player = nil
    if active {
      try? session.setActive(false, options: [.notifyOthersOnDeactivation])
      active = false
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    if current === utterance { stop() }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    if player === self.player { stop() }
  }

  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    if player === self.player { stop() }
  }

  private func pick(_ isImage: Bool, result: @escaping FlutterResult) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard picking == nil, let presenter = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    else {
      result(FlutterError(code: "busy", message: "暂时无法选择文件", details: nil))
      return
    }
    picking = result
    image = isImage
    let types: [UTType] = isImage ? [.png, .jpeg, .webP] : [.mp3, .mpeg4Audio, .wav]
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    picking?(nil)
    picking = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = picking else { return }
    picking = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    let isImage = image
    DispatchQueue.global(qos: .userInitiated).async {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        let limit = (isImage ? 5 : 2) * 1024 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: limit + 1) ?? Data()
        if bytes.count > limit {
          DispatchQueue.main.async {
            result(FlutterError(code: "size", message: "文件超出大小限制", details: nil))
          }
          return
        }
        let duration = isImage ? 0 : try AVAudioPlayer(data: bytes).duration
        let ms = duration.isFinite ? Int(ceil(min(6, max(0, duration)) * 1000)) : 0
        DispatchQueue.main.async {
          result(["bytes": FlutterStandardTypedData(bytes: bytes), "ms": ms])
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "file", message: "文件损坏或格式不受支持", details: nil))
        }
      }
    }
  }
}
