// ModelPacks.swift — optional recognition packs: plants, landmarks, dog breeds (and more foods).
// Each pack is a free Core ML model, downloaded once from Hugging Face or Apple, then run fully on the iPhone.
//
// Plants and landmarks: CrossPrism models (Apache-2.0) on an EfficientNetV2 "vision base" model.
//   https://huggingface.co/crossprism
// Dog breeds: Apple's MobileNetV2 (ImageNet: 120 dog breeds and ~40 foods).
// Traffic & objects: Apple's YOLOv3 Tiny (boxes around cars, bikes, buses and 80 everyday things).
//   https://developer.apple.com/machine-learning/models/

import Foundation
import CoreML
import Vision

@MainActor
final class ModelPacks: NSObject, ObservableObject {

    struct Pack: Identifiable {
        let id: String
        let name: String
        let detail: String
        let url: URL
        let sizeMB: Int
        var needsBase: Bool = true
    }

    enum Status: Equatable { case notInstalled, downloading(Double), installing, ready, failed(String) }

    private static func hf(_ repo: String, _ path: String) -> URL {
        URL(string: "https://huggingface.co/crossprism/\(repo)/resolve/main/\(path)")!
    }
    private static func head(_ repo: String, _ pkg: String, _ file: String) -> URL {
        hf(repo, "\(pkg).mlpackage/Data/com.apple.CoreML/\(file).mlmodel")
    }

    static let base = Pack(id: "base", name: "Vision base", detail: "Needed for plants and landmarks",
                           url: hf("efficientnetv2-21k-fv-m", "efficientnetV2M21kExtractor.mlmodel"), sizeMB: 211, needsBase: false)
    static let dogs = Pack(id: "dogs", name: "Dog breeds", detail: "120 breeds, plus extra foods",
                           url: URL(string: "https://ml-assets.apple.com/coreml/models/Image/ImageClassification/MobileNetV2/MobileNetV2.mlmodel")!,
                           sizeMB: 25, needsBase: false)
    static let objects = Pack(id: "objects", name: "Traffic & objects", detail: "Boxes for cars, bikes, buses and 80 things. Needed for traffic warnings",
                              url: URL(string: "https://ml-assets.apple.com/coreml/models/Image/ObjectDetection/YOLOv3Tiny/YOLOv3Tiny.mlmodel")!,
                              sizeMB: 34, needsBase: false)
    static let plants = Pack(id: "plants", name: "Plants & flowers", detail: "16,800 species",
                             url: head("nature_flowers", "NatureFlowersHead_quant8", "efficientnetV2M21kFlowersHead_quant8"), sizeMB: 22)
    static let landmarks: [Pack] = [
        Pack(id: "lm_eu", name: "Landmarks: Europe", detail: "60,000 places",
             url: head("travel_eu_landmarks", "LandmarksEUHead_quant8", "efficientnetV2M21kEULandmarksHead2_quant8"), sizeMB: 76),
        Pack(id: "lm_na", name: "Landmarks: North America", detail: "",
             url: head("travel_na_landmarks", "LandmarksNAHead_quant8", "efficientnetV2M21kNALandmarksHead_quant8"), sizeMB: 13),
        Pack(id: "lm_asia", name: "Landmarks: Asia", detail: "",
             url: head("travel_asia_landmarks", "LandmarksAsiaHead_quant8", "efficientnetV2M21kAsiaLandmarksHead_quant8"), sizeMB: 15),
        Pack(id: "lm_sa", name: "Landmarks: South America", detail: "",
             url: head("travel_sa_landmarks", "LandmarksSAHead_quant8", "efficientnetV2M21kSALandmarksHead_quant8"), sizeMB: 3),
        Pack(id: "lm_af", name: "Landmarks: Africa", detail: "",
             url: head("travel_africa_landmarks", "LandmarksAfricaHead_quant8", "efficientnetV2M21kAfricaLandmarksHead_quant8"), sizeMB: 2),
        Pack(id: "lm_oc", name: "Landmarks: Oceania", detail: "",
             url: head("travel_australia_antarctica_landmarks", "LandmarksAustraliaAntarcticHead_quant8",
                       "efficientnetV2M21kOceaniaLandmarksHead_quant8"), sizeMB: 2)
    ]
    static let all: [Pack] = [objects, dogs, base, plants] + landmarks

    @Published private(set) var status: [String: Status] = [:]
    private var loaded: [String: MLModel] = [:]
    private var tasks: [Int: String] = [:]          // download task id -> pack id
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)

    private static var folder: URL {
        let u = URL.applicationSupportDirectory.appending(path: "Packs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func compiledURL(_ id: String) -> URL { folder.appending(path: "\(id).mlmodelc") }

    override init() {
        super.init()
        for p in Self.all {
            status[p.id] = FileManager.default.fileExists(atPath: Self.compiledURL(p.id).path) ? .ready : .notInstalled
        }
    }

    func isReady(_ id: String) -> Bool { status[id] == .ready }
    var plantsReady: Bool { isReady("base") && isReady("plants") }
    var landmarksReady: Bool { isReady("base") && Self.landmarks.contains { isReady($0.id) } }
    var dogsReady: Bool { isReady("dogs") }
    var objectsReady: Bool { isReady("objects") }

    // MARK: - Download and install

    func download(_ pack: Pack) {
        if pack.needsBase && status["base"] == .notInstalled { download(Self.base) }
        guard status[pack.id] != .ready, status[pack.id] != .installing else { return }
        if case .downloading = status[pack.id] { return }
        status[pack.id] = .downloading(0)
        let task = session.downloadTask(with: pack.url)
        tasks[task.taskIdentifier] = pack.id
        task.resume()
    }

    func remove(_ pack: Pack) {
        try? FileManager.default.removeItem(at: Self.compiledURL(pack.id))
        loaded[pack.id] = nil
        status[pack.id] = .notInstalled
    }

    private func install(_ id: String, from file: URL) async {
        status[id] = .installing
        do {
            let compiled = try await MLModel.compileModel(at: file)
            let dest = Self.compiledURL(id)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: compiled, to: dest)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var d = dest; try? d.setResourceValues(values)
            try? FileManager.default.removeItem(at: file)
            status[id] = .ready
        } catch {
            status[id] = .failed("Couldn't install: \(error.localizedDescription)")
        }
    }

    // MARK: - Running the models

    private func model(_ id: String) -> MLModel? {
        if let m = loaded[id] { return m }
        guard isReady(id) else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        guard let m = try? MLModel(contentsOf: Self.compiledURL(id), configuration: cfg) else { return nil }
        loaded[id] = m
        return m
    }

    /// The vision base turns a picture into 1,280 numbers that the plant and landmark packs read.
    func features(_ image: CGImage) -> MLMultiArray? {
        guard let base = model("base"), let vn = try? VNCoreMLModel(for: base) else { return nil }
        let req = VNCoreMLRequest(model: vn)
        req.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        return (req.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue
    }

    /// Runs one plant or landmark pack on the features. Returns the label and how sure it is (0...1).
    func classify(_ id: String, features: MLMultiArray) -> (label: String, confidence: Float)? {
        guard let head = model(id) else { return nil }
        var input = features
        if let shape = head.modelDescription.inputDescriptionsByName["features"]?.multiArrayConstraint?.shape,
           shape != features.shape, let reshaped = try? MLMultiArray(shape: shape, dataType: .float32),
           reshaped.count == features.count {
            for i in 0..<features.count { reshaped[i] = features[i] }
            input = reshaped
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["features": MLFeatureValue(multiArray: input)]),
              let out = try? head.prediction(from: provider),
              let label = out.featureValue(for: "classLabel")?.stringValue else { return nil }
        let conf = out.featureValue(for: "Identity")?.multiArrayValue.map(Self.topProbability) ?? 0
        return (label, conf)
    }

    /// Softmax of the largest logit.
    private static func topProbability(_ logits: MLMultiArray) -> Float {
        let n = logits.count
        guard n > 0 else { return 0 }
        var values = [Float](repeating: 0, count: n)
        if logits.dataType == .float32 {
            logits.withUnsafeBufferPointer(ofType: Float.self) { buf in for i in 0..<min(n, buf.count) { values[i] = buf[i] } }
        } else {
            for i in 0..<n { values[i] = logits[i].floatValue }
        }
        let mx = values.max() ?? 0
        let sum = values.reduce(Float(0)) { $0 + exp($1 - mx) }
        return sum > 0 ? 1 / sum : 0
    }

    /// Best landmark across all downloaded regions.
    func landmark(_ features: MLMultiArray) -> (label: String, confidence: Float)? {
        Self.landmarks.compactMap { isReady($0.id) ? classify($0.id, features: features) : nil }
            .max { $0.confidence < $1.confidence }
    }

    /// "Rosa canina, dog rose" -> "dog rose (Rosa canina)"
    static func plantName(_ label: String) -> String {
        let parts = label.components(separatedBy: ", ")
        guard parts.count >= 2 else { return label }
        return "\(parts[1...].joined(separator: ", ")) (\(parts[0]))"
    }

    /// Boxes from YOLOv3 Tiny (COCO names, tidied to match the rest of the app).
    func objects(_ image: CGImage, minConfidence: Float = 0.4) -> [Detection] {
        guard let m = model("objects"), let vn = try? VNCoreMLModel(for: m) else { return [] }
        let req = VNCoreMLRequest(model: vn)
        req.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        let rename = ["motorbike": "motorcycle", "aeroplane": "airplane", "tvmonitor": "tv", "sofa": "couch",
                      "pottedplant": "potted plant", "diningtable": "dining table", "cell phone": "cellphone"]
        return ((req.results as? [VNRecognizedObjectObservation]) ?? []).compactMap { o in
            guard let top = o.labels.first, top.confidence >= minConfidence else { return nil }
            let r = o.boundingBox
            return Detection(label: rename[top.identifier] ?? top.identifier, confidence: top.confidence,
                             box: CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height))
        }
    }

    /// Top ImageNet labels from MobileNetV2, cleaned up ("golden retriever").
    func imagenet(_ image: CGImage, top: Int = 5) -> [(label: String, confidence: Float)] {
        guard let m = model("dogs"), let vn = try? VNCoreMLModel(for: m) else { return [] }
        let req = VNCoreMLRequest(model: vn)
        req.imageCropAndScaleOption = .centerCrop
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        let obs = (req.results as? [VNClassificationObservation]) ?? []
        return obs.prefix(top).map { o in
            var l = o.identifier
            if let r = l.range(of: #"^n\d{8} "#, options: .regularExpression) { l.removeSubrange(r) }   // drop WordNet ids
            l = l.components(separatedBy: ",").first ?? l
            return (l.trimmingCharacters(in: .whitespaces), o.confidence)
        }
    }

    /// The dog breed, if the top ImageNet guesses include one.
    func breed(_ image: CGImage) -> (name: String, confidence: Float)? {
        for g in imagenet(image) where g.confidence > 0.15 {
            let key = g.label.lowercased()
            if let nice = DogBreeds.names[key] { return (nice, g.confidence) }
        }
        return nil
    }
}

extension ModelPacks: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let id = downloadTask.taskIdentifier
        let frac = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        MainActor.assumeIsolated {
            if let pack = tasks[id] { status[pack] = .downloading(frac) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the temporary file disappears when this returns, so move it now
        let keep = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mlmodel")
        let ok = (try? FileManager.default.moveItem(at: location, to: keep)) != nil
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let id = downloadTask.taskIdentifier
        MainActor.assumeIsolated {
            guard let pack = tasks.removeValue(forKey: id) else { return }
            if ok && code == 200 {
                Task { await self.install(pack, from: keep) }
            } else {
                status[pack] = .failed("Download failed (\(code)). Check the internet and try again.")
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let id = task.taskIdentifier
        let msg = error.localizedDescription
        MainActor.assumeIsolated {
            if let pack = tasks.removeValue(forKey: id) { status[pack] = .failed("Download failed: \(msg)") }
        }
    }
}

/// ImageNet dog labels -> everyday breed names.
enum DogBreeds {
    static let names: [String: String] = {
        let list = """
        chihuahua|Chihuahua; japanese spaniel|Japanese Chin; maltese dog|Maltese; pekinese|Pekingese; shih-tzu|Shih Tzu;
        blenheim spaniel|Cavalier King Charles spaniel; papillon|Papillon; toy terrier|toy terrier; rhodesian ridgeback|Rhodesian Ridgeback;
        afghan hound|Afghan Hound; basset|Basset Hound; beagle|Beagle; bloodhound|Bloodhound; bluetick|Bluetick Coonhound;
        black-and-tan coonhound|Black and Tan Coonhound; walker hound|Treeing Walker Coonhound; english foxhound|English Foxhound;
        redbone|Redbone Coonhound; borzoi|Borzoi; irish wolfhound|Irish Wolfhound; italian greyhound|Italian Greyhound;
        whippet|Whippet; ibizan hound|Ibizan Hound; norwegian elkhound|Norwegian Elkhound; otterhound|Otterhound; saluki|Saluki;
        scottish deerhound|Scottish Deerhound; weimaraner|Weimaraner; staffordshire bullterrier|Staffordshire Bull Terrier;
        american staffordshire terrier|American Staffordshire Terrier; bedlington terrier|Bedlington Terrier; border terrier|Border Terrier;
        kerry blue terrier|Kerry Blue Terrier; irish terrier|Irish Terrier; norfolk terrier|Norfolk Terrier; norwich terrier|Norwich Terrier;
        yorkshire terrier|Yorkshire Terrier; wire-haired fox terrier|Wire Fox Terrier; lakeland terrier|Lakeland Terrier;
        sealyham terrier|Sealyham Terrier; airedale|Airedale Terrier; cairn|Cairn Terrier; australian terrier|Australian Terrier;
        dandie dinmont|Dandie Dinmont Terrier; boston bull|Boston Terrier; miniature schnauzer|Miniature Schnauzer;
        giant schnauzer|Giant Schnauzer; standard schnauzer|Standard Schnauzer; scotch terrier|Scottish Terrier;
        tibetan terrier|Tibetan Terrier; silky terrier|Silky Terrier; soft-coated wheaten terrier|Soft-coated Wheaten Terrier;
        west highland white terrier|West Highland White Terrier; lhasa|Lhasa Apso; flat-coated retriever|Flat-coated Retriever;
        curly-coated retriever|Curly-coated Retriever; golden retriever|Golden Retriever; labrador retriever|Labrador Retriever;
        chesapeake bay retriever|Chesapeake Bay Retriever; german short-haired pointer|German Shorthaired Pointer; vizsla|Vizsla;
        english setter|English Setter; irish setter|Irish Setter; gordon setter|Gordon Setter; brittany spaniel|Brittany;
        clumber|Clumber Spaniel; english springer|English Springer Spaniel; welsh springer spaniel|Welsh Springer Spaniel;
        cocker spaniel|Cocker Spaniel; sussex spaniel|Sussex Spaniel; irish water spaniel|Irish Water Spaniel; kuvasz|Kuvasz;
        schipperke|Schipperke; groenendael|Belgian Sheepdog; malinois|Belgian Malinois; briard|Briard; kelpie|Australian Kelpie;
        komondor|Komondor; old english sheepdog|Old English Sheepdog; shetland sheepdog|Shetland Sheepdog; collie|Collie;
        border collie|Border Collie; bouvier des flandres|Bouvier des Flandres; rottweiler|Rottweiler; german shepherd|German Shepherd;
        doberman|Dobermann; miniature pinscher|Miniature Pinscher; greater swiss mountain dog|Greater Swiss Mountain Dog;
        bernese mountain dog|Bernese Mountain Dog; appenzeller|Appenzeller Sennenhund; entlebucher|Entlebucher Mountain Dog;
        boxer|Boxer; bull mastiff|Bullmastiff; tibetan mastiff|Tibetan Mastiff; french bulldog|French Bulldog; great dane|Great Dane;
        saint bernard|Saint Bernard; eskimo dog|American Eskimo Dog; malamute|Alaskan Malamute; siberian husky|Siberian Husky;
        dalmatian|Dalmatian; affenpinscher|Affenpinscher; basenji|Basenji; pug|Pug; leonberg|Leonberger; newfoundland|Newfoundland;
        great pyrenees|Great Pyrenees; samoyed|Samoyed; pomeranian|Pomeranian; chow|Chow Chow; keeshond|Keeshond;
        brabancon griffon|Brussels Griffon; pembroke|Pembroke Welsh Corgi; cardigan|Cardigan Welsh Corgi; toy poodle|Toy Poodle;
        miniature poodle|Miniature Poodle; standard poodle|Standard Poodle; mexican hairless|Xoloitzcuintli
        """
        var d: [String: String] = [:]
        for item in list.components(separatedBy: ";") {
            let kv = item.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
            if kv.count == 2 { d[kv[0]] = kv[1] }
        }
        return d
    }()
}
