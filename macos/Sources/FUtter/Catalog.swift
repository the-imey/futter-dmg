import CFUtterCore
import Foundation

struct Catalog: Decodable {
    let schema: Int
    let tinyasrCommit: String
    let modelRevision: String
    let githubBase: String
    let huggingfaceBase: String
    let assets: [CatalogAsset]
    let packs: [ModelPack]
    let languages: [CatalogLanguage]

    enum CodingKeys: String, CodingKey {
        case schema
        case tinyasrCommit = "tinyasr_commit"
        case modelRevision = "model_revision"
        case githubBase = "github_base"
        case huggingfaceBase = "huggingface_base"
        case assets, packs, languages
    }

    static func bundled() -> Catalog? {
        guard let pointer = futter_catalog_json() else { return nil }
        let json = String(cString: pointer)
        guard let data = json.data(using: .utf8) else { return nil }
        do {
            return try JSONDecoder().decode(Catalog.self, from: data)
        } catch {
            NSLog("FUtter: catalog decode failed: \(error)")
            return nil
        }
    }

    func language(_ code: String) -> CatalogLanguage? {
        languages.first { $0.code.caseInsensitiveCompare(code) == .orderedSame }
    }

    func pack(_ id: String) -> ModelPack? {
        packs.first { $0.id == id }
    }

    func asset(_ id: String) -> CatalogAsset? {
        assets.first { $0.id == id }
    }

    var primaryLanguages: [CatalogLanguage] {
        languages.filter(\.primary)
    }

    var sortedLanguages: [CatalogLanguage] {
        let primary = languages.filter(\.primary)
        let rest = languages.filter { !$0.primary }.sorted { $0.name < $1.name }
        return primary + rest
    }
}

struct CatalogAsset: Decodable, Identifiable {
    let id: String
    let file: String
    let output: String
    let size: Int64
    let sha256: String
}

struct ModelPack: Decodable, Identifiable {
    let id: String
    let file: String
    let size: Int64
    let sha256: String
    let languages: [String]
}

struct CatalogLanguage: Decodable, Identifiable, Hashable {
    var id: String { code }
    let code: String
    let name: String
    let nativeName: String
    let pack: String
    let primary: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(String.self, forKey: .code)
        name = try container.decode(String.self, forKey: .name)
        nativeName = try container.decode(String.self, forKey: .nativeName)
        pack = try container.decode(String.self, forKey: .pack)
        primary = try container.decodeIfPresent(Bool.self, forKey: .primary) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case code, name, nativeName, pack, primary
    }
}

extension Int64 {
    var fileSizeString: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB]
        return formatter.string(fromByteCount: self)
    }
}
