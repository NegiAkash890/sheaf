import Foundation

/// The logo stamped on a collection's cover. Sheaf picks one from the words in the name, and the person can pick another.
/// A name that says nothing recognisable gets Sheaf's own ear of wheat.
public enum BookStamp: String, CaseIterable, Sendable {
    case plane, house, flower, utensils, briefcase, code, receipt, bank, study, health, shield, scales
    case camera, film, music, book, chart, car, card, palette, box, calendar, sport, slides, robot
    case heart, star, gift, trophy, game, leaf, globe, baby, paw, key, tools, idea, mail, family, wheat

    /// What the logo is called, for the pointer and for VoiceOver.
    public var title: String {
        switch self {
        case .plane: "Travel"; case .house: "Home"; case .flower: "Nature"; case .utensils: "Food"; case .briefcase: "Work"
        case .code: "Code"; case .receipt: "Bills"; case .bank: "Money"; case .study: "Study"; case .health: "Health"
        case .shield: "Insurance"; case .scales: "Legal"; case .camera: "Photos"; case .film: "Video"; case .music: "Music"
        case .book: "Reading"; case .chart: "Charts"; case .car: "Car"; case .card: "Identity"; case .palette: "Design"
        case .box: "Box"; case .calendar: "Dates"; case .sport: "Sport"; case .slides: "Slides"; case .robot: "AI"
        case .heart: "Heart"; case .star: "Star"; case .gift: "Gifts"; case .trophy: "Awards"; case .game: "Games"
        case .leaf: "Leaf"; case .globe: "World"; case .baby: "Baby"; case .paw: "Pets"; case .key: "Keys"
        case .tools: "Repairs"; case .idea: "Ideas"; case .mail: "Letters"; case .family: "Family"; case .wheat: "Wheat"
        }
    }

    /// Tried in this order, so "Rent receipts" is a house and "Insurance bills" a shield.
    private static let words: [(BookStamp, Set<String>)] = [
        (.trophy, ["award", "competition", "contest", "hackathon", "prize"]),
        (.shield, ["insurance", "policy", "policies", "warranty", "warranties", "security"]),
        (.health, ["medical", "health", "hospital", "prescription", "doctor", "clinic", "lab", "dental", "medicine", "vaccine", "vaccination"]),
        (.house, ["rental", "rent", "lease", "flat", "apartment", "home", "house", "property", "housing", "hostel", "tenant", "landlord", "electricity"]),
        (.plane, ["trip", "travel", "flight", "visa", "holiday", "vacation", "tour", "hotel", "itinerary", "boarding"]),
        (.flower, ["bird", "flower", "nature", "garden", "plant", "wildlife"]),
        (.paw, ["pet", "animal", "dog", "cat", "vet"]),
        (.utensils, ["food", "recipe", "grocery", "groceries", "restaurant", "cooking", "menu", "kitchen", "meal"]),
        (.briefcase, ["career", "job", "resume", "resumes", "cv", "interview", "offer", "hiring", "employment", "placement", "internship", "recruitment"]),
        (.bank, ["bank", "finance", "financial", "tax", "taxes", "investment", "salary", "payslip", "loan", "pension", "stock", "accounting"]),
        (.receipt, ["invoice", "receipt", "bill", "payment", "expense", "order", "purchase", "billing"]),
        (.scales, ["legal", "contract", "agreement", "court", "law", "compliance"]),
        (.robot, ["ai", "llm", "model", "agent", "chatbot", "gpt", "claude"]),
        (.code, ["code", "software", "sync", "api", "app", "developer", "github", "engineering", "technical", "programming", "script", "website", "web", "database"]),
        (.study, ["course", "class", "lecture", "study", "studies", "exam", "college", "university", "assignment", "academic", "school", "syllabus", "semester", "term", "learning", "student", "education", "pgdm", "mba", "case"]),
        (.chart, ["marketing", "sales", "market", "strategy", "business", "analysis", "report", "analytics", "data", "survey", "metrics", "product", "growth"]),
        (.slides, ["presentation", "deck", "slide", "pitch"]),
        (.camera, ["photo", "picture", "image", "screenshot", "camera", "portrait", "wallpaper"]),
        (.film, ["video", "movie", "film", "recording"]),
        (.music, ["music", "song", "audio", "playlist", "podcast"]),
        (.game, ["game", "gaming"]),
        (.gift, ["gift", "birthday"]),
        (.family, ["family", "kid", "children"]),
        (.tools, ["repair", "maintenance", "tool", "hardware"]),
        (.idea, ["idea", "brainstorm", "startup"]),
        (.mail, ["mail", "email", "letter", "correspondence"]),
        (.car, ["car", "vehicle", "bike", "driving", "scooter"]),
        (.card, ["identity", "government", "id", "aadhaar", "certificate", "licence", "license", "passport", "personal"]),
        (.palette, ["design", "brand", "branding", "logo", "art", "icon", "illustration", "poster"]),
        (.box, ["installer", "setup", "download", "archive", "package"]),
        (.sport, ["fitness", "running", "workout", "sport", "gym", "race", "marathon", "training"]),
        (.calendar, ["event", "graduation", "wedding", "invitation", "meeting", "schedule", "calendar", "party", "conference"]),
        (.book, ["book", "reading", "novel", "article", "research", "paper", "note", "guide", "manual", "document"]),
    ]

    public static func forName(_ name: String) -> BookStamp {
        let found = Set(name.lowercased().split { !$0.isLetter }.flatMap { w -> [String] in
            let s = String(w)
            // "Invoices" and "Classes" match "invoice" and "class".
            return s.count > 3 && s.hasSuffix("s") ? [s, String(s.dropLast()), s.hasSuffix("es") ? String(s.dropLast(2)) : s] : [s]
        })
        return words.first { !$0.1.isDisjoint(with: found) }?.0 ?? .wheat
    }
}
