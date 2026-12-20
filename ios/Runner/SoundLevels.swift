import AVFoundation

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Measures how loud a sound is, for its waveform (lib/core/sound.dart). Used by
/// the iOS and the macOS app.
enum SoundLevels {
  /// One at a time: a conversation can hold many voice messages.
  private static let worker = DispatchQueue(label: "hybridsocial.sound", qos: .utility)

  static func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "hybridsocial/sound", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "levels", let path = (call.arguments as? [String: Any])?["path"] as? String else {
        return result(FlutterMethodNotImplemented)
      }
      worker.async {
        let levels = measure(path)
        DispatchQueue.main.async {
          result(levels.map { l in FlutterStandardTypedData(int32: l.withUnsafeBufferPointer { Data(buffer: $0) }) })
        }
      }
    }
  }

  /// The mean height of the samples, 0 to 32767, for each 20 ms. Nil when the
  /// system can't decode the file.
  static func measure(_ path: String) -> [Int32]? {
    let rate = 16000
    let step = rate / 50
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: rate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ])
    guard reader.canAdd(output) else { return nil }
    reader.add(output)
    guard reader.startReading() else { return nil }

    var levels: [Int32] = []
    var sum = 0
    var count = 0
    // Half an hour is plenty.
    while levels.count < 90_000, let buffer = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      var samples = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
      let copied = samples.withUnsafeMutableBytes {
        $0.count == 0 ? kCMBlockBufferNoErr : CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
      }
      guard copied == kCMBlockBufferNoErr else { return nil }
      for sample in samples {
        sum += abs(Int(sample))
        count += 1
        if count == step {
          levels.append(Int32(min(sum / step, 32767)))
          sum = 0
          count = 0
        }
      }
    }
    if reader.status == .failed { return nil }
    reader.cancelReading()
    return levels
  }
}
