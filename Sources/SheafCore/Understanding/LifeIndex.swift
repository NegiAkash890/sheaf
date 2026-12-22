import Foundation

public extension LifeStage {
    var title: String {
        switch self {
        case .money: return "Money and tax"
        case .growth: return "Personal growth"
        case .identity: return "Identity"
        case .immigration: return "Visas and residence"
        default: return rawValue.capitalized
        }
    }
}

/// A second, read-only route to a file. This never writes clusters, moves files,
/// or treats a country-specific qualification as a formal equivalence.
public struct LifeEntry: Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let path: [String]
    public let collection: String?
    public let kind: String?

    static func route(kind: String?, name: String, text: String, collection: String?) -> [String] {
        let fields = PaperFields(text)
        let record = kind.flatMap { PaperCatalogue.byKind[$0] }
        var stage = record?.stage
        let photo = kind == "photo" || kind == "portrait photo"
        let flexible = photo || kind == "receipt" || kind == "payment receipt" || kind == "invitation"
        if flexible {
            if fields.trip != nil { stage = .travel }
            else if fields.event != nil { stage = .family }
            else if fields.property != nil { stage = .home }
            else if fields.project != nil && fields.client != nil { stage = .business }
        }
        if photo && (stage == nil || stage == .everyday) {
            let labels = text.split(separator: "\n").first { $0.hasPrefix("Shows: ") }
            let scene = labels.flatMap { ImageKind.sharedScene([String($0)]) }
            let screenshot = name.lowercased().replacingOccurrences(of: " ", with: "").contains("screenshot")
            return ["Pictures", screenshot ? "Screenshots" : scene ?? collection ?? record?.title ?? "Photos"]
        }
        guard let stage else { return ["Other files", collection].compactMap { $0 } }
        var parts: [String?] = [stage.title]
        switch stage {
        case .education:
            let level = StudyLevel.of(name: name, text: text)
            parts += [level == .college ? "Undergraduate" : level?.rawValue,
                      fields.school, fields.programme, fields.specialisation, fields.academicYear, fields.term]
        case .work:
            if let kind, Employer.papers.contains(kind) {
                parts += [Employer.name(in: text), fields.tenure, fields.role]
                switch kind {
                case "offer letter", "onboarding paper", "employment contract", "probation letter",
                     "internship offer", "remote work agreement": parts.append("Joining")
                case "experience letter", "exit paper", "employment record", "redundancy notice": parts.append("Leaving")
                case "payslip", "bonus letter", "benefits enrolment", "equity grant", "equity vesting": parts.append("Pay and benefits")
                default: parts.append("During employment")
                }
            } else { parts.append("Applications and projects") }
        case .travel: parts += [fields.trip, fields.travelDate]
        case .family: parts += [fields.event, fields.eventDate]
        case .home: parts.append(fields.property)
        case .business: parts += [fields.client, fields.project]
        case .money, .retirement: parts += [fields.provider, fields.taxYear]
        case .health: parts += [fields.facility, fields.eventDate]
        case .growth: parts.append(fields.programme ?? fields.project)
        case .vehicle: parts.append(fields.vehicle)
        case .immigration, .identity: parts.append(fields.country)
        case .everyday: break
        }
        if parts.compactMap({ $0 }).count == 1, record?.shelf != .own { parts.append(collection) }
        parts.append(photo ? "Photos" : record?.title)
        var seen = Set<String>()
        return parts.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

/// Use labelled fields, not the first organisation, person, address or date
/// mentioned anywhere. Conflicting values for the same field mean no match.
struct PaperFields {
    private var values: [String: Set<String>] = [:]
    private var lines: [String] = []
    init(_ page: String) {
        for raw in page.prefix(1500).split(whereSeparator: \.isNewline).prefix(36) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.count <= 120 else { continue }
            lines.append(line)
            let pair = line.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "：" })
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = pair[1].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let shortTerm = ["term", "semester", "trimester", "semestre", "quarter"].contains(key)
            guard ((shortTerm ? 1 : 2)...72).contains(value.count), !value.contains("@"), !value.contains("://"),
                  !["none", "null", "n/a", "unknown"].contains(value.lowercased()),
                  value.range(of: #"\d{9}"#, options: .regularExpression) == nil else { continue }
            values[key, default: []].insert(value)
        }
    }
    private func field(_ keys: String...) -> String? {
        let set = Set(keys.flatMap { values[$0] ?? [] })
        return set.count == 1 ? set.first : nil
    }
    var hasEmployerField: Bool {
        !Set(values.keys).isDisjoint(with: ["employer", "employer name", "name of employer", "employeur", "arbeitgeber", "empleador", "empregador", "雇用主"])
    }
    var employer: String? { field("employer", "employer name", "name of employer", "employeur", "arbeitgeber", "empleador", "empregador", "雇用主") }
    var school: String? {
        if let s = field("university", "institution", "college", "school", "université", "universität", "universidad", "universidade", "établissement") { return s }
        return lines.prefix(3).first { line in
            !line.contains(":") && line.count <= 64 && line.range(of: #"(?i)^(?:university of |université |universidad de |universität |[^\d]{2,45} (?:university|college|institute of technology|school)$)"#, options: .regularExpression) != nil
        }
    }
    var programme: String? { field("programme", "program", "degree", "course", "qualification", "programme of study", "program of study", "studiengang", "carrera", "formation") }
    var specialisation: String? { field("major", "specialisation", "specialization", "concentration", "field of study", "spécialité", "fachrichtung", "especialidad") }
    var academicYear: String? { field("academic year", "school year", "année universitaire", "studienjahr", "curso académico") }
    var term: String? {
        for (key, label) in [("semester", "Semester"), ("semestre", "Semester"), ("trimester", "Trimester"), ("term", "Term"), ("quarter", "Quarter")] {
            if let t = field(key) { return t.lowercased().hasPrefix(key) ? t : label + " " + t }
        }
        let s = lines.joined(separator: " ")
        return s.range(of: #"(?i)\b(?:(?:semester|semestre|term|trimester|quarter|sem) +(?:[1-9]|1[0-2]|[ivx]+)|(?:spring|summer|autumn|fall|winter) +(?:19|20)\d\d)\b"#, options: .regularExpression).map { String(s[$0]) }
    }
    var role: String? { field("job title", "designation", "position title", "poste", "berufsbezeichnung", "puesto") }
    var tenure: String? { field("employment period", "period of employment", "employment dates", "internship period", "période d’emploi", "beschäftigungszeitraum") }
    var trip: String? { field("trip", "destination", "travel destination", "reiseziel", "destino") }
    var travelDate: String? { field("trip dates", "departure date", "travel date", "date of travel", "date de départ", "reisedatum") }
    var property: String? { field("property address", "rental address", "service address", "supply address", "adresse du logement", "mietobjekt", "dirección del inmueble") }
    var event: String? { field("event", "occasion", "événement", "veranstaltung") }
    var eventDate: String? { field("event date", "visit date", "date of service") }
    var taxYear: String? { field("tax year", "financial year", "assessment year", "fiscal year", "année fiscale", "steuerjahr") }
    var issued: String? { field("issue date", "issued on", "date issued", "date of issue", "date d’émission", "date de délivrance", "ausstellungsdatum", "fecha de emisión") }
    var issuer: String? { field("issuer", "issued by", "issuing organisation", "issued by organisation", "émetteur", "aussteller", "emisor") }
    var provider: String? { field("bank", "provider", "fund name", "pension provider", "insurer", "banque", "fonds") }
    var facility: String? { field("hospital", "clinic", "healthcare provider", "hôpital", "klinik") }
    var client: String? { field("client", "customer name", "kunde", "cliente") }
    var project: String? { field("project", "project name", "projet", "projekt", "proyecto") }
    var country: String? { field("issuing country", "country of issue", "pays de délivrance") }
    var vehicle: String? { field("vehicle model", "make and model", "vehicle make and model") }
}

public extension Store {
    /// Read only the files in the current folder scope. Cancellation is checked
    /// between rows, so closing the browser stops classification.
    func lifeEntries(files: [FileRecord], collections: [Cluster]) throws -> [LifeEntry] {
        var names: [Int64: String] = [:]
        for c in collections where !c.label.isEmpty {
            for id in c.memberIDs { names[id] = c.label }
        }
        var result: [LifeEntry] = []
        for f in files where !f.missing {
            try Task.checkCancellation()
            var page = f.status == .indexed ? try excerpt(fileID: f.id, maxChars: 1500) : ""
            if page.isEmpty, let row = try db.query("""
                SELECT substr(p.text, 1, 1500) AS body FROM pages p JOIN files f ON p.file_id=f.id
                WHERE p.file_id=? AND f.read_mtime=f.mtime ORDER BY p.page LIMIT 1
                """, [.int(f.id)]).first { page = row["body"].string ?? "" }
            let kind = DocKind.guess(name: f.name, text: page)
            let path = LifeEntry.route(kind: kind, name: f.name, text: page, collection: names[f.id])
            result.append(LifeEntry(id: f.id, name: f.name, path: path, collection: names[f.id], kind: kind))
        }
        return result
    }
}

/// Require a shared, specific anchor for mixed collections. Single fields such
/// as a city, a year, or the word "invoice" are not sufficient.
struct FilingContext {
    let key: [String]
    let title: String
    let reason: String

    init?(kind: String, name: String, page: String) {
        let fields = PaperFields(page)
        let stage = PaperCatalogue.stage(of: kind)
        let receipt = kind == "receipt" || kind == "payment receipt"
        let photo = kind == "photo"
        let parts: [String]
        if Employer.papers.contains(kind), let company = Employer.name(in: page) {
            parts = ["work", company, fields.tenure ?? ""]
            title = [company, "Job", fields.tenure].compactMap { $0 }.joined(separator: " ")
            reason = "These papers name the same employer"
        } else if stage == .education, PaperCatalogue.byKind[kind]?.shelf != .topic,
                  let school = fields.school, let degree = fields.programme,
                  let level = StudyLevel.of(name: name, text: page) {
            parts = ["education", school, degree, level.rawValue, fields.specialisation ?? ""]
            title = [school, degree, fields.specialisation].compactMap { $0 }.joined(separator: " ")
            reason = "These papers name the same institution and programme"
        } else if stage == .home || receipt, let address = fields.property, address.count >= 8,
                  address.contains(where: \.isLetter), address.contains(where: \.isNumber) {
            parts = ["home", address]
            title = "Home Papers"
            reason = "These files share a property address"
        } else if stage == .travel || receipt || photo, kind != "trip plan",
                  let trip = fields.trip, let date = fields.travelDate, date.contains(where: \.isNumber) {
            parts = ["travel", trip, date]
            title = "\(trip) Trip \(date)"
            reason = "These files share a destination and travel date"
        } else if kind == "invitation" || kind == "event booking" || receipt || photo,
                  let event = fields.event, let date = fields.eventDate, date.contains(where: \.isNumber) {
            parts = ["event", event, date]
            title = "\(event) \(date)"
            reason = "These files name the same event and date"
        } else if stage == .business || receipt, let client = fields.client, let project = fields.project {
            parts = ["business", client, project]
            title = project
            reason = "These papers share a client and project"
        } else { return nil }
        key = parts.map { $0.lowercased() }
    }

    static func groups(_ contexts: [Int64: FilingContext], kinds: [Int64: String], excluding: Set<Int64>) -> [[Int64]] {
        let ids = contexts.keys.filter { !excluding.contains($0) }
        let work = ids.filter { contexts[$0]?.key.first == "work" }.sorted()
        var periods: [String: Set<String>] = [:]
        for id in work {
            guard let key = contexts[id]?.key, !key[2].isEmpty else { continue }
            periods[key[1], default: []].insert(key[2])
        }
        var employer: [Int64: String] = [:]
        for id in work {
            guard let key = contexts[id]?.key else { continue }
            // Missing dates are safe to combine only when there is no evidence
            // of multiple jobs at this company.
            if (periods[key[1]]?.count ?? 0) > 1 {
                if !key[2].isEmpty { employer[id] = key[1] + "\u{1F}" + key[2] }
            } else { employer[id] = key[1] }
        }
        var result = ClusterEngine.jobGroups(work, kinds: kinds, employer: employer)
        let others = ids.filter { contexts[$0]?.key.first != "work" }
        let buckets = Dictionary(grouping: others) { contexts[$0]!.key }
        for files in buckets.values {
            let types = Set(files.compactMap { kinds[$0] })
            guard files.count >= 2, types.count >= 2 else { continue }
            // Receipts on their own cannot establish a trip, project or tenancy.
            if types.isSubset(of: ["receipt", "payment receipt", "photo"]) { continue }
            result.append(files.sorted())
        }
        return result.sorted { $0[0] < $1[0] }
    }
}
