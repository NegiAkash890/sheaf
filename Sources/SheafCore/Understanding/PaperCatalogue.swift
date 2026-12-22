import Foundation

/// Where a paper belongs in a person's life. The list below follows the order most lives do: who you are, school and college,
/// jobs, money, a home, a vehicle, health, travel, family, retirement.
public enum LifeStage: String, CaseIterable, Sendable {
    case identity, education, work, money, home, vehicle, health, travel, family, retirement, everyday
}

/// A kind of paper people keep, and the words that give it away.
public struct Paper: Sendable {
    /// How a collection treats it.
    /// - own: stands on its own wherever it turns up (a marksheet goes with marksheets).
    /// - with: goes with what it is about (a ticket with its trip, a receipt with its flat).
    /// - topic: says what the page is, not what it is about (an assignment belongs with its course); it never moves a file.
    enum Shelf: String { case own, with, topic }
    public let kind: String
    /// The plain name of a collection of them.
    public let title: String
    public let stage: LifeStage
    let shelf: Shelf
    let names: [String]
    let cues: [String]
}

/// The papers most people keep, as one table. To teach Sheaf a new one, add a line.
///
///     stage | kind | collection name | own, with or topic | words in the file's name | words near the top of the page
///
/// The first line that matches wins, so the more exact paper stands above the general one ("rent receipt" above "receipt").
/// An underscore is a space: "_cv_" is the word CV and not part of another word. A kind may have a second line, with "-" for its name.
/// Indian papers come first; the closest ones from the UK and the US are on the same line where they are the same thing.
public enum PaperCatalogue {
    static let table = """
    work | resume | Resumes | own | resume; résumé; curriculum vitae; _cv_; biodata; bio data | curriculum vitae
    education | transfer certificate | School Certificates | own | transfer certificate; transfer cetificate; migration certificate; character certificate; charactor certificate; school leaving; leaving certificate; _tc_ | transfer certificate; migration certificate; school leaving certificate; character certificate
    education | marksheet | Marksheets | own | marksheet; mark sheet; marks sheet; grade card; grade sheet; gradesheet; report card; transcript; consolidated marks | statement of marks; marks obtained; marks statement; grade card; grade sheet; cgpa; sgpa; academic transcript
    education | degree certificate | Degree Certificates | own | degree certificate; provisional certificate; provisional degree; _provisional_; convocation; diploma certificate; _degree_ | degree of bachelor; degree of master; degree of doctor; conferred the degree; admitted to the degree; provisional certificate
    education | exam result | Exam Results | own | scorecard; score card; exam result; rank card; score report | score card; scorecard; percentile score; all india rank; test report form
    education | admit card | Admit Cards | own | admit card; admitcard; hall ticket; call letter | admit card; hall ticket; roll number; reporting time
    education | bonafide certificate | Bonafide Certificates | own | bonafide; bona fide; study certificate; student certificate | bonafide student; bona fide student
    education | scholarship paper | Scholarship Papers | own | scholarship | scholarship scheme; awarded a scholarship; scholarship amount
    work | offer letter | Offer Letters | own | offer letter; offerletter; appointment letter; _loa_; letter of intent | pleased to offer; letter of appointment; offer of employment; we are pleased to
    education | admission letter | Admission Letters | own | admission letter; admission offer; provisional admission; seat allotment | provisionally admitted; pleased to offer you admission
    work | experience letter | Experience Letters | own | experience letter; exp letter; relieving; service certificate; internship completion; internship certificate; employment certificate; employment verification | relieving letter; to whom it may concern; worked with us; certificate of employment
    work | exit paper | Exit Papers | own | full and final; final settlement; _fnf_; no dues; resignation; exit interview | full and final settlement; no dues certificate; notice period buyout
    work | onboarding paper | Onboarding Papers | own | joining letter; joining report; joining form; onboarding letter; onboarding form; confirmation letter; probation | joining report; welcome aboard; confirmation of employment; completion of probation
    work | appraisal letter | Appraisal Letters | own | appraisal; increment letter; promotion letter; salary revision; compensation letter; hike letter; performance review | salary revision; revised compensation; annual increment; performance appraisal
    work | employment contract | Employment Contracts | own | employment agreement; employment contract; service agreement | employment agreement; contract of employment
    work | cover letter | Cover Letters | own | cover letter; coverletter | dear hiring manager; dear hiring team
    work | recommendation letter | Recommendation Letters | own | recommendation letter; letter of recommendation; reference letter; _lor_ | letter of recommendation; pleased to recommend
    family | pet paper | Pet Papers | own | _pet_; veterinary; _vet_ | veterinary; anti rabies
    health | medical paper | Medical Papers | own | prescription; discharge summary; vaccination; vaccine; immunisation; immunization; covid; medical report; medical certificate; fitness certificate; health checkup; hospital bill; medical bill; ultrasound; sonography; x ray; mri scan; ct scan; _ecg_; eye test | vaccination certificate; covid-19; discharge summary; date of vaccination; consulting physician; chief complaint; outpatient
    health | lab report | Medical Papers | own | lab report; blood test; pathology; diagnostic report; lipid profile; thyroid; _cbc_; biopsy | -
    identity | government certificate | Government Certificates | own | birth certificate; marriage certificate; death certificate; domicile; income certificate; caste certificate; police clearance; residence certificate; disability certificate; _ews_; non creamy; gazette; name change; divorce decree | certificate of birth; certificate of marriage; certificate of domicile; police clearance certificate; caste certificate; economically weaker section
    vehicle | vehicle paper | Vehicle Papers | own | rc book; vehicle registration; _puc_; pollution certificate; e challan; echallan; traffic challan; fastag; vehicle service; car service; bike service | pollution under control; chassis no; registering authority; motor vehicles act
    home | property paper | Property Papers | own | sale deed; title deed; gift deed; property tax; khata; possession letter; encumbrance; agreement to sell; sale agreement; stamp duty; occupancy certificate; mutation certificate; mortgage deed | sale deed; title deed; encumbrance certificate; absolute sale; agreement to sell; occupancy certificate
    money | investment paper | Investment Papers | own | capital gain; contract note; mutual fund statement; account statement cas; _cas_; _ppf_; demat; holding statement; fixed deposit; term deposit; share certificate; dividend | -
    money | tax statement | Tax Statements | own | 26as; form 168; annual information statement; _ais_; tax information statement | form 26as; form no. 26as; annual tax statement; annual information statement; form no. 168
    money | form 130 | Form 130 | own | form 130; form130 | form no. 130
    money | form 16 | Form 16 | own | form 16; form16 | certificate under section 203; form no. 16; tan of employer
    money | salary tax certificate | Salary Tax Certificates | own | _w2_; _w 2_; _p60_; _p45_; _p11d_ | wage and tax statement; end of year certificate; details of employee leaving work
    money | tax return | Tax Returns | own | _itr_; itrv; income tax return; tax return; self assessment; _sa302_ | itr-v; income tax return; indian income tax return
    money | tax saving proof | Tax Saving Proofs | own | 80c proof; 80c; investment proof; investment declaration; form 12bb; tax saving | form no. 12bb; statement showing particulars of claims
    retirement | retirement paper | Retirement Papers | own | pension; _ppo_; life certificate; jeevan pramaan; gratuity; superannuation; provident fund; _epf_; _epfo_; _nps_; _uan_; form 10d; retirement; 401k; _p160_ | pension payment order; permanent retirement account; jeevan pramaan; digital life certificate; pension scheme certificate
    money | gst paper | GST Papers | own | gst certificate; gst registration; gstr | form gst reg; form gstr
    everyday | portrait photo | Portrait Photos | with | passport size; passport photo; pp size; headshot; profile photo; profile pic; selfie | -
    identity | identity | ID Documents | own | aadhar; aadhaar; pan card; pancard; e pan; passport; driving licen; driver licen; drivers licen; learner licen; voter id; ration card; identity card; id card; student id; employee id; national id; residence permit; green card; _oci_; _abha_; _epic_ | aadhaar; unique identification; income tax department; permanent account number; driving licence; republic of india passport; election commission of india
    work | job description | Job Descriptions | own | _jd_; job description; jobdescription | job description; key responsibilities; roles and responsibilities; what you will do; what you'll do; who we are looking for; about the role; desired candidate profile
    work | payslip | Payslips | own | payslip; pay slip; salary slip; paystub; pay stub; salary certificate | net pay:; net pay_; gross earnings; earnings deductions
    retirement | retirement paper | - | own | - | employees' provident fund organisation; employees provident fund organisation; member passbook
    home | rent receipt | Rent Receipts | with | rent receipt | received rent; rent receipt
    home | utility bill | Utility Bills | with | electricity bill; water bill; gas bill; broadband bill; internet bill; mobile bill; phone bill; postpaid bill; utility bill; maintenance bill; society maintenance; council tax | units consumed; meter reading; consumer number; consumer no; council tax bill
    home | rent agreement | Rent Agreements | with | rent agreement; rental agreement; lease agreement; leave and licen; rent deed; tenancy agreement | rent agreement; rental agreement; lessor; lessee; leave and licence; tenancy agreement
    money | loan paper | Loan Papers | own | loan agreement; sanction letter; loan statement; emi schedule; repayment schedule; amortisation; amortization; home loan; education loan; personal loan; car loan; student loan; mortgage | -
    everyday | receipt | Receipts | with | receipt; invoice; order summary; order confirmation; packing slip | tax invoice; amount paid; payment received; receipt no; invoice number; bill of supply
    money | bank statement | Bank Statements | own | bank statement; account statement; credit card statement; passbook | account statement; opening balance; closing balance; minimum amount due
    money | insurance policy | Insurance Papers | own | insurance policy; policy schedule; policy document; health insurance; life insurance; term insurance; motor insurance; car insurance; bike insurance; home insurance; travel insurance; premium receipt; insurance; policy bond | policy number; sum insured; sum assured; policy schedule; certificate of insurance
    money | loan paper | - | own | - | loan account n; sanction letter; repayment schedule; loan agreement
    money | investment paper | - | own | - | folio no; folio number; contract note; demat account; consolidated account statement; fixed deposit receipt; statement of holding
    money | credit report | Credit Reports | own | credit report; credit score; cibil | credit information report; cibil score
    health | lab report | Medical Papers | own | - | reference range; specimen; pathology; sample collected
    travel | ticket | Tickets | with | e ticket; eticket; boarding pass; flight ticket; train ticket; bus ticket; air ticket | boarding pass
    education | course certificate | Course Certificates | with | semrush; coursera; udemy; hubspot; linkedin learning; google analytics; nptel; edx; inhouse training; in house training; participation; course completion; workshop certificate | certificate of completion; has successfully completed; has completed the course; certificate of achievement; certificate of participation; awarded to; completed the training
    travel | visa paper | Visa Papers | with | _visa_; evisa; i 20; ds 160 | visa application form; schengen visa; certificate of eligibility for nonimmigrant
    travel | hotel booking | Hotel Bookings | with | hotel booking; hotel voucher; hotel confirmation; booking confirmation; homestay; airbnb | hotel confirmation; number of nights; check-in date
    travel | trip plan | Trip Plans | topic | itinerary; travel plan; trip plan; packing list | day 1:
    family | invitation | Invitations | with | invitation; invite card; wedding card; save the date | cordially invite; pleasure of your company; save the date
    family | legal paper | Legal Papers | own | last will; will and testament; power of attorney; affidavit; succession certificate; nomination form; legal heir | last will and testament; power of attorney; solemnly affirm; succession certificate; legal heir
    education | question paper | Question Papers | topic | question paper; previous year paper; _pyq_; sample paper; model paper | time allowed; attempt all questions; answer all questions
    education | course outline | Course Outlines | topic | syllabus; course outline; course handout; course plan | course outline; learning outcomes; evaluation scheme
    education | lecture notes | Lecture Notes | topic | lecture; class notes; study notes; handwritten notes | -
    education | assignment | Assignments | topic | assignment; homework; practical file; lab file; coursework | submitted to:; submitted by:
    education | thesis | Theses | topic | thesis; dissertation; synopsis | in partial fulfilment of; in partial fulfillment of
    education | research paper | Research Papers | topic | research paper; journal article; arxiv | arxiv:; doi.org/10; index terms; issn
    work | meeting notes | Meeting Notes | topic | meeting notes; meeting minutes; minutes of meeting | minutes of the meeting; minutes of meeting
    work | proposal | Proposals | topic | proposal; quotation; estimate; statement of work | quotation no; proforma invoice; statement of work; scope of work
    work | expense claim | Expense Claims | topic | expense claim; expense report; reimbursement; timesheet; time sheet | expense claim; reimbursement form
    everyday | manual | Manuals | topic | user manual; instruction manual; user guide; quick start guide; warranty card; warranty; guarantee card | user manual; instruction manual; warranty card
    everyday | recipe | Recipes | topic | recipe | preheat the oven; tablespoon
    everyday | fitness plan | Fitness Plans | topic | workout; diet plan; meal plan; training plan | -
    work | agreement | Agreements | topic | _nda_; non disclosure; memorandum of understanding; _mou_; agreement; contract | non-disclosure agreement; this agreement is made; memorandum of understanding
    education | certificate | Certificates | with | certificate; certification; _cert_ | this is to certify
    everyday | software | Software Files | with | _license_; _licence_; _readme_; _changelog_; _copying_; _notice_ | permission is hereby granted, free of charge; the software is provided "as is"; apache license; gnu general public license; mozilla public license
    """

    public static let papers: [Paper] = table.split(separator: "\n").compactMap { line in
        let col = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard col.count == 6, let stage = LifeStage(rawValue: col[0]), let shelf = Paper.Shelf(rawValue: col[3]) else { return nil }
        func list(_ s: String) -> [String] {
            s == "-" ? [] : s.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: " ") }.filter { !$0.isEmpty }
        }
        return Paper(kind: col[1], title: col[2], stage: stage, shelf: shelf, names: list(col[4]), cues: list(col[5]))
    }

    /// Kind → its first line, which has the name and the stage.
    public static let byKind: [String: Paper] = Dictionary(papers.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })

    public static func stage(of kind: String) -> LifeStage? { byKind[kind]?.stage }
}

/// How far along in their studies a paper is from. Marksheets from school and from college are told apart by it.
public enum StudyLevel: String, CaseIterable, Sendable {
    case school = "School", diploma = "Diploma", college = "College", postgraduate = "PG", doctorate = "PhD"

    private static let signs: [(level: StudyLevel, pattern: String)] = [
        (.school, "\\b(12th|10th|xiith|xth|class (x|xi|xii|ix|[1-9]|1[0-2])|std (x|xii|[1-9]|1[0-2])|senior school certificate|senior secondary|higher secondary|secondary school examination|matriculation|hsc|ssc|icse|gcse|high school)\\b"),
        (.doctorate, "\\b(ph ?d|doctor of philosophy|doctoral)\\b"),
        (.postgraduate, "\\b(pg|post ?graduate|post ?graduation|master of|masters|mba|pgdm|pgpm|m ?tech|m ?sc|m ?com|mca|llm)\\b"),
        (.college, "\\b(ug|under ?graduate|bachelor|bachelors|b ?tech|b ?sc|b ?com|bba|bca|mbbs|llb|graduation)\\b"),
        (.diploma, "\\b(diploma|polytechnic|iti)\\b"),
    ]

    /// The file's name first, then the top of the page. Nil when neither says.
    public static func of(name: String, text: String) -> StudyLevel? {
        for source in [(name as NSString).deletingPathExtension, String(text.prefix(800))] {
            let s = source.lowercased().replacingOccurrences(of: "[_\\-.\\s]+", with: " ", options: .regularExpression)
            for sign in signs where s.range(of: sign.pattern, options: .regularExpression) != nil { return sign.level }
        }
        return nil
    }
}

/// The company on a work paper. All that is needed from an employer is its name: its offer letter, payslips and relieving letter
/// follow from it.
public enum Employer {
    /// Papers one job leaves behind.
    public static let papers: Set<String> = ["offer letter", "onboarding paper", "employment contract", "payslip", "appraisal letter", "exit paper", "experience letter"]
    private static let before: Set<String> = ["with", "for", "in", "at", "the", "to", "from", "by", "will", "entitle", "i", "working", "of", "and", "ms", "m/s", "opportunities", "is", "as", "your", "our", "that", "between", "join", "joining"]

    /// "…working with Orbit Learning Education Pvt. Ltd." → "Orbit Learning". Read from the company's legal name, which every work paper prints.
    public static func name(in text: String) -> String? {
        let page = String(text.prefix(1500)).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        // The full endings first: "Inc" is also how a payslip shortens income.
        let word = "(?:[A-Za-z0-9&.'/-]+ ){1,6}"
        let endings = ["(?:private limited|pvt\\.? ?ltd)\\b", "(?:limited|ltd|llp)\\b", "(?:inc|gmbh|plc)\\b"]
        guard let r = endings.lazy.compactMap({ page.range(of: word + $0, options: [.regularExpression, .caseInsensitive]) }).first else { return nil }
        let ending: Set<String> = ["private", "pvt", "limited", "ltd", "llp", "inc", "gmbh", "plc"]
        var words: [String] = []
        for w in page[r].split(separator: " ").map(String.init).reversed() {
            let bare = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ending.contains(bare) { if words.isEmpty { continue } else { break } }
            // "Power Grid Corporation of India": an "of" inside a name stays, one at its start does not.
            if before.contains(bare), !(bare == "of" && !words.isEmpty) { break }
            if w.hasSuffix(".") && w.count > 3 { break }
            // A date or a number just before the name is the end of another field on a payslip.
            if w.filter(\.isNumber).count >= 4 || w.allSatisfy(\.isNumber) { break }
            words.insert(w.trimmingCharacters(in: CharacterSet(charactersIn: ".,")), at: 0)
        }
        while let f = words.first, before.contains(f.lowercased()) { words.removeFirst() }
        guard !words.isEmpty else { return nil }
        let joined = words.joined(separator: " ").replacingOccurrences(of: " of India", with: "", options: .caseInsensitive)
        return NameTemplate.issuerName(joined)
    }
}
