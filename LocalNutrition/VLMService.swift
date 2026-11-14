import Foundation
import CryptoKit
import MLX
import MLXLMCommon
import MLXVLM
import Tokenizers

// Adapter follows the MIT-licensed MLX Swift LM tokenizer bridge.
private struct LocalTokenizer: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer
    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }
    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do { return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext) }
        catch Tokenizers.TokenizerError.missingChatTemplate { throw MLXLMCommon.TokenizerError.missingChatTemplate }
    }
}
private struct LocalTokenizerLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        LocalTokenizer(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

actor VLMService {
    static let generationSettings = "numeric-json-v2; maxTokens=160; temperature=0; repetitionPenalty=1.1; repetitionContextSize=64; resize=512; stop=complete-json"
    static let researchSettings = "appendix-a-L0; condition=none|W (weight sentence appended); system=empty; maxTokens=256; temperature=0; repetitionPenalty=none; stop=natural; pixels=preprocessor_config; input=jpeg<=1024px,sRGB,q0.88"
    private var model: ModelContainer?
    private var loadedVariant: VLMVariant?
    private var weightHashes: [VLMVariant: String] = [:]

    func load(_ variant: VLMVariant) async throws {
        guard model == nil || loadedVariant != variant else { return }
        guard let directory = try ModelStore.url(for: variant) else { throw NutritionError.missingModel }
        model = nil; loadedVariant = nil
        Memory.clearCache()
        Memory.cacheLimit = 32 * 1024 * 1024
        model = try await VLMModelFactory.shared.loadContainer(from: directory, using: LocalTokenizerLoader())
        loadedVariant = variant
    }

    // SHA-256 of every *.safetensors file of the model folder, as "file=hash;file=hash".
    // Computed once per variant (a few seconds for the 4B weights) and compared with
    // `shasum -a 256 *.safetensors` on the computer that prepared the folder.
    func weightsSHA256(for variant: VLMVariant) -> String? {
        if let cached = weightHashes[variant] { return cached }
        guard let directory = try? ModelStore.url(for: variant),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return nil }
        var parts: [String] = []
        for name in names.filter({ $0.hasSuffix(".safetensors") }).sorted() {
            guard let handle = try? FileHandle(forReadingFrom: directory.appendingPathComponent(name)) else { return nil }
            defer { try? handle.close() }
            var hasher = SHA256()
            var finished = false
            while !finished {
                autoreleasepool {
                    if let chunk = try? handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty {
                        hasher.update(data: chunk)
                    } else {
                        finished = true
                    }
                }
            }
            parts.append(name + "=" + hasher.finalize().map { String(format: "%02x", $0) }.joined())
        }
        guard !parts.isEmpty else { return nil }
        let joined = parts.joined(separator: ";")
        weightHashes[variant] = joined
        return joined
    }

    /// Runs one analysis and returns the time spent on image preprocessing and generation
    /// (model loading excluded), measured as in the research batch application.
    @discardableResult
    func generate(imageURL: URL, prompt: String, variant: VLMVariant, mode: AnalysisMode,
                  onResponse: @escaping @Sendable (String) async -> Void) async throws -> Double {
        try await load(variant)
        guard let model else { throw NutritionError.missingModel }
        if mode == .research {
            guard let directory = try ModelStore.url(for: variant) else { throw NutritionError.missingModel }
            let configURL = directory.appendingPathComponent("preprocessor_config.json")
            let data = try Data(contentsOf: configURL)
            guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let size = config["size"] as? [String: Any] else { throw NutritionError.invalidModelConfig }
            let minPixels = config["min_pixels"] as? Int ?? size["shortest_edge"] as? Int
            let maxPixels = config["max_pixels"] as? Int ?? size["longest_edge"] as? Int
            guard let minPixels, let maxPixels else { throw NutritionError.invalidModelConfig }
            let started = Date()
            let raw = try await model.perform { (context: ModelContext) in
                let input = UserInput(chat: [.system(""), .user(prompt, images: [.url(imageURL)])],
                                      processing: .init(minPixels: minPixels, maxPixels: maxPixels))
                let prepared = try await context.processor.prepare(input: input)
                var parameters = GenerateParameters(temperature: 0)
                parameters.maxTokens = 256
                return try MLXLMCommon.generate(input: prepared, parameters: parameters,
                                               context: context) { (_: [Int]) in .more }.output
            }
            let elapsed = Date().timeIntervalSince(started)
            try Task.checkCancellation()
            await onResponse(raw)
            return elapsed
        }
        // A fresh session prevents information from the previous meal leaking into this image.
        let session = ChatSession(model, generateParameters: .init(maxTokens: 160, temperature: 0,
                                  repetitionPenalty: 1.1, repetitionContextSize: 64),
                                  processing: .init(resize: CGSize(width: 512, height: 512)))
        var response = ""
        let started = Date()
        for try await chunk in session.streamResponse(to: prompt, images: [.url(imageURL)]) {
            try Task.checkCancellation()
            response += chunk
            if let object = JSONResponse.firstCompleteObject(in: response) {
                // Emit only the complete first object, then drop the stream to cancel its producer.
                await onResponse(object)
                try Task.checkCancellation()
                return Date().timeIntervalSince(started)
            }
            await onResponse(response)
        }
        try Task.checkCancellation()
        throw NutritionError.incompleteResponse
    }
}

enum ModelStore {
    static func modelsDirectory() throws -> URL {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let models = documents.appendingPathComponent("Models", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        return models
    }
    static func url(for variant: VLMVariant) throws -> URL? {
        let models = try modelsDirectory()
        let direct = models.deletingLastPathComponent().appendingPathComponent(variant.folderName, isDirectory: true)
        if valid(direct) { return direct }
        let local = models.appendingPathComponent(variant.folderName, isDirectory: true)
        if valid(local) { return local }
        if variant == .twoB, let bundled = Bundle.main.url(forResource: "Model", withExtension: nil), valid(bundled) { return bundled }
        return nil
    }
    static func valid(_ folder: URL) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.appendingPathComponent("config.json").path),
              manager.fileExists(atPath: folder.appendingPathComponent("tokenizer.json").path) else { return false }
        if manager.fileExists(atPath: folder.appendingPathComponent("model.safetensors").path) { return true }
        return manager.fileExists(atPath: folder.appendingPathComponent("model.safetensors.index.json").path)
            && manager.fileExists(atPath: folder.appendingPathComponent("model-00001-of-00002.safetensors").path)
            && manager.fileExists(atPath: folder.appendingPathComponent("model-00002-of-00002.safetensors").path)
    }
    static func install(from source: URL, as variant: VLMVariant) throws {
        guard valid(source) else { throw NutritionError.missingModel }
        let target = try modelsDirectory().appendingPathComponent(variant.folderName, isDirectory: true)
        let staging = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.copyItem(at: source, to: staging)
            guard valid(staging) else { throw NutritionError.missingModel }
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.moveItem(at: staging, to: target)
            excludeFromBackup(target)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }
}

// MARK: - Model download (first launch)
//
// The weights are not part of the app. They are fetched once from Hugging Face at a fixed revision, and every
// file is checked against the SHA-256 recorded here before the model is installed. The values were taken from
// the folder used for the paper (model.safetensors SHA-256 identical to the weights recorded on the tablet).
// Files already downloaded and verified are kept, so an interrupted download continues with the remaining files.

struct ModelFile: Sendable {
    let name: String
    let size: Int64
    let sha256: String
}

struct ModelManifest: Sendable {
    let repo: String
    let revision: String
    let files: [ModelFile]
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    func url(for file: ModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(file.name)")!
    }
    static func forVariant(_ variant: VLMVariant) -> ModelManifest? {
        variant == .fourB ? fourB : nil
    }
    static let fourB = ModelManifest(
        repo: "mlx-community/Qwen3-VL-4B-Instruct-4bit",
        revision: "2fd8dacbdb8f1e54b8c005f081ec5bf79c56376b",
        files: [
            ModelFile(name: "added_tokens.json", size: 707, sha256: "c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680"),
            ModelFile(name: "chat_template.jinja", size: 5292, sha256: "3636d0f0bd6bef02654cdffdc447b79cb2cef8ab02cc75267345946291a489e4"),
            ModelFile(name: "chat_template.json", size: 5502, sha256: "6f8a6a55027e3da5160105556cda5dd69f6423f1c32645f6730d32de7773d0c4"),
            ModelFile(name: "config.json", size: 7137, sha256: "07406d087dfb8a8849427a4da81bc9edd1dd942e518493629b5a983169b47820"),
            ModelFile(name: "generation_config.json", size: 269, sha256: "8469742d1fce0de951c8909b26a2c0c0d8490837ce476efb114da9e0cefc4d44"),
            ModelFile(name: "merges.txt", size: 1671853, sha256: "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
            ModelFile(name: "model.safetensors", size: 3093767283, sha256: "90eeb02604181dbcccd0a30a1f550a4a8928ca7dcbee4aee1449239306cfdfca"),
            ModelFile(name: "model.safetensors.index.json", size: 64742, sha256: "58a7841d7bff2548dd91577d216274a83cf1b500bc6a534b809d6c1b1707cf2b"),
            ModelFile(name: "preprocessor_config.json", size: 782, sha256: "93585062a80db5e8ca038efc7726a3e6411d9db948472d81d63c6303993be8c5"),
            ModelFile(name: "special_tokens_map.json", size: 613, sha256: "76862e765266b85aa9459767e33cbaf13970f327a0e88d1c65846c2ddd3a1ecd"),
            ModelFile(name: "tokenizer.json", size: 11422654, sha256: "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4"),
            ModelFile(name: "tokenizer_config.json", size: 5445, sha256: "81ec7bb9530159b326c0bef1d0b6c33d392090524014ea3f0123a3c1eb9c2af5"),
            ModelFile(name: "video_preprocessor_config.json", size: 817, sha256: "59c5c9eb52182eb14c06ffb10ca9effd29adce5f238a95de23ca14a38dbd2cb1"),
            ModelFile(name: "vocab.json", size: 2776833, sha256: "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
        ])
}

enum ModelDownloadError: LocalizedError {
    case insufficientSpace(needed: Int64)
    case checksumMismatch(String)
    case httpStatus(Int)
    var errorDescription: String? {
        switch self {
        case .insufficientSpace(let needed):
            return LF("端末の空き容量が足りません（約%@必要です）。", ByteCountFormatter.string(fromByteCount: needed, countStyle: .file))
        case .checksumMismatch(let name):
            return LF("ダウンロードしたファイルが照合値と一致しません（%@）。もう一度お試しください。", name)
        case .httpStatus(let code):
            return LF("サーバーからファイルを取得できませんでした（HTTP %@）。", String(code))
        }
    }
}

/// Downloads one file to `destination`, reporting the bytes written so far.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDownloadTask?

    init(destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func run(_ url: URL) async throws {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                self.continuation = continuation
                let task = session.downloadTask(with: url)
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            lock.lock(); let task = self.task; lock.unlock()
            task?.cancel()
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(ModelDownloadError.httpStatus(http.statusCode)))
            return
        }
        do {
            // The temporary file is removed when this method returns, so it is moved here.
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

extension ModelStore {
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var finished = false
        while !finished {
            try autoreleasepool {
                if let chunk = try handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    finished = true
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Keeps the model folder out of iCloud and computer backups (it can be downloaded again).
    static func excludeFromBackup(_ folder: URL) {
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// Downloads and verifies the model of `variant`, then installs it as Documents/Models/<folder>.
    /// `progress` receives (bytes done, bytes total).
    static func download(_ variant: VLMVariant, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        guard let manifest = ModelManifest.forVariant(variant) else { throw NutritionError.missingModel }
        let manager = FileManager.default
        let models = try modelsDirectory()
        let target = models.appendingPathComponent(variant.folderName, isDirectory: true)
        let staging = models.appendingPathComponent(".download-\(variant.folderName)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        excludeFromBackup(staging)

        let total = manifest.totalBytes
        var done: Int64 = 0
        var pending: [ModelFile] = []
        for file in manifest.files {
            let local = staging.appendingPathComponent(file.name)
            if manager.fileExists(atPath: local.path), (try? sha256(of: local)) == file.sha256 {
                done += file.size
            } else {
                try? manager.removeItem(at: local)
                pending.append(file)
            }
        }
        progress(done, total)

        let needed = pending.reduce(Int64(0)) { $0 + $1.size } + 300 * 1024 * 1024
        if let values = try? models.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let available = values.volumeAvailableCapacityForImportantUsage, available < needed {
            throw ModelDownloadError.insufficientSpace(needed: needed)
        }

        for file in pending {
            try Task.checkCancellation()
            let local = staging.appendingPathComponent(file.name)
            let base = done
            try await FileDownload(destination: local) { written in progress(base + written, total) }
                .run(manifest.url(for: file))
            guard try sha256(of: local) == file.sha256 else {
                try? manager.removeItem(at: local)
                throw ModelDownloadError.checksumMismatch(file.name)
            }
            done += file.size
            progress(done, total)
        }

        guard valid(staging) else { throw NutritionError.missingModel }
        if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
        try manager.moveItem(at: staging, to: target)
        excludeFromBackup(target)
    }
}
