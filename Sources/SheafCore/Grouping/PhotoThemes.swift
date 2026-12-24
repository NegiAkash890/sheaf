import Foundation

/// What a photo is of, from a fixed list of album subjects. The picture model turns photos and phrases into vectors that can be
/// compared, so "a photo of a bird" lies close to photos of birds. Every phrase is a little closer to all photos than the next
/// one; its usual closeness (measured on 100 open-licence photos) is taken off first, so the subjects compete fairly and a
/// photo's subject does not depend on what else is in the library.
public enum PhotoThemes {
    /// Collection name, then the phrases that stand for it with their usual closeness. An empty name: a photo of paper, which is
    /// sorted by what it says, like any document.
    static let albums: [(name: String, phrases: [(text: String, usual: Float)])] = [
        ("Bird Photos", [("a bird", 0.6125), ("birds of prey", 0.5887), ("a parrot", 0.5797)]),
        ("Wildlife Photos", [("a wild animal", 0.6072), ("a lion", 0.5783), ("a lizard", 0.5786), ("a monkey", 0.5728), ("a hare", 0.5907)]),
        ("Pet Photos", [("a dog", 0.5864), ("a cat", 0.5812), ("a pet", 0.5931)]),
        ("Farm Animal Photos", [("cows", 0.5799), ("sheep", 0.5820), ("horses", 0.5847)]),
        ("Sea Life Photos", [("fish", 0.5917), ("a jellyfish", 0.5738), ("a crab", 0.5768), ("coral reef", 0.5806)]),
        ("Insect Photos", [("an insect", 0.6006), ("a butterfly", 0.5837), ("a bee", 0.5820)]),
        ("Plant Photos", [("a flower", 0.6018), ("mushrooms", 0.5836), ("leaves", 0.5996), ("berries on a branch", 0.5779), ("a potted plant", 0.5832)]),
        ("Forest Photos", [("a forest", 0.5986), ("woodland trees", 0.5794)]),
        ("Mountain Photos", [("mountains", 0.6061), ("a snowy peak", 0.5885), ("hiking trail in the mountains", 0.5722)]),
        ("Beach Photos", [("a beach", 0.5984), ("the coast", 0.6211), ("the sea", 0.6032)]),
        ("River Photos", [("a lake", 0.5993), ("a river", 0.5950), ("a waterfall", 0.5872)]),
        ("Countryside Photos", [("fields", 0.6028), ("green hills", 0.5991), ("meadow", 0.6061)]),
        ("Snow Photos", [("ice", 0.5863), ("a glacier", 0.5907), ("snow", 0.5779), ("an iceberg", 0.5860)]),
        ("Sunset Photos", [("a sunset", 0.5800), ("an orange sky at dusk", 0.5625)]),
        ("Sky Photos", [("fog", 0.5956), ("mist", 0.6114), ("clouds from above", 0.5834)]),
        ("Garden Photos", [("a garden", 0.5955), ("a park", 0.5933)]),
        ("Church Photos", [("a church", 0.5894), ("inside a church", 0.5731), ("stained glass", 0.5814), ("an altar", 0.5928)]),
        ("Temple Photos", [("a temple", 0.5811), ("a mosque", 0.5705)]),
        ("Building Photos", [("a building", 0.6023), ("a palace", 0.5819), ("a town hall", 0.5831), ("a modern building", 0.5847), ("ruins", 0.5997), ("a bridge", 0.5903)]),
        ("City Photos", [("a city street", 0.5718), ("a skyline", 0.5892), ("city at night", 0.5638)]),
        ("Room Photos", [("a living room", 0.5833), ("a bedroom", 0.5745), ("an office room", 0.5709)]),
        ("Train Photos", [("a train", 0.5769), ("a railway", 0.5878)]),
        ("Vehicle Photos", [("a car", 0.5786), ("a motorbike", 0.5655), ("a bicycle", 0.5764)]),
        ("Boat Photos", [("boats", 0.5926), ("a ship", 0.5907), ("a harbour", 0.5974)]),
        ("Plane Photos", [("an aeroplane", 0.5796), ("an airport", 0.5668)]),
        ("Paintings", [("a painting", 0.5992), ("an old illustration", 0.5922), ("a drawing", 0.5954)]),
        ("Statue Photos", [("a statue", 0.5967), ("a sculpture", 0.6009)]),
        ("Food Photos", [("a meal", 0.5909), ("a cake", 0.5787), ("fruit", 0.5874), ("a restaurant dish", 0.5762), ("a cup of coffee", 0.5708)]),
        ("Photos of People", [("a person smiling", 0.5851), ("a portrait of a person", 0.6040), ("friends together", 0.5697), ("children", 0.5737)]),
        ("Party Photos", [("a birthday party", 0.5431), ("a wedding", 0.5776), ("a festival", 0.5851)]),
        ("Concert Photos", [("a singer on stage", 0.5675), ("a concert", 0.5632)]),
        ("Sports Photos", [("a sports match", 0.5936), ("players on a court", 0.5698), ("running race", 0.5594)]),
        ("Object Photos", [("tools", 0.5901), ("a gadget", 0.5817), ("a product on a table", 0.5813), ("a keyboard", 0.5824), ("clothes", 0.5819)]),
        ("", [("a receipt", 0.5602), ("a document", 0.5949), ("handwriting", 0.5769), ("a sign", 0.5984)]),
    ]
    static let names = Set(albums.map { $0.name.lowercased() }.filter { !$0.isEmpty })

    /// A photo below `floor` shows nothing on the list. A subject becomes a collection when at least `needed` photos are clearly
    /// of it: closer to it than to any other by `lead`. A photo whose own subject stays too small may join one within `near`.
    static let floor: Float = 0.06, lead: Float = 0.015, near: Float = 0.02, needed = 3

    /// "Bird Photos" and "Bird Photos 2" are names Sheaf gives, unless the user typed them.
    static func isTheme(_ label: String) -> Bool {
        names.contains(label.replacingOccurrences(of: " +[0-9]+$", with: "", options: .regularExpression).lowercased())
    }

    static let texts = albums.flatMap { $0.phrases.map { "a photo of " + $0.text } }
    /// Where the phrase vectors are kept; changes with the phrases.
    static let key = "photoThemes:" + String(texts.joined(separator: "|").utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }, radix: 36)

    /// Phrase vectors, in the order of `albums`. Made once and kept, so grouping again needs no model.
    static func phrases(store: Store, ai: OllamaClient) async -> [[Float]]? {
        let texts = PhotoThemes.texts, key = PhotoThemes.key
        if let saved = store.setting(key), let d = Data(base64Encoded: saved) {
            let all = VectorMath.decode(d), size = all.count / texts.count
            if size > 0, size * texts.count == all.count { return (0..<texts.count).map { Array(all[($0 * size)..<(($0 + 1) * size)]) } }
        }
        guard let model = ai.pictureModel, let made = try? await ai.embed(phrases: texts, model: model), made.count == texts.count,
              let size = made.first?.count, size > 0, made.allSatisfy({ $0.count == size }) else { return nil }
        store.setSetting(key, VectorMath.encode(made.flatMap { $0 }).base64EncodedString())
        return made
    }

    /// The subjects of one photo, most likely first.
    static func ranked(_ photo: [Float], phrases: [[Float]]) -> [(name: String, score: Float)] {
        var out: [(name: String, score: Float)] = [], i = 0
        for a in albums {
            var best = -Float.infinity
            for p in a.phrases { best = max(best, VectorMath.dot(photo, phrases[i]) - p.usual); i += 1 }
            out.append((a.name, best))
        }
        return out.sorted { $0.score == $1.score ? $0.name < $1.name : $0.score > $1.score }
    }

    /// Photo -> its collection, for photos that belong in one. `sure` is false for those that are only probably of it.
    /// `standing` are collections that exist whatever their size, because the user named them.
    static func sort(_ subjects: [Int64: [(name: String, score: Float)]], standing: Set<String> = []) -> [Int64: (name: String, score: Float, sure: Bool)] {
        var clear: [String: Int] = [:]
        for s in subjects.values where s.count >= 2 && !s[0].name.isEmpty && s[0].score >= floor && s[0].score - s[1].score >= lead {
            clear[s[0].name, default: 0] += 1
        }
        let made = Set(clear.filter { $0.value >= needed }.keys).union(standing)
        var out: [Int64: (name: String, score: Float, sure: Bool)] = [:]
        for (id, s) in subjects {
            guard s.count >= 2, !s[0].name.isEmpty else { continue }
            for x in s {
                if x.score < floor || s[0].score - x.score > near { break }
                if made.contains(x.name) { out[id] = (x.name, x.score, x.name == s[0].name && x.score - s[1].score >= lead); break }
            }
        }
        return out
    }
}
