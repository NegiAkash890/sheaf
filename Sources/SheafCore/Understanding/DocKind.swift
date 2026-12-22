import Foundation

/// What kind of paper a file is (a résumé, a certificate, a marksheet…), guessed from its name and
/// first page with plain keyword rules: no model. Collections use it so a résumé that lists a few
/// certificates does not end up among the certificates. Nil when nothing clearly matches.
public enum DocKind {
    /// Most specific first: a "transfer certificate" is checked before "certificate".
    static let rules: [(kind: String, name: [String], text: [String])] = [
        ("resume", ["resume", "résumé", "curriculum vitae", " cv "], ["curriculum vitae"]),
        ("transfer certificate", ["transfer certificate", "transfer cetificate", "migration certificate", "character certificate", "charactor certificate", " tc "], ["transfer certificate", "migration certificate", "school leaving certificate", "character certificate"]),
        ("marksheet", ["marksheet", "mark sheet", "marks sheet", "grade card", "transcript"], ["statement of marks", "marks obtained", "grade card", "cgpa", "sgpa"]),
        ("admit card", ["admit card", "admitcard", "admit-card", "hall ticket", "call letter"], ["admit card", "hall ticket", "roll number", "reporting time"]),
        ("offer letter", ["offer letter", "offerletter", "appointment letter", " loa "], ["pleased to offer", "letter of appointment", "offer of employment", "we are pleased to"]),
        ("experience letter", ["experience letter", "exp letter", "relieving", "internship completion", "internship certificate"], ["relieving letter", "to whom it may concern", "worked with us"]),
        // The papers most people keep. Before "identity": a vaccination certificate and a provident fund form both print an ID number.
        ("medical paper", ["prescription", "discharge summary", "vaccination", "vaccine", "covid", "medical report", "medical certificate", "fitness certificate", "x ray", "mri scan"],
         ["vaccination certificate", "covid-19", "discharge summary", "date of vaccination", "consulting physician"]),
        ("government certificate", ["birth certificate", "marriage certificate", "death certificate", "domicile", "income certificate", "police clearance", "residence certificate"],
         ["certificate of birth", "certificate of marriage", "certificate of domicile", "police clearance certificate"]),
        ("vehicle paper", ["rc book", "vehicle registration", " puc ", "pollution certificate"], ["pollution under control", "chassis no", "registering authority"]),
        ("property paper", ["sale deed", "property tax", "khata", "possession letter", "encumbrance"], ["sale deed", "encumbrance certificate", "absolute sale"]),
        ("cover letter", ["cover letter", "coverletter"], ["dear hiring manager", "dear hiring team"]),
        ("recommendation letter", ["recommendation letter", "letter of recommendation", " lor "], ["letter of recommendation", "pleased to recommend"]),
        ("investment paper", ["capital gain", "contract note", "mutual fund statement", " nps ", " epf ", " epfo ", " ppf ", "demat"], []),
        // Tax papers: before "identity", because a tax return also says "Income Tax Department".
        ("form 16", ["form 16", "form16"], ["certificate under section 203", "form no. 16", "tan of employer"]),
        ("tax return", [" itr ", "itrv", "income tax return"], ["itr-v", "income tax return"]),
        // A passport-size photo is a photo of a person, not a passport.
        ("portrait photo", ["passport size", "passport photo", "pp size", "headshot", "profile photo", "profile pic", "selfie"], []),
        ("identity", ["aadhar", "aadhaar", "pan card", "pancard", "e pan", "passport", "driving licen", "learner licen", "voter id"], ["aadhaar", "unique identification", "income tax department", "permanent account number", "driving licence", "republic of india passport"]),
        ("job description", [" jd ", "job description", "jobdescription"], ["job description", "key responsibilities", "roles and responsibilities", "what you will do", "what you'll do", "who we are looking for", "about the role", "desired candidate profile"]),
        ("payslip", ["payslip", "pay slip", "salary slip"], ["net pay:", "net pay ", "net pay\n", "gross earnings", "earnings deductions"]),
        ("utility bill", ["electricity bill", "water bill", "gas bill", "broadband bill", "internet bill", "mobile bill", "phone bill", "utility bill"], ["units consumed", "meter reading", "consumer number", "consumer no"]),
        ("rent agreement", ["rent agreement", "rental agreement", "lease agreement", "leave and licen", "rent deed"], ["rent agreement", "rental agreement", "lessor", "lessee", "leave and licence"]),
        ("receipt", ["receipt", "invoice"], ["tax invoice", "amount paid", "payment received", "receipt no", "invoice number"]),
        ("bank statement", ["bank statement", "account statement"], ["account statement", "opening balance", "closing balance"]),
        ("insurance policy", ["insurance policy", "policy schedule", "policy document", "health insurance", "life insurance", "term insurance", "motor insurance", "car insurance"], ["policy number", "sum insured", "policy schedule"]),
        ("loan paper", ["loan agreement", "sanction letter", "loan statement", "emi schedule", "repayment schedule"], ["loan account n", "sanction letter", "repayment schedule", "loan agreement"]),
        ("investment paper", [], ["folio no", "folio number", "contract note", "demat account", "permanent retirement account"]),
        ("lab report", ["lab report", "blood test", "pathology", "diagnostic report", "lipid profile"], ["reference range", "specimen", "pathology", "sample collected"]),
        ("ticket", ["e ticket", "eticket", "boarding pass", "itinerary"], ["boarding pass"]),
        // Courses, trainings and competitions: kept apart from school and government certificates.
        ("course certificate", ["semrush", "coursera", "udemy", "hubspot", "linkedin learning", "google analytics", "inhouse training", "in house training", "participation"],
         ["certificate of completion", "has successfully completed", "has completed the course", "certificate of achievement", "certificate of participation", "awarded to", "completed the training"]),
        ("visa paper", [" visa "], ["visa application form", "schengen visa"]),
        ("hotel booking", ["hotel booking", "hotel voucher", "booking confirmation"], ["hotel confirmation", "number of nights"]),
        ("invitation", ["invitation", "wedding card", "save the date"], ["cordially invite", "pleasure of your company", "save the date"]),
        ("question paper", ["question paper", "previous year paper", " pyq "], ["time allowed", "attempt all questions", "answer all questions"]),
        ("manual", ["user manual", "instruction manual", "user guide", "quick start guide", "warranty card"], ["user manual", "instruction manual", "warranty card"]),
        ("agreement", [" nda ", "non disclosure", "memorandum of understanding", " mou ", "agreement", "contract"], ["non-disclosure agreement", "this agreement is made", "memorandum of understanding"]),
        ("certificate", ["certificate", "certification", " cert "], ["this is to certify"]),
        // Files that come with software (licences, readmes, code) are not anyone's papers.
        ("software", [" license ", " licence ", " readme ", " changelog ", " copying ", " notice "], ["permission is hereby granted, free of charge", "the software is provided \"as is\"", "apache license", "gnu general public license", "mozilla public license"]),
    ]
    static let broadKinds: Set<String> = ["photo", "software"]
    static let codeExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "ipynb", "swift", "java", "kt", "go", "rs", "rb",
                                              "php", "c", "cc", "cpp", "h", "hpp", "cs", "sh", "zsh", "json", "yml", "yaml", "toml", "xml",
                                              "css", "scss", "sql", "lock", "gradle", "plist", "env"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp"]

    /// The kind the page's own words show, ignoring the file name. Used to check a name-based guess before
    /// a file is named after its kind.
    public static func fromText(_ text: String) -> String? {
        let t = String(text.prefix(1500)).lowercased()
        return rules.first(where: { r in r.text.contains(where: { t.contains($0) }) })?.kind ?? (looksLikeTicket(t) ? "ticket" : nil)
    }

    /// One mention of an "e-ticket" or a PNR does not make a page a ticket (support tickets, booking policies, app screens). A
    /// boarding pass says so; anything else needs a second sign of a journey.
    static func looksLikeTicket(_ page: String) -> Bool {
        let words = Set(page.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init))
        guard !words.isDisjoint(with: ["pnr", "e-ticket", "eticket"]) else { return false }
        let signs: Set<String> = ["pnr", "e-ticket", "eticket", "onward", "passenger", "passengers", "departure", "depart", "arrival", "gate", "seat", "berth", "coach", "flight", "train", "boarding"]
        return words.intersection(signs).count >= 2
    }

    /// Papers that stand on their own wherever they turn up: a marksheet belongs with marksheets, an ID with IDs. Receipts,
    /// tickets, bills, rent papers and photos are not here: they go with their trip or their flat.
    static let ownShelf: Set<String> = ["identity", "marksheet", "transfer certificate", "form 16", "tax return", "payslip", "resume", "admit card",
                                        "offer letter", "experience letter", "bank statement", "insurance policy", "lab report", "job description",
                                        "medical paper", "government certificate", "vehicle paper", "property paper", "loan paper", "investment paper",
                                        "cover letter", "recommendation letter"]

    /// Kinds that share a shelf: a blood test belongs with the prescriptions.
    static func shelf(_ kind: String) -> String { kind == "lab report" ? "medical paper" : kind }

    /// The kind, only when there is no doubt: the file's name says it, or its page does near the top or in two ways. A kind
    /// mentioned once further down (an Aadhaar number on a vaccination certificate) is not enough to move a file.
    public static func sure(name: String, text: String) -> String? {
        guard let kind = guess(name: name, text: text) else { return nil }
        if guess(name: name, text: "") == kind { return kind }
        let cues = rules.filter { $0.kind == kind }.flatMap(\.text)
        let t = String(text.prefix(1500)).lowercased()
        let found = cues.compactMap { t.range(of: $0)?.lowerBound }
        guard let first = found.min() else { return nil }
        return found.count >= 2 || t.distance(from: t.startIndex, to: first) < 300 ? kind : nil
    }

    public static func guess(name: String, text: String) -> String? {
        let base = (name as NSString).lastPathComponent
        let ext = (base as NSString).pathExtension.lowercased()
        let n = " " + base.lowercased().replacingOccurrences(of: "[_\\-.]+", with: " ", options: .regularExpression) + " "
        // "transcript.json" is a program's output, not a marksheet.
        if codeExtensions.contains(ext) { return "software" }
        for r in rules where r.name.contains(where: { n.contains($0) }) { return r.kind }
        let t = String(text.prefix(1500)).lowercased()
        for r in rules where r.text.contains(where: { t.contains($0) }) { return r.kind }
        if looksLikeTicket(t) { return "ticket" }
        // A picture with little writing in it is a photo; one of a single person (labels from Apple's
        // classifier) is kept apart from trip and event photos.
        if imageExtensions.contains(ext) {
            let words = t.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }
            if t.contains("portrait") || t.contains("headshot") || t.contains("selfie") { return "portrait photo" }
            if words.count < 40 { return "photo" }
        }
        return nil
    }

    /// Edge weights with the kind of paper taken into account: same kind pulls together, two different
    /// known kinds pull apart. Files of unknown kind are left as they were.
    public static func adjust(_ edges: [Pair: Double], kinds: [Int64: String]) -> [Pair: Double] {
        guard !kinds.isEmpty else { return edges }
        var out = edges
        for (p, w) in edges {
            guard let a = kinds[p.a], let b = kinds[p.b] else { continue }
            // Broad kinds (any photo, any software file) only keep apart from other kinds; being both photos
            // says nothing about being the same trip, so they get no pull together.
            out[p] = a != b ? w * 0.45 : (broadKinds.contains(a) ? w : w * 1.3)
        }
        return out
    }
}
