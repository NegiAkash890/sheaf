import Foundation

/// What Sheaf learns when you rename a file in Organise.
///
/// - A paper named by a recipe: your name shows a pattern ("Payslip 2018-11 Orbit Learning"). Sheaf offers to name
///   the other papers of that kind the same way; nothing else changes unless you say yes, because one rename
///   can also be a one-off fix.
/// - A paper of a recipe kind that got a free-form name: the issuer at the start of your name is remembered
///   for that kind ("Canara Statement Feb 2019" teaches that Canara issues bank statements).
/// - Any other file: your name is kept as an example for the free-form names that follow.
/// In every case your name for this file is kept as typed.
public enum NameLearning {
    public struct Offer: Equatable {
        public let kind: String
        public let style: String
        /// How many other papers of this kind would be renamed.
        public let others: Int
        /// One of them in the new style, to show what yes means.
        public let sample: String?
        public var kindPlural: String { NameLearning.plural(kind) }
    }

    static func plural(_ kind: String) -> String {
        ["insurance policy": "insurance policies", "form 16": "Form 16s", "tax return": "tax returns"][kind] ?? kind + "s"
    }

    /// Records what renaming `fileID` to `raw` teaches, and returns an offer to name its kind's other papers
    /// the same way, when there are any.
    @discardableResult
    public static func learn(store: Store, fileID: Int64, newName raw: String) throws -> Offer? {
        let name = PathSafety.sanitizeComponent(raw)
        guard !name.isEmpty, let f = try store.file(fileID) else { return nil }
        let page = (try? store.excerpt(fileID: fileID, maxChars: 3000)) ?? ""
        let stored = store.nameValues(fileID: fileID).flatMap(NameTemplate.Named.from(json:))
        try store.saveSuggestedName(fileID: fileID, name, source: "you", values: nil)
        if let s = stored {
            if let i = s.values[.issuer], name.range(of: i, options: .caseInsensitive) != nil { try store.recordIssuer(kind: s.kind, name: i, source: "you") }
            guard let style = NameTemplate.learnStyle(kind: s.kind, values: s.values, flags: s.flags, userName: name) else { return nil }
            let others = try store.recipeNamed(kind: s.kind).filter { $0.id != fileID }
            guard !others.isEmpty else { try store.setNameStyle(kind: s.kind, style); return nil }
            let sample = others.lazy.compactMap { NameTemplate.Named.from(json: $0.values) }
                .compactMap { NameTemplate.assemble(kind: s.kind, values: $0.values, flags: $0.flags, style: style) }.first
            return Offer(kind: s.kind, style: style, others: others.count, sample: sample)
        }
        if let kind = DocKind.guess(name: f.name, text: page), NameTemplate.hasRecipe(kind) {
            if let i = NameTemplate.issuerFromRename(name, page: page) { try store.recordIssuer(kind: kind, name: i, source: "you") }
            return nil
        }
        if !page.isEmpty { try store.addNameExample(excerpt: String(page.prefix(300)), name: name) }
        return nil
    }

    /// You said yes: papers of `kind` are named in `style` from now on, and the ones already named are renamed
    /// (no model needed: their values were kept). Returns the files whose names changed.
    @discardableResult
    public static func adopt(store: Store, _ offer: Offer) throws -> Set<Int64> {
        try store.setNameStyle(kind: offer.kind, offer.style)
        var changed = Set<Int64>()
        for (id, json) in try store.recipeNamed(kind: offer.kind) {
            guard let v = NameTemplate.Named.from(json: json),
                  let n = NameTemplate.assemble(kind: offer.kind, values: v.values, flags: v.flags, style: offer.style) else { continue }
            if try store.file(id)?.suggestedName != n { try store.saveSuggestedName(fileID: id, n, source: "recipe", values: json); changed.insert(id) }
        }
        return changed
    }
}
