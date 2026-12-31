import Foundation

/// One paper that goes in a dispatch folder.
public struct DispatchNeed: Identifiable, Equatable, Sendable {
    public let title: String
    /// Kinds of paper that will do, the best first. Empty: it is searched for.
    var kinds: [String] = []
    /// One of these has to be in its name or on the page. Empty: the kind says enough. With "!" in front: it must not be there.
    var words: [String] = []
    /// What else was said about it ("2025", "10th"). Papers that say so come first.
    var hints: [String] = []
    /// What people call it. A file with one of these in its name is the likelier one.
    var called: [[String]] = []
    /// How many of them go in.
    public var most = 1
    /// Everything in this collection goes in.
    public var collection: Int64?
    /// What to search for, when no kind is known.
    var query = ""
    public var id: String { title.lowercased() }
    /// Whether the copies can be named after it.
    public var namesCopies: Bool { !kinds.isEmpty }
}

/// What someone wrote, understood: what the folder is called and which papers belong in it.
public struct DispatchRequest: Equatable, Sendable {
    public var name = ""
    public var needs: [DispatchNeed] = []
    /// The papers come from Sheaf's own list for such an occasion, not from what was written.
    public var isUsual = false
    public init() {}

    /// Occasions Sheaf knows the usual papers for, to offer before anything is typed.
    public static let occasions = packs.map(\.name)

    /// "visa application", "passport, Form 16, last 3 payslips", "Flat: PAN card and rent agreement", or the name of a collection.
    public static func read(_ text: String, collections: [(id: Int64, label: String)] = []) -> DispatchRequest {
        var r = DispatchRequest(), body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return r }
        if let colon = body.firstIndex(of: ":"), body.distance(from: body.startIndex, to: colon) <= 60 {
            let before = body[..<colon].trimmingCharacters(in: .whitespaces), after = body[body.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !after.isEmpty { r.name = heading(before); body = after } else { body = before }
        }
        let items = split(body)
        var pack: String?
        for i in items {
            let (needs, usual) = resolve(i, collections)
            if let usual { pack = pack ?? usual; r.isUsual = true }
            // Said twice, it goes in once. What was asked for by itself knows better how many.
            for n in needs {
                if let k = r.needs.firstIndex(where: { $0.id == n.id }) { if usual == nil { r.needs[k] = n } } else { r.needs.append(n) }
            }
        }
        if r.name.isEmpty {
            r.name = pack ?? (r.needs.count == 1 ? r.needs[0].title : r.needs.count == 2 ? "\(r.needs[0].title) and \(r.needs[1].title)"
                              : r.needs.first.map { "\($0.title) and \(r.needs.count - 1) More" } ?? "")
        }
        r.name = PathSafety.sanitizeComponent(r.name)
        return r
    }

    // MARK: Taking the words apart

    /// Words that say nothing about which paper it is.
    private static let idle: Set<String> = ["my", "the", "a", "an", "of", "for", "to", "and", "with", "paper", "papers", "document", "documents", "docs", "doc", "file", "files", "all",
        "everything", "from", "needed", "need", "required", "relevant", "copy", "copies", "please", "send", "dispatch", "folder", "last", "latest", "recent", "newest", "set", "new", "some", "months", "month"]
    private static let numbers: [String: Int] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "twelve": 12]

    private static func heading(_ s: String) -> String {
        s.split(separator: " ").map { $0.count <= 3 && $0 == $0.uppercased() ? String($0) : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private static func split(_ body: String) -> [String] {
        func parts(_ s: String, _ p: String) -> [String] {
            s.replacingOccurrences(of: p, with: "\u{1}", options: [.regularExpression, .caseInsensitive]).components(separatedBy: "\u{1}")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .-•*")) }.filter { !$0.isEmpty }
        }
        let list = parts(body, "[,;\\n]+| \\+ ")
        return list.flatMap { item -> [String] in
            // "PAN card and photo" is two papers. "Terms and conditions" is one thing: it stays whole unless each half is a paper by itself.
            let halves = parts(item, "\\s+(and|with|plus|&)\\s+")
            guard halves.count > 1 else { return [item] }
            let known = halves.map { h in paper(tokens(h).filter { !idle.contains($0) }) != nil || occasion(tokens(h)) != nil }
            if known.allSatisfy({ $0 }) { return halves }
            // "last, and rent agreement": the half after "and" at the end of a list.
            return [item.replacingOccurrences(of: "^(and|with|plus)\\s+", with: "", options: [.regularExpression, .caseInsensitive])]
        }.map { $0.replacingOccurrences(of: "^(and|with|plus)\\s+", with: "", options: [.regularExpression, .caseInsensitive]) }
    }

    static func tokens(_ s: String) -> [String] { CollectionMention.words(s) }
    /// Payslips and payslip are the same paper.
    static func one(_ w: String) -> String { w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && !w.hasSuffix("us") ? String(w.dropLast()) : w }
    static func find(_ needle: [String], in hay: [String]) -> Bool {
        guard !needle.isEmpty, hay.count >= needle.count else { return false }
        return (0...(hay.count - needle.count)).contains { i in zip(needle, hay[i...]).allSatisfy { one($0) == one($1) } }
    }

    private static func resolve(_ item: String, _ collections: [(id: Int64, label: String)]) -> (needs: [DispatchNeed], usual: String?) {
        var words = tokens(item), count: Int?, all = words.contains("all") || words.contains("every")
        // "last 3 payslips", "three months of bank statements". "10th marksheet" and "Form 16" are not counts.
        if let first = words.firstIndex(where: { !["last", "latest", "recent", "my", "the", "past", "all"].contains($0) }) {
            if let n = Int(words[first]) ?? numbers[words[first]], (1...60).contains(n), words.count > first + 1 { count = n; words.remove(at: first) }
            else if first > 0, ["latest", "last"].contains(words[first - 1]) { count = 1 }
        }
        let said = words.filter { !idle.contains($0) }
        guard !said.isEmpty else { return ([], nil) }
        func with(_ n: DispatchNeed) -> DispatchNeed { var n = n; if let count { n.most = count }; if all { n.most = 60 }; return n }

        let known = paper(said)
        if let known, known.hints.isEmpty { return ([with(known)], nil) }
        let plain = Set(said.map(one))
        if let c = collections.first(where: { Set(tokens($0.label).map(one)) == Set(words.map(one)) || Set(tokens($0.label).filter { !idle.contains($0) }.map(one)) == plain }), !c.label.isEmpty {
            return ([DispatchNeed(title: c.label, most: .max, collection: c.id)], nil)
        }
        if let p = occasion(words) { all = false; return (p.needs, p.name) }
        if let known { return ([with(known)], nil) }
        // "everything from the goa trip" is in the collection Goa Trip.
        let inside = collections.filter { c in let l = tokens(c.label).filter { !idle.contains($0) }.map(one); return !l.isEmpty && (l.count > 1 || plain.count == 1) && l.allSatisfy(plain.contains) }
        if let c = inside.max(by: { $0.label.count < $1.label.count }) { return ([DispatchNeed(title: c.label, most: .max, collection: c.id)], nil) }
        let title = heading(said.joined(separator: " "))
        if let kind = DocKind.guess(name: said.joined(separator: " "), text: ""), !DocKind.broadKinds.contains(kind), !DocKind.topical.contains(kind) {
            return ([with(DispatchNeed(title: title, kinds: [kind], hints: said))], nil)
        }
        return ([with(DispatchNeed(title: title, most: 3, query: said.joined(separator: " ")))], nil)
    }

    // MARK: What Sheaf knows about papers

    private struct Known { let title: String; let says: [(words: [String], whole: Bool)]; let kinds: [String]; let words: [String]; let most: Int }
    private struct Pack { let name: String; let says: [[String]]; let needs: [DispatchNeed] }

    /// name | what people call it ("=" when it has to be the whole of it) | kinds of paper that will do | one of these is on it | how many
    private static let papers: [Known] = """
    Passport | passport | identity | passport | 1
    PAN Card | pan card; pancard; =pan; e pan | identity, tax identifier | pan card; pancard; e pan; permanent account number; income tax department | 1
    Aadhaar Card | aadhaar; aadhar; adhaar; aadhaar card; aadhar card | identity | aadhaar; aadhar; unique identification | 1
    Driving Licence | driving licence; driving license; driver s license; driver license; =licence; =license | identity | driving licen; driver licen; drivers licen | 1
    Voter ID | voter id; voter card | identity | voter; election commission; epic | 1
    Photo ID | photo id; id proof; identity proof; id card; identity card; =id; proof of identity | identity, student id | - | 1
    Passport Photo | passport photo; passport size photo; passport size photograph; passport size; =photo; =photograph | portrait photo | - | 1
    Address Proof | address proof; proof of address; residence proof | address proof, utility bill, rent agreement, address registration | - | 1
    Birth Certificate | birth certificate | government certificate | birth | 1
    Marriage Certificate | marriage certificate | government certificate | marriage | 1
    Income Certificate | income certificate | government certificate | income certificate | 1
    Caste Certificate | caste certificate | government certificate | caste; non creamy | 1
    10th Marksheet | 10th marksheet; class 10 marksheet; class x marksheet; 10th certificate; tenth marksheet; 10th | marksheet, transfer certificate, school record | 10th; xth; class x; secondary school examination; matriculation; ssc; sslc | 1
    12th Marksheet | 12th marksheet; class 12 marksheet; class xii marksheet; 12th certificate; twelfth marksheet; 12th | marksheet, school record | 12th; xiith; class xii; senior school certificate; senior secondary; higher secondary; hsc | 1
    Marksheet | marksheet; mark sheet; grade card; transcript; semester result | marksheet | - | 12
    Degree Certificate | degree certificate; degree; graduation certificate | degree certificate, graduation record | - | 2
    Transfer Certificate | transfer certificate; migration certificate; leaving certificate | transfer certificate | - | 1
    Bonafide Certificate | bonafide certificate; bonafide | bonafide certificate | - | 1
    Exam Scorecard | scorecard; score card; exam result; ielts; toefl; gre score; language test | exam result, language test | - | 1
    Course Certificate | course certificate; certification; =certificate | course certificate, certificate | - | 5
    Statement of Purpose | statement of purpose; =sop; personal statement | statement of purpose | - | 1
    Recommendation Letter | recommendation letter; letter of recommendation; reference letter; =lor | recommendation letter, academic reference, work reference | - | 3
    Admission Letter | admission letter; admission offer | admission letter | - | 1
    Fee Receipt | fee receipt; tuition receipt; tuition fee | tuition statement, receipt | fee; tuition | 4
    Resume | resume; cv; curriculum vitae; biodata | resume | - | 1
    Cover Letter | cover letter | cover letter | - | 1
    Offer Letter | offer letter; appointment letter; joining letter | offer letter, onboarding paper, employment contract | !admission; !tuition | 1
    Experience Letter | experience letter; relieving letter; service certificate | experience letter, employment record | - | 3
    Employment Proof | employment proof; proof of employment; employment letter; employment certificate; employment verification | employment verification, offer letter, employment contract, experience letter | !admission; !tuition | 1
    Payslip | payslip; pay slip; salary slip; pay stub; paystub | payslip | - | 3
    Form 16 | form 16; form16 | form 16, form 130, salary tax certificate | - | 1
    Tax Return | itr; income tax return; tax return | tax return | - | 1
    Tax Statement | 26as; ais; tax statement; annual information statement | tax statement | - | 1
    Tax Saving Proof | tax saving proof; 80c; 80c proof; investment proof | tax saving proof | - | 12
    Investment Statement | investment statement; mutual fund statement; capital gain; capital gains statement | investment paper, investment tax, brokerage statement | - | 6
    Bank Statement | bank statement; account statement; passbook | bank statement | - | 3
    Cancelled Cheque | cancelled cheque; canceled check; cancelled check | - | cancelled cheque; canceled check; cancelled check | 1
    Rent Agreement | rent agreement; rental agreement; lease; lease agreement; tenancy agreement | rent agreement | - | 1
    Rent Receipt | rent receipt | rent receipt | - | 12
    Utility Bill | utility bill; electricity bill; water bill; gas bill; phone bill | utility bill | - | 1
    Property Paper | property paper; property document; sale deed; title deed | property paper, title record | - | 6
    Loan Statement | loan statement; loan paper; sanction letter | loan paper, loan interest, loan closure | - | 2
    Insurance Policy | insurance policy; health insurance; medical insurance; =insurance | insurance policy, health insurance | - | 1
    Travel Insurance | travel insurance | travel insurance | - | 1
    Flight Ticket | flight ticket; flight booking; air ticket; =ticket; train ticket | ticket, rail reservation | - | 4
    Hotel Booking | hotel booking; hotel reservation; accommodation proof | hotel booking | - | 3
    Medical Bill | medical bill; hospital bill; pharmacy bill | medical bill | - | 12
    Discharge Summary | discharge summary | medical paper | discharge | 1
    Prescription | prescription | medical paper, eye prescription | prescription; rx; tablet; tab | 6
    Lab Report | lab report; test report; blood test; medical report | lab report, imaging report | - | 6
    Registration Certificate | registration certificate; rc book; vehicle registration; =rc | vehicle paper, vehicle title | rc book; registration certificate; certificate of registration; vehicle registration | 1
    Vehicle Insurance | vehicle insurance; car insurance; bike insurance; motor insurance | vehicle insurance, insurance policy | vehicle; motor; car; two wheeler; bike | 1
    Pollution Certificate | pollution certificate; puc; puc certificate | vehicle paper, vehicle inspection | puc; pollution | 1
    Service Record | service record; service history | vehicle service | - | 4
    """.split(separator: "\n").map { line in
        let c = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        func list(_ s: String, _ by: String) -> [String] { s == "-" ? [] : s.components(separatedBy: by).map { $0.trimmingCharacters(in: .whitespaces) } }
        return Known(title: c[0], says: list(c[1], ";").map { s in (tokens(s).filter { !idle.contains($0) }, s.hasPrefix("=")) }, kinds: list(c[2], ","), words: list(c[3], ";"), most: Int(c[4]) ?? 1)
    }

    /// name | what people write | the usual papers, with how many when it is not the usual number
    private static let packs: [Pack] = """
    Visa Application | visa | Passport; Passport Photo; Bank Statement; Payslip; Tax Return 2; Employment Proof; Flight Ticket; Hotel Booking; Travel Insurance
    Renting a Flat | rent a flat; renting; rental application; flat; apartment; landlord; tenant; new house | Photo ID; PAN Card; Passport Photo; Payslip; Employment Proof; Bank Statement
    Loan Application | loan; mortgage application | PAN Card; Aadhaar Card; Passport Photo; Address Proof; Payslip; Form 16 2; Tax Return 2; Bank Statement 6; Employment Proof
    Job Application | job application; job; apply for job; interview; placement | Resume; Cover Letter; Degree Certificate; Marksheet; Experience Letter; Recommendation Letter; Course Certificate
    Joining a Company | joining; onboarding; background verification; background check; new job; first day | Offer Letter; PAN Card; Aadhaar Card; Passport Photo; 10th Marksheet; 12th Marksheet; Degree Certificate; Experience Letter; Payslip; Form 16; Cancelled Cheque
    College Admission | college admission; admission; university; university application; college application; masters; mba | 10th Marksheet; 12th Marksheet; Marksheet; Degree Certificate; Exam Scorecard; Statement of Purpose; Recommendation Letter; Resume; Photo ID; Passport Photo
    Scholarship | scholarship | Marksheet; Income Certificate; Bonafide Certificate; Admission Letter; Fee Receipt; Aadhaar Card; Bank Statement 1; Passport Photo
    Tax Filing | tax filing; file tax; filing tax; itr filing; income tax; taxes; chartered accountant; accountant; tax | PAN Card; Form 16; Tax Statement; Tax Saving Proof; Investment Statement; Rent Receipt; Loan Statement; Bank Statement; Tax Return
    Passport Application | passport application; passport renewal; new passport; renew passport | Passport; Aadhaar Card; Birth Certificate; 10th Marksheet; Address Proof; Passport Photo
    Insurance Claim | insurance claim; medical claim; hospital claim; claim; reimbursement | Insurance Policy; Discharge Summary; Medical Bill; Prescription; Lab Report; Photo ID; Cancelled Cheque
    Selling a Car | sell car; selling car; sell my car; car sale; selling a car; sell bike | Registration Certificate; Vehicle Insurance; Pollution Certificate; Service Record; Photo ID; PAN Card
    """.split(separator: "\n").map { line in
        let c = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let needs = c[2].components(separatedBy: ";").compactMap { s -> DispatchNeed? in
            let t = s.trimmingCharacters(in: .whitespaces)
            if let k = papers.first(where: { $0.title == t }) { return need(k) }
            let cut = t.split(separator: " ")
            guard let n = cut.last.flatMap({ Int($0) }), let k = papers.first(where: { $0.title == cut.dropLast().joined(separator: " ") }) else { assertionFailure("no paper called \(t)"); return nil }
            var d = need(k); d.most = n; return d
        }
        return Pack(name: c[0], says: c[1].components(separatedBy: ";").map { tokens($0).filter { !idle.contains($0) || $0 == "new" } }, needs: needs)
    }

    private static func need(_ k: Known, hints: [String] = []) -> DispatchNeed {
        DispatchNeed(title: k.title, kinds: k.kinds, words: k.words, hints: hints, called: k.says.map(\.words), most: k.most, query: k.kinds.isEmpty ? k.title.lowercased() : "")
    }

    /// The paper these words name, by the longest name that fits, with the words that are left over.
    private static func paper(_ said: [String]) -> DispatchNeed? {
        var best: (known: Known, words: [String])?
        for k in papers {
            for s in k.says where s.words.count > (best?.words.count ?? 0) {
                if s.whole ? (said.map(one) == s.words.map(one)) : find(s.words, in: said) { best = (k, s.words) }
            }
        }
        guard let best else { return nil }
        var left = said
        for w in best.words { if let i = left.firstIndex(where: { one($0) == one(w) }) { left.remove(at: i) } }
        return need(best.known, hints: left)
    }

    private static func occasion(_ words: [String]) -> Pack? {
        let said = words.filter { !idle.contains($0) || $0 == "new" }
        var best: (pack: Pack, length: Int)?
        for p in packs { for s in p.says where s.count > (best?.length ?? 0) && find(s, in: said) { best = (p, s.count) } }
        return best?.pack
    }
}

/// What was found for one paper.
public struct DispatchFind: Identifiable, @unchecked Sendable {
    public let need: DispatchNeed
    /// Every file that may be it, the most likely first.
    public var files: [FileRecord]
    /// The ones that go in unless the person says otherwise.
    public var picked: Set<Int64>
    public var id: String { need.id }
}

/// Finds the papers of a request in the library. Nothing is changed.
public final class DispatchFinder: @unchecked Sendable {
    private let store: Store, ai: OllamaClient
    private var read: [(file: FileRecord, page: String, said: String)]?
    public init(store: Store, ai: OllamaClient) { self.store = store; self.ai = ai }

    public func find(_ request: DispatchRequest) async -> [DispatchFind] {
        var out: [DispatchFind] = []
        for n in request.needs {
            if Task.isCancelled { return out }
            if let c = n.collection { out.append(inCollection(c, n)) }
            else if n.kinds.isEmpty { out.append(await searched(n)) }
            else {
                // "10th Marksheet" and "Marksheet": what was offered for the first is not offered again for the second.
                let taken = n.words.isEmpty ? out.filter { !$0.need.words.isEmpty && !n.kinds.isEmpty && $0.need.kinds.first == n.kinds.first }.flatMap(\.files).map(\.id) : []
                out.append(ofKind(n, but: Set(taken)))
            }
        }
        return out
    }

    private func pages() -> [(file: FileRecord, page: String, said: String)] {
        if let read { return read }
        let text = store.excerpts(maxChars: 1500)
        let list = ((try? store.files()) ?? []).filter { !$0.missing && $0.status == .indexed }.map { f -> (file: FileRecord, page: String, said: String) in
            let page = text[f.id] ?? ""
            return (f, page, " " + CollectionMention.words(f.name + " " + page).joined(separator: " "))
        }
        read = list
        return list
    }

    /// Papers that come again and again: the month they are for says which is the newest, not the day they were saved.
    private static let dated: Set<String> = ["payslip", "bank statement", "form 16", "form 130", "salary tax certificate", "tax return", "tax statement", "rent agreement", "rent receipt", "utility bill",
        "offer letter", "experience letter", "employment verification", "employment contract", "insurance policy", "health insurance", "travel insurance", "vehicle insurance", "tuition statement"]
    /// Good for keeping, not for sending.
    private static let poor: Set<String> = ["old", "expired", "draft", "screenshot", "screen"]
    /// "Part A" and "Part B", or the front and the back: one paper in more than one file.
    private static let pieces: Set<String> = ["part", "a", "b", "c", "annexure", "front", "back", "page"]

    private func ofKind(_ n: DispatchNeed, but taken: Set<Int64>) -> DispatchFind {
        struct Hit { let file: FileRecord; let hints: Int; var sure: Bool; let good: Bool; let kind: Int; let named: Bool; let month: Int; let at: Double; let page: String; let set: String }
        let wanted = n.words.filter { !$0.hasPrefix("!") }, unwanted = n.words.filter { $0.hasPrefix("!") }.map { String($0.dropFirst()) }
        var hits: [Hit] = []
        for p in pages() where !taken.contains(p.file.id) {
            guard let k = DocKind.guess(name: p.file.name, text: p.page), let at = n.kinds.firstIndex(of: k) else { continue }
            // "driving licen" is the start of a word, so only its beginning has to fit.
            if !(wanted.isEmpty || wanted.contains { p.said.contains(" " + $0) }) || unwanted.contains(where: { p.said.contains(" " + $0) }) { continue }
            let stem = (p.file.name as NSString).deletingPathExtension, name = CollectionMention.words(stem), whole = name.filter { !Self.pieces.contains($0) }
            let named = n.called.contains { DispatchRequest.find($0, in: name) }
            hits.append(Hit(file: p.file, hints: n.hints.filter { p.said.contains(" " + $0) }.count, sure: named || DocKind.sure(name: p.file.name, text: p.page) == k,
                            good: Self.poor.isDisjoint(with: name), kind: at, named: named,
                            month: Self.dated.contains(k) ? PaperMonth.of(stem) ?? PaperMonth.of(p.page) ?? 0 : 0, at: max(p.file.ctime, p.file.mtime), page: p.page,
                            set: whole.count < name.count && !whole.isEmpty ? (p.file.path as NSString).deletingLastPathComponent + "/" + whole.joined(separator: " ") : p.file.path))
        }
        // "MAR-2024.pdf" does not say what it is, but it starts like the payslips that do.
        func start(_ h: Hit) -> String { CollectionMention.words(h.page).filter { $0.allSatisfy(\.isLetter) }.prefix(5).joined(separator: " ") }
        let known = Set(hits.filter { $0.sure && $0.page.count > 60 }.map(start))
        for i in hits.indices where !hits[i].sure && hits[i].page.count > 60 { hits[i].sure = known.contains(start(hits[i])) }
        hits.sort { a, b in
            if a.hints != b.hints { return a.hints > b.hints }
            if a.sure != b.sure { return a.sure }
            if a.good != b.good { return a.good }
            if a.kind != b.kind { return a.kind < b.kind }
            if a.month != b.month { return a.month > b.month }
            if a.named != b.named { return a.named }
            return a.at != b.at ? a.at > b.at : a.file.name < b.file.name
        }
        // The same paper saved twice is offered once.
        var seen = Set<String>()
        hits = hits.filter { seen.insert(($0.page.count > 60 ? String($0.page.prefix(600)) : "\($0.file.size)") + $0.file.ext.lowercased()).inserted }
        var picked = Set<Int64>()
        if let first = hits.first, first.sure, n.hints.isEmpty || first.hints > 0 {
            // Papers of the second-best kind stand in only when there are none of the first. The same for an old copy or a picture of the screen.
            var sets: [String] = []
            for h in hits where h.sure && h.kind == first.kind && h.hints == first.hints && h.good == first.good {
                if !sets.contains(h.set) { if sets.count == n.most { continue }; sets.append(h.set) }
            }
            // The other half goes with it, even when it says less about itself.
            for h in hits where sets.contains(h.set) { picked.insert(h.file.id) }
        }
        return DispatchFind(need: n, files: hits.map(\.file), picked: picked)
    }

    private func searched(_ n: DispatchNeed) async -> DispatchFind {
        let hits = ((try? await SemanticSearch(store: store, ai: ai).search(n.query, limit: 20, pictures: false)) ?? []).filter { !$0.weak && !$0.beyondKind }.map(\.file)
        let said = Dictionary(uniqueKeysWithValues: pages().map { ($0.file.id, $0.said + " ") })
        // A paper Sheaf knows by name but not by kind has to say so itself.
        if n.words.contains(where: { !$0.hasPrefix("!") }) {
            let sure = pages().filter { p in n.words.contains { p.said.contains(" " + $0) } }.map(\.file)
            return DispatchFind(need: n, files: sure, picked: Set(sure.prefix(n.most).map(\.id)))
        }
        // Something that is only about the same thing is offered, but does not go in by itself: these folders are sent to other people.
        let asked = CollectionMention.words(n.query).map(DispatchRequest.one)
        let sure = hits.filter { f in let t = said[f.id] ?? ""; return !asked.isEmpty && asked.allSatisfy { t.contains(" " + $0) } }, also = hits.filter { f in !sure.contains { $0.id == f.id } }
        return DispatchFind(need: n, files: sure + also.prefix(5), picked: Set(sure.prefix(n.most).map(\.id)))
    }

    private func inCollection(_ id: Int64, _ n: DispatchNeed) -> DispatchFind {
        let ids = ((try? store.clusters()) ?? []).first { $0.id == id }?.memberIDs ?? []
        let files = ids.compactMap { try? store.file($0) }.filter { !$0.missing }
        return DispatchFind(need: n, files: files, picked: Set(files.map(\.id)))
    }
}

/// Puts copies in a new folder. The files themselves are not touched.
public enum DispatchFolder {
    public struct Item: Sendable {
        public let path: String
        /// What the copy is called, without its extension. Nil keeps the name.
        public let name: String?
        public init(path: String, name: String? = nil) { self.path = path; self.name = name }
    }

    /// The names the copies get, in order: "Passport.pdf", "Payslip 1.pdf", "Payslip 2.pdf".
    public static func names(_ items: [Item]) -> [String] {
        var many: [String: Int] = [:], nth: [String: Int] = [:], used = Set<String>()
        for i in items { if let n = i.name { many[n.lowercased(), default: 0] += 1 } }
        return items.map { i in
            let old = (i.path as NSString).lastPathComponent, ext = (old as NSString).pathExtension
            var stem = (old as NSString).deletingPathExtension
            if let n = i.name.map(PathSafety.sanitizeComponent), !n.isEmpty {
                let k = i.name!.lowercased()
                nth[k, default: 0] += 1
                stem = many[k]! > 1 ? "\(n) \(nth[k]!)" : n
            }
            var name = ext.isEmpty ? stem : "\(stem).\(ext)", x = 2
            while !used.insert(name.lowercased()).inserted { name = ext.isEmpty ? "\(stem) \(x)" : "\(stem) \(x).\(ext)"; x += 1 }
            return name
        }
    }

    /// Makes the folder. It appears with everything in it or not at all: the copies are made out of sight first. `ready` is told
    /// where it will be, just before it is there.
    public static func make(_ items: [Item], name: String, in parent: URL, ready: (String) -> Void = { _ in }) throws -> URL {
        let fm = FileManager.default, clean = PathSafety.sanitizeComponent(name)
        guard !items.isEmpty else { throw AIError("There is nothing to put in the folder.") }
        guard !clean.isEmpty else { throw AIError("The folder needs a name.") }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else { throw AIError("The place for the folder is not there any more.") }
        let aside = parent.appendingPathComponent(".sheaf-dispatch-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: aside, withIntermediateDirectories: false)
        var done = false
        defer { if !done { try? fm.removeItem(at: aside) } }
        for (i, n) in zip(items, names(items)) {
            let from = URL(fileURLWithPath: i.path)
            guard (try? from.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({ $0.isRegularFile == true && $0.isSymbolicLink != true }) == true else {
                throw AIError("“\(from.lastPathComponent)” is not where it was. Check for changes and try again.")
            }
            try fm.copyItem(at: from, to: aside.appendingPathComponent(n))
        }
        var to = parent.appendingPathComponent(clean, isDirectory: true), x = 2
        while fm.fileExists(atPath: to.path) { to = parent.appendingPathComponent("\(clean) \(x)", isDirectory: true); x += 1 }
        ready(to.standardizedFileURL.path)
        try fm.moveItem(at: aside, to: to)
        done = true
        return to
    }
}

/// The month a paper is for, from what it says first: "Mar-2024", "April to June 2026", "31/03/2025", or only "2025". Counted in months, so that later is more.
/// The first one, as the top of a payslip says its month and the rest of the page may say when someone joined or when it was printed.
enum PaperMonth {
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let named = try! NSRegularExpression(pattern: "(?i)(?<![a-z])(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\\s,.'_/-]{0,3}(?:[0-9]{1,2}(?:st|nd|rd|th)?[\\s,.]{1,2})?(20[0-9][0-9])(?![0-9])")
    private static let turned = try! NSRegularExpression(pattern: "(?i)(?<![0-9])(20[0-9][0-9])[\\s,.'_/-]{1,3}(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?![a-z]*[\\s,.'_/-]{0,3}20[0-9][0-9])")
    private static let numbers = try! NSRegularExpression(pattern: "(?<![0-9])[0-9]{1,2}[/.-]([0-9]{1,2})[/.-](20[0-9][0-9])(?![0-9])")
    private static let year = try! NSRegularExpression(pattern: "(?<![0-9])(20[0-9][0-9])(?![0-9])")

    static func of(_ text: String, now: Date = Date()) -> Int? {
        let t = text as NSString, all = NSRange(location: 0, length: t.length), c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: now)
        // A policy ends next year. A date further away than that is something else.
        let last = c.year! * 12 + c.month! + 13
        func found(_ r: NSRegularExpression, _ value: (NSTextCheckingResult) -> Int?) -> Int? { r.matches(in: text, range: all).compactMap(value).first { $0 <= last } }
        func month(_ s: String) -> Int? { months.firstIndex(of: s.lowercased()).map { $0 + 1 } }
        // Only the digits 0 to 9 are asked for above. Those of other scripts are digits to a pattern and not to Int.
        func number(_ m: NSTextCheckingResult, _ i: Int) -> Int? { Int(t.substring(with: m.range(at: i))) }
        return found(named) { m in month(t.substring(with: m.range(at: 1))).flatMap { k in number(m, 2).map { $0 * 12 + k } } }
            ?? found(turned) { m in month(t.substring(with: m.range(at: 2))).flatMap { k in number(m, 1).map { $0 * 12 + k } } }
            ?? found(numbers) { m in number(m, 1).flatMap { k in (1...12).contains(k) ? number(m, 2).map { $0 * 12 + k } : nil } }
            ?? found(year) { m in number(m, 1).map { $0 * 12 + 1 } }
    }
}
