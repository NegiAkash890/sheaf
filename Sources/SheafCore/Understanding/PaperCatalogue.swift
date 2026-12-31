import Foundation

/// Where a paper belongs in a person's life. The list below follows the order most lives do: who you are, school and college,
/// jobs, money, a home, a vehicle, health, travel, family, retirement.
public enum LifeStage: String, CaseIterable, Sendable {
    case identity, education, work, money, home, vehicle, health, travel, family, retirement, everyday, growth, immigration, business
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
    // These phrases require whole words in a filename or a document heading.
    // A passing mention in body text cannot refile a document.
    static let headings = """
    education | enrolment record | Enrolment Records | own | confirmation of enrolment; confirmation of enrollment; enrolment certificate; enrollment certificate; enrolment verification; certificat de scolarité; immatrikulationsbescheinigung | -
    education | student id | Student Cards | own | student id card; student identity card; student card; carte étudiante | -
    education | academic evaluation | Credential Evaluations | own | credential evaluation; educational credential assessment; statement of comparability; equivalency certificate | -
    education | diploma supplement | Diploma Supplements | own | diploma supplement; supplément au diplôme | -
    education | tuition statement | Tuition Statements | own | tuition statement; tuition fee receipt; tuition receipt; tuition invoice; school fee receipt; tuition and enrolment certificate; t2202; 1098 t | -
    education | financial aid | Financial Aid | own | financial aid award; student aid report; fafsa submission summary; financial aid offer; bursary award | -
    education | student loan | Student Loans | own | student loan statement; student loan agreement; education loan sanction; student loan interest statement; 1098 e | -
    education | student visa record | Student Visa Records | own | form i 20; i 20; ds 2019; confirmation of acceptance for studies; student visa grant; study permit approval | -
    education | language test | Language Test Results | own | ielts test report; ielts score; toefl score; pte academic score; duolingo english test; testdaf zertifikat | -
    education | exam registration | Exam Registrations | own | exam registration; examination registration; test appointment confirmation | -
    education | academic reference | Academic References | own | academic reference; academic recommendation letter | -
    education | graduation record | Graduation Records | own | graduation confirmation; graduation letter; certificate of graduation; attestation de réussite | -
    education | school record | School Records | own | high school diploma; school report; school progress report; leaving cert results; national senior certificate; senior secondary certificate; abiturzeugnis; zeugnis der allgemeinen hochschulreife; diplôme du baccalauréat; ncea record of achievement | -
    education | apprenticeship | Apprenticeships | own | apprenticeship agreement; apprenticeship certificate; ausbildungsvertrag; ausbildungszeugnis | -
    education | study plan | Study Plans | topic | study plan; degree audit; academic plan | -
    education | statement of purpose | Statements of Purpose | topic | statement of purpose; personal statement; motivation letter; lettre de motivation universitaire | -
    education | application record | University Applications | topic | university application; college application; ucas application; common app submission | -
    education | class schedule | Class Schedules | topic | class schedule; course timetable; class timetable; exam timetable | -
    education | research proposal | Research Proposals | topic | research proposal; dissertation proposal; thesis proposal | -
    education | research grant | Research Grants | topic | research grant; fellowship award; grant award letter | -
    education | dissertation | Dissertations | topic | dissertation; mémoire de master | -
    education | internship report | Internship Reports | topic | internship report; summer training report | -
    education | case competition | Case Competitions | topic | case competition; case challenge; business case contest | -
    education | student housing | Student Housing | topic | dormitory agreement; hostel allotment; residence hall contract; student accommodation agreement | -
    work | internship offer | Internship Offers | with | internship offer; internship agreement; convention de stage | -
    work | internship certificate | Internship Certificates | with | internship award certificate; attestation de stage; praktikumszeugnis | -
    work | employment verification | Employment Verification | with | employment verification; verification of employment; certificate of employment; employment certificate; certificat de travail; arbeitszeugnis; arbeitsbescheinigung; certificado de empresa | -
    work | employment record | Employment Records | with | record of employment; carteira de trabalho; carteira de trabalho digital; relevé d’emploi; relevé d'emploi; employment history statement | -
    work | probation letter | Probation Letters | with | probation confirmation; probation extension; confirmation of employment | -
    work | promotion notice | Promotion Notices | with | promotion notice; change of designation; role change letter | -
    work | transfer letter | Transfer Letters | with | transfer letter; relocation letter; international assignment letter | -
    work | bonus letter | Bonus Letters | with | bonus letter; bonus award; incentive letter | -
    work | equity grant | Equity Grants | with | stock option grant; rsu grant; equity award agreement; esop grant; restricted stock unit award | -
    work | equity vesting | Vesting Statements | with | vesting statement; vesting schedule; option exercise confirmation | -
    work | benefits enrolment | Employee Benefits | with | benefits enrollment; benefits enrolment; employee benefits statement; benefits election | -
    work | leave record | Leave Records | with | leave approval; leave application; parental leave letter; leave balance | -
    work | timesheet | Timesheets | with | timesheet; time sheet; timecard | -
    work | redundancy notice | Redundancy Notices | with | redundancy notice; termination letter; severance agreement; separation agreement; solde de tout compte | -
    work | work reference | Work References | with | employment reference; work reference letter; attestation employeur | -
    work | background check | Background Checks | with | background verification; background check report; employment screening report | -
    work | interview invitation | Interview Invitations | with | interview invitation; interview confirmation; interview schedule | -
    work | remote work agreement | Remote Work Agreements | with | remote work agreement; telework agreement | -
    business | freelance contract | Freelance Contracts | with | freelance agreement; independent contractor agreement; consulting agreement; contrat de prestation | -
    business | statement of work | Statements of Work | with | statement of work; scope of work | -
    business | purchase order | Purchase Orders | with | purchase order; bon de commande | -
    business | sales order | Sales Orders | with | sales order | -
    business | payment advice | Payment Advice | with | remittance advice; payment advice; avis de paiement | -
    business | credit note | Credit Notes | with | credit note; credit memo | -
    business | delivery note | Delivery Notes | with | delivery note; delivery challan; bon de livraison | -
    business | service agreement | Service Agreements | with | master services agreement; service level agreement | -
    business | business registration | Business Registrations | with | certificate of incorporation; business registration; udyam registration; handelsregisterauszug | -
    business | partnership deed | Partnership Deeds | with | partnership deed; partnership agreement | -
    business | balance sheet | Balance Sheets | with | balance sheet; statement of financial position | -
    business | profit and loss | Profit and Loss Statements | with | profit and loss statement; income and expenditure statement; profit and loss account | -
    business | cash flow statement | Cash Flow Statements | with | cash flow statement; statement of cash flows | -
    business | audit report | Audit Reports | with | independent auditor's report; audit report | -
    money | contractor tax | Contractor Tax Forms | own | 1099 nec; 1099 misc; nonemployee compensation | -
    money | investment tax | Investment Tax Forms | own | 1099 div; 1099 int; 1099 b; annual tax voucher; dividend tax statement; t5 statement of investment income | -
    money | tax assessment | Tax Assessments | own | notice of assessment; income tax assessment; avis d'impôt; avis d’imposition; einkommensteuerbescheid; tax calculation summary | -
    money | tax withholding | Withholding Forms | own | form w 4; form w 8ben; w 8ben; form w 9; form 16a; form 16b; form 16c; form 15g; form 15h; tds certificate | -
    money | tax payment | Tax Payments | own | tax payment receipt; income tax challan; challan 280; tax refund notice | -
    money | tax residency | Tax Residency | own | tax residency certificate; certificate of tax residence; tax residence certificate | -
    money | mortgage interest | Mortgage Interest Statements | own | mortgage interest statement; form 1098 mortgage | -
    money | brokerage statement | Brokerage Statements | own | brokerage statement; trading account statement; demat holding statement; securities account statement | -
    money | dividend advice | Dividend Statements | own | dividend advice; dividend statement; dividend voucher | -
    money | fixed deposit | Deposit Certificates | own | fixed deposit receipt; term deposit certificate; certificate of deposit; fixed deposit advice | -
    money | savings plan | Savings Plans | own | savings plan; recurring deposit statement; isa statement; tfsa statement | -
    money | fund factsheet | Fund Factsheets | own | fund factsheet; fund fact sheet; key investor information document | -
    money | bank confirmation | Bank Letters | own | bank confirmation letter; balance certificate; bank reference letter; bank account verification; relevé d'identité bancaire | -
    money | card statement | Card Statements | own | monthly card statement; carte de crédit relevé | -
    money | payment receipt | Payment Receipts | own | wire transfer receipt; remittance receipt; bank transfer confirmation; upi transaction receipt | -
    money | loan closure | Loan Closure Letters | own | loan closure letter; loan clearance certificate; loan no dues certificate; foreclosure statement | -
    money | loan interest | Loan Interest Certificates | own | loan interest certificate; home loan interest certificate | -
    money | financial plan | Financial Plans | own | financial plan; net worth statement; household budget; monthly budget | -
    retirement | pension statement | Pension Statements | own | pension statement; pension benefit statement; pension forecast; état de pension; renteninformation; relevé de carrière | -
    retirement | provident fund | Provident Fund Statements | own | epf passbook; epfo passbook; provident fund statement; cpf yearly statement; cpf statement of account; cpf contribution history | -
    retirement | retirement account | Retirement Account Statements | own | 401k statement; 401 k statement; 403 b statement; ira statement; rrsp statement; superannuation statement; super fund statement; nps transaction statement; kiwisaver statement | -
    retirement | retirement distribution | Retirement Distributions | own | 1099 r; pension distribution; pension withdrawal; superannuation lump sum | -
    retirement | annuity contract | Annuities | own | annuity contract; annuity statement; annuity policy | -
    retirement | retirement plan | Retirement Plans | own | retirement plan; retirement projection; retirement income estimate; plano de aposentadoria | -
    retirement | beneficiary designation | Beneficiary Forms | own | beneficiary designation; beneficiary nomination; pension nomination | -
    retirement | social security | Social Security Statements | own | social security statement; ssa 1099; national insurance record | -
    immigration | residence permit | Residence Permits | own | residence permit; residency permit; residence visa; تأشيرة إقامة; titre de séjour; aufenthaltstitel; permanent resident card; green card; biometric residence permit | -
    immigration | work permit | Work Permits | own | work permit; employment pass; work authorization; تصريح عمل; employment authorization document; employment authorisation; arbeitserlaubnis; skilled worker visa | -
    immigration | visa decision | Visa Decisions | own | visa grant notice; visa approval; visa refusal; visa decision; visa issuance | -
    immigration | immigration notice | Immigration Notices | own | form i 797; i 797; confirmation of permanent residence; immigrant petition | -
    immigration | arrival record | Arrival Records | own | form i 94; i 94; arrival departure record; travel history report | -
    immigration | citizenship record | Citizenship Records | own | citizenship certificate; naturalization certificate; naturalisation certificate; certificate of citizenship | -
    immigration | sponsorship record | Sponsorship Papers | own | certificate of sponsorship; sponsorship letter; affidavit of support | -
    immigration | biometrics | Biometrics | own | biometric instruction letter; biometrics appointment; biometric enrolment | -
    immigration | police clearance | Police Clearances | own | police clearance certificate; criminal record check; police certificate; führungszeugnis | -
    immigration | address registration | Address Registration | own | registration of residence; meldebescheinigung; anmeldebestätigung; proof of residence; justificatif de domicile | -
    identity | passport application | Passport Applications | own | passport application; passport renewal; passport appointment | -
    identity | name change | Name Changes | own | name change certificate; deed poll; change of name | -
    identity | address proof | Address Proofs | own | address proof; proof of address | -
    identity | tax identifier | Tax Identification | own | tax identification number certificate; itin assignment; tax file number notification | -
    home | tenancy deposit | Tenancy Deposits | with | tenancy deposit; deposit protection certificate; security deposit receipt; rental bond receipt; bond lodgement | -
    home | move inspection | Property Inspections | with | move in inspection; move out inspection; condition report for rental; état des lieux | -
    home | rent notice | Rent Notices | with | rent increase notice; rent review notice; notice to vacate; lease renewal | -
    home | council tax | Council Tax | with | council tax bill; council tax statement | -
    home | maintenance | Home Maintenance | with | maintenance invoice; repair invoice; society maintenance; home repair estimate | -
    home | home insurance | Home Insurance | with | home insurance; homeowners insurance; renters insurance; contents insurance | -
    home | mortgage | Mortgages | with | mortgage statement; mortgage offer; mortgage agreement | -
    home | title record | Land Records | with | land registry; title register; land title certificate; cadastral extract | -
    home | energy certificate | Energy Certificates | with | energy performance certificate; energieausweis | -
    home | moving quote | Moving Quotes | with | moving estimate; moving quote; removal quote | -
    health | health benefits | Health Benefits | with | explanation of benefits; medicare summary notice; décompte de prestations | -
    health | medical bill | Medical Bills | with | hospital bill; medical invoice; hospital invoice; pharmacy receipt; medical bill | -
    health | medical claim | Medical Claims | with | medical claim; health insurance claim; preauthorisation request; preauthorization request | -
    health | health insurance | Health Insurance | with | health insurance card; health cover certificate; european health insurance card | -
    health | medical referral | Referrals | with | medical referral; referral letter; specialist referral | -
    health | appointment | Appointments | with | appointment confirmation; appointment reminder; clinic appointment | -
    health | imaging report | Imaging Reports | with | mri report; ct scan report; ultrasound report; radiology report; x ray report | -
    health | dental record | Dental Records | with | dental treatment plan; dental report; dental invoice | -
    health | sick note | Medical Leave | with | sick note; fit note; statement of fitness for work; arrêt de travail; arbeitsunfähigkeitsbescheinigung | -
    health | care plan | Care Plans | with | treatment plan; care plan; physiotherapy plan | -
    health | eye prescription | Eye Prescriptions | with | eyeglass prescription; optical prescription; contact lens prescription | -
    vehicle | vehicle insurance | Vehicle Insurance | with | vehicle insurance; motor insurance; car insurance; auto insurance | -
    vehicle | vehicle inspection | Vehicle Inspections | with | mot test certificate; roadworthy certificate; vehicle inspection report; emissions test | -
    vehicle | vehicle service | Vehicle Service | with | service history; vehicle service; car service invoice; repair order | -
    vehicle | vehicle title | Vehicle Titles | with | certificate of title for a vehicle; vehicle title; vehicle ownership transfer; v5c registration | -
    vehicle | vehicle lease | Vehicle Leases | with | vehicle lease; car lease agreement; car loan agreement | -
    vehicle | traffic fine | Traffic Fines | with | traffic challan; e challan; parking fine; penalty charge notice; speeding ticket | -
    travel | travel insurance | Travel Insurance | with | travel insurance; trip insurance; travel cover | -
    travel | car rental | Car Rentals | with | car rental; rental car agreement; vehicle rental | -
    travel | rail reservation | Rail Reservations | with | rail reservation; railway reservation; train reservation; bahn ticket | -
    travel | baggage receipt | Baggage Receipts | with | baggage receipt; baggage allowance purchase; baggage claim tag | -
    travel | tour booking | Tour Bookings | with | tour booking; excursion voucher; activity booking | -
    travel | travel authorisation | Travel Authorisations | with | electronic travel authorization; electronic travel authorisation; esta approval; eta approval | -
    travel | flight change | Flight Changes | with | flight change; flight cancellation; airline refund; flight reschedule | -
    family | childcare | Childcare | with | childcare receipt; daycare invoice; nursery invoice | -
    family | adoption record | Adoption Records | with | adoption order; adoption certificate | -
    family | guardianship | Guardianship | with | guardianship order; custody agreement | -
    family | estate record | Estate Records | with | grant of probate; inheritance certificate; letters of administration | -
    family | event booking | Event Bookings | with | venue booking; wedding booking; event booking; banquet contract | -
    everyday | warranty | Warranties | with | warranty certificate; warranty card; extended warranty | -
    everyday | return label | Returns | with | return label; return authorisation; return authorization | -
    everyday | subscription | Subscriptions | with | subscription renewal; membership renewal; subscription invoice | -
    everyday | event ticket | Event Tickets | with | concert ticket; cinema ticket; movie ticket; event ticket; festival pass | -
    growth | learning plan | Learning Plans | topic | learning plan; professional development plan; personal development plan | -
    growth | reading list | Reading Lists | topic | reading list; book notes; book review | -
    growth | training log | Training Logs | topic | training log; running log; workout journal | -
    growth | personal journal | Journals | topic | gratitude journal; daily journal; personal journal; weekly reflection | -
    growth | mentoring | Mentoring | topic | mentoring notes; coaching session; mentorship plan | -
    growth | goal review | Goal Reviews | topic | goal tracker; yearly goals; quarterly goals; annual reflection | -
    growth | portfolio | Portfolios | topic | design portfolio; project portfolio; writing portfolio | -
    growth | volunteering | Volunteering | topic | volunteer certificate; volunteer agreement; volunteering record | -
    growth | professional licence | Professional Licences | topic | professional license; professional licence; practising certificate; practicing certificate; professional registration; chartered accountant certificate; cfa charter; bar admission certificate; cpa license | -
    growth | continuing education | Continuing Education | topic | continuing education credit; cpd record; cpe certificate; professional development certificate | -
    growth | award | Awards | topic | award certificate; certificate of appreciation; merit certificate | -
    """
    static let aliases = """
    work | payslip | Payslips | own | bulletin de paie; fiche de paie; slip gaji; cedolino paga; busta paga; salaire net à payer; قسيمة راتب; talon de paie; contracheque; recibo de sueldo; nómina; gehaltsabrechnung; lohnabrechnung; entgeltabrechnung; payslip; pay stub; earnings statement; holerite; 給与明細; 工资单 | -
    work | employment contract | Employment Contracts | own | contrat de travail; عقد عمل; contratto di lavoro; arbeidsovereenkomst; arbeitsvertrag; contrato de trabajo; contrato de trabalho; employment agreement; employment contract | -
    money | salary tax certificate | Salary Tax Certificates | own | t4 slip; t4 statement of remuneration paid; ir8a; ir56b; irp5; payg payment summary; lohnsteuerbescheinigung; p60; p45; w 2; w2; 源泉徴収票 | -
    money | tax statement | Tax Statements | own | t4a slip; form 168; t4a statement; relevé 1; 26as | -
    money | tax return | Tax Returns | own | form 1040; 1040 nr; t1 general; déclaration de revenus; einkommensteuererklärung | -
    money | bank statement | Bank Statements | own | relevé de compte; kontoauszug; extracto bancario; extrato bancário | -
    education | marksheet | Marksheets | own | relevé de notes; transcript of records; academic transcript; leistungsübersicht; notenspiegel; certificado de notas; historial académico; histórico escolar; 成績証明書; 成绩单; report card; university transcript; school transcript; degree transcript | -
    education | admission letter | Admission Letters | own | university offer letter; offer of admission; letter of acceptance; conditional offer of admission; admission offer; zulassungsbescheid; lettre d’admission | -
    education | degree certificate | Degree Certificates | own | diplôme de licence; diplôme de master; bachelorurkunde; masterurkunde; graduation diploma; degree certificate; 学位证书 | -
    education | exam result | Exam Results | own | gcse results; a level results; ib results; atar results; leaving certificate results | -
    home | rent agreement | Rent Agreements | with | tenancy agreement; mietvertrag; contrat de location; bail d’habitation; contrato de arrendamiento | -
    home | rent receipt | Rent Receipts | with | quittance de loyer; mietquittung; recibo de alquiler | -
    home | utility bill | Utility Bills | with | facture d’électricité; stromrechnung; factura de electricidad | -
    identity | identity | ID Documents | own | carte nationale d’identité; personalausweis; reisepass; passeport; permiso de conducir; permanent account number card; national identity card; emirates id; social security card | -
    health | medical paper | Medical Papers | own | ordonnance médicale; rapport médical; impfausweis; certificado médico; medical prescription | -
    travel | ticket | Tickets | with | boarding pass; carte d’embarquement; bordkarte; tarjeta de embarque; flight itinerary receipt | -
    travel | hotel booking | Hotel Bookings | with | hotel reservation; réservation hôtel; hotelbuchung; reserva de hotel | -
    """
    static let table = headings + "\n" + """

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
    """ + "\n" + aliases

    public static let papers: [Paper] = table.split(separator: "\n").compactMap { line in
        let col = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard col.count == 6, let stage = LifeStage(rawValue: col[0]), let shelf = Paper.Shelf(rawValue: col[3]) else { return nil }
        func list(_ s: String) -> [String] {
            s == "-" ? [] : s.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: " ") }.filter { !$0.isEmpty }
        }
        return Paper(kind: col[1], title: col[2], stage: stage, shelf: shelf, names: list(col[4]), cues: list(col[5]))
    }

    static let headingCount = headings.split(separator: "\n").count
    static let aliasCount = aliases.split(separator: "\n").count

    /// Kind → its first line, which has the name and the stage.
    public static let byKind: [String: Paper] = Dictionary(papers.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })

    public static func stage(of kind: String) -> LifeStage? { byKind[kind]?.stage }
}

/// How far along in their studies a paper is from. Marksheets from school and from college are told apart by it.
public enum StudyLevel: String, CaseIterable, Sendable {
    case school = "School", diploma = "Diploma", associate = "Associate", foundation = "Foundation"
    case college = "College", postgraduate = "PG", doctorate = "Doctorate"
    case vocational = "Vocational", professional = "Professional", collegeQuebec = "Cégep"
    case graduateDiploma = "Graduate Diploma", graduateCertificate = "Graduate Certificate", stateExam = "State Examination"

    // Recognise the printed award. A level number without a national framework
    // and acronyms like MA, MS and DEC in ordinary prose are ambiguous.
    private static let patterns: [(StudyLevel, String)] = [
        (.school, #"(12th|10th|xiith|xth|class (x|xi|xii|ix|[1-9]|1[0-2])|(?:grade|std) (x|xii|[1-9]|1[0-3])|senior school certificate|senior secondary|higher secondary|secondary school examination|matriculation|hsc|ssc|icse|igcse|gcse|gce (?:o|a) level|a levels?|o levels?|scottish highers?|high school|secondary school|national senior certificate|k 12|ib diploma|international baccalaureate|ibdp|ncea|atar|abitur|abiturzeugnis|baccalaureat|gaokao|高中毕业证书)"#),
        (.doctorate, #"(ph ?d|dphil|d phil|ed ?d|doctor of philosophy|doctor of education|doctor of business administration|doctorate|doctoral|doctorat|doktorgrad|doktorarbeit|博士)"#),
        (.postgraduate, #"(pg|post ?graduate|post ?graduation|master of|masters?|masterstudium|mba|pgdm|pgpm|pgdip|pgcert|m ?tech|m ?sc|m ?com|mca|llm|meng|mphil|masterurkunde|maestria|硕士|修士)"#),
        (.associate, #"(associate(?: s)? (degree|of arts|of science|of applied science))"#),
        (.foundation, #"(foundation degree|foundation year|foundation programme|studienkolleg)"#),
        (.collegeQuebec, #"(cegep|diplome d etudes collegiales)"#),
        (.graduateDiploma, #"(graduate diploma|grad dip)"#),
        (.graduateCertificate, #"(graduate certificate|grad cert)"#),
        (.stateExam, #"(staatsexamen|staatsprufung|state examination)"#),
        (.vocational, #"(apprenticeship|ausbildung|ausbildungszeugnis|vocational|brevet de technicien superieur|certificate (?:iii|iv)|nvq)"#),
        (.professional, #"(professional qualification|professional certification|professional licence|professional license|chartered accountant|bar examination)"#),
        (.college, #"(ug|under ?graduate|bachelor(?: s|s)?|b ?tech|b ?sc|b ?com|bba|bca|mbbs|llb|beng|bachelorurkunde|licence (?:en|de|professionnelle)|graduacao|bacharelado|diplome de licence|licenciatura|laurea triennale|学士)"#),
        (.diploma, #"(diploma|polytechnic|iti|hnd|hnc|higher national certificate|higher national diploma)"#)
    ]
    private static let signs = patterns.map { ($0.0, try! NSRegularExpression(pattern: "\\b" + $0.1 + "\\b")) }

    private static let known = Memo<StudyLevel?>()
    public static func of(name: String, text: String) -> StudyLevel? {
        let top = String(text.prefix(800))
        return known.get(name, top) { judge(name: name, text: top) }
    }
    private static func judge(name: String, text: String) -> StudyLevel? {
        for source in [(name as NSString).deletingPathExtension, text] {
            let s = source.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            let range = NSRange(s.startIndex..., in: s)
            var hits = signs.filter { $0.1.firstMatch(in: s, range: range) != nil }.map(\.0)
            if hits.contains(.postgraduate) && s.contains("post graduate") {
                hits.removeAll { $0 == .graduateDiploma || $0 == .graduateCertificate }
            }
            if hits.count > 1 { hits.removeAll { $0 == .diploma } }
            if hits.count > 1 { return nil }
            if hits.isEmpty {
                // Short degree names are useful on transcripts but collide with
                // initials, locations and months on other documents.
                let degree = #"(?i)\b(ba|bs|ma|ms|aa|aas|as) (?:degree|transcript|marksheet|diploma)\b"#
                if let match = s.range(of: degree, options: .regularExpression) {
                    switch s[match].split(separator: " ").first {
                    case "ba", "bs": return .college
                    case "ma", "ms": return .postgraduate
                    default: return .associate
                    }
                }
            }
            if let level = hits.first { return level }
        }
        return nil
    }
}

/// The company on a work paper. All that is needed from an employer is its name: its offer letter, payslips and relieving letter
/// follow from it.
public enum Employer {
    /// Papers one job leaves behind.
    public static let papers: Set<String> = ["offer letter", "onboarding paper", "employment contract", "payslip", "appraisal letter", "exit paper", "experience letter",
        "internship offer", "internship certificate", "employment verification", "employment record", "probation letter",
        "promotion notice", "transfer letter", "bonus letter", "equity grant", "equity vesting", "benefits enrolment",
        "leave record", "timesheet", "redundancy notice", "work reference", "remote work agreement"]
    private static let before: Set<String> = ["with", "for", "in", "at", "the", "to", "from", "by", "will", "entitle", "i", "working", "of", "and", "ms", "m/s", "opportunities", "is", "as", "your", "our", "that", "between", "join", "joining"]

    /// "…working with Orbit Learning Education Pvt. Ltd." → "Orbit Learning". Read from the company's legal name, which every work paper prints.
    public static func name(in text: String) -> String? { known.get("", text) { find(in: text) } }
    private static let known = Memo<String?>()
    private static let ends = ["limited", "ltd", "pvtltd", "llp", "inc", "gmbh", "plc", "llc", "sarl", "sas", "bv", "ag"]
    private static func find(in text: String) -> String? {
        let fields = PaperFields(text)
        if fields.hasEmployerField {
            guard let value = fields.employer, value.contains(where: { $0.isLetter }) else { return nil }
            let stem = value.replacingOccurrences(of: #"(?i)\s+(?:(?:pvt|pty|pte|private)\.?\s+)?(?:limited|ltd|llc|llp|gmbh|plc|inc|sarl|sas|bv|ag)\.?$"#, with: "", options: .regularExpression)
            return stem
        }
        let page = text.prefix(1500).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Most pages have no company's full name on them, and finding that out word by word is a hundred times quicker.
        let words = WordFinder(page.lowercased())
        guard ends.contains(where: words.has) else { return nil }
        // The full endings first: "Inc" is also how a payslip shortens income.
        let word = "(?:[\\p{L}0-9&.'/-]+ ){1,6}"
        let endings = ["(?:private limited|pvt\\.? ?ltd)\\b", "(?:limited|ltd|llp)\\b", "(?:inc|gmbh|plc|llc|sarl|sas|bv|ag|pte ltd|pty ltd)\\b"]
        // Looking for the words in front takes long, so first whether there is such an ending at all.
        func find(_ ending: String) -> Range<String.Index>? {
            guard let at = page.range(of: ending, options: [.regularExpression, .caseInsensitive]) else { return nil }
            // The words are the ones just in front of it. Only when there are none is the rest of the page looked at.
            let near = (page.index(at.lowerBound, offsetBy: -240, limitedBy: page.startIndex) ?? page.startIndex)..<at.upperBound
            return page.range(of: word + ending, options: [.regularExpression, .caseInsensitive], range: near)
                ?? page.range(of: word + ending, options: [.regularExpression, .caseInsensitive], range: at.upperBound..<page.endIndex)
        }
        guard let r = endings.lazy.compactMap(find).first else { return nil }
        let ending: Set<String> = ["private", "pvt", "limited", "ltd", "llp", "inc", "gmbh", "plc", "llc", "sarl", "sas", "bv", "ag", "pte", "pty"]
        var kept: [String] = []
        for w in page[r].split(separator: " ").map(String.init).reversed() {
            let bare = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ending.contains(bare) { if kept.isEmpty { continue } else { break } }
            // "Steel Corporation of India": an "of" inside a name stays, one at its start does not.
            if before.contains(bare), !(bare == "of" && !kept.isEmpty) { break }
            if w.hasSuffix(".") && w.count > 3 { break }
            // A date or a number just before the name is the end of another field on a payslip.
            if w.filter(\.isNumber).count >= 4 || w.allSatisfy(\.isNumber) { break }
            kept.insert(w.trimmingCharacters(in: CharacterSet(charactersIn: ".,")), at: 0)
        }
        while let f = kept.first, before.contains(f.lowercased()) { kept.removeFirst() }
        guard !kept.isEmpty else { return nil }
        let joined = kept.joined(separator: " ").replacingOccurrences(of: " of India", with: "", options: .caseInsensitive)
        return NameTemplate.issuerName(joined)
    }
}
